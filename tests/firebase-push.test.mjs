import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { firebaseMessage } from '../supabase/functions/unified-push/message.ts';

const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const root = new URL('../', import.meta.url);

test('FCM: payload Android compatibile e avviso APNs iOS con destinatario e scadenza', () => {
    const job = { id: id(1), entity_id: id(2), user_id: id(3), kind: 'request_response',
        payload: {}, expires_at: '2026-10-26T17:00:00Z' };
    const message = firebaseMessage(job, 'test-token', Date.parse('2026-10-26T16:55:00Z'));
    assert.equal(message.data.employee_id, id(3));
    assert.equal(message.data.request_id, id(2));
    assert.equal(message.data.event_id, id(1));
    assert.equal(message.android.ttl, '300s');
    assert.equal(message.webpush.headers.TTL, '300');
    assert.equal(message.notification, undefined, 'Nessuna notifica automatica che aggiri il controllo destinatario');
    assert.deepEqual(message.apns.payload.aps.alert, {
        title: 'Risposta alla tua richiesta',
        body: "L'ufficio ha aggiornato una tua richiesta. Tocca per leggerla.",
    });
    assert.equal(message.apns.headers['apns-expiration'], String(Date.parse(job.expires_at) / 1000));
    assert.equal(firebaseMessage(job, 'test', Date.parse('2026-10-27T00:00:00Z')).android.ttl, '0s');
    const clock = firebaseMessage({ ...job, kind: 'clock_reminder', payload: { stage: 'entry', day: '2026-10-26' } }, 'test');
    assert.equal(clock.data.stage, 'entry');
    assert.equal(clock.data.day, '2026-10-26');
    assert.equal(clock.apns.payload.aps.category, 'CLOCK_REMINDER');
    assert.equal(clock.apns.payload.aps.alert.title, 'Timbra ingresso');
});

test('SQL: migrazione, permessi, destinatari e soglie reali Europe/Rome', async () => {
    const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
    const db = new PGlite();
    try {
        await db.exec(`
            CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
            CREATE SCHEMA auth; CREATE SCHEMA vault; CREATE SCHEMA net; CREATE SCHEMA cron;
            CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
                $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
            GRANT USAGE ON SCHEMA auth TO anon,authenticated;
            CREATE TABLE vault.decrypted_secrets(name text,decrypted_secret text);
            INSERT INTO vault.decrypted_secrets VALUES('zg_push_webhook_secret','synthetic-test-secret');
            CREATE FUNCTION net.http_post(url text,headers jsonb,body jsonb,timeout_milliseconds integer)
                RETURNS bigint LANGUAGE sql AS $$ SELECT 1::bigint $$;
            CREATE TABLE cron.job(jobname text,schedule text,command text);
            CREATE FUNCTION cron.schedule(name text,schedule text,command text) RETURNS bigint LANGUAGE plpgsql AS
                $$ BEGIN INSERT INTO cron.job VALUES(name,schedule,command); RETURN 1; END $$;
            CREATE TABLE users(id uuid PRIMARY KEY,auth_id uuid UNIQUE,ruolo text,stato text,pausa_pranzo_minuti integer);
            CREATE TABLE requests(id uuid PRIMARY KEY,user_id uuid REFERENCES users,stato text,tipo text,
                risposta text,note text,data_inizio date,data_fine date,updated_at timestamptz DEFAULT now());
            CREATE TABLE tasks(id uuid PRIMARY KEY,assigned_user_id uuid,assigned_team_id uuid,stato text,titolo text,updated_at timestamptz);
            CREATE TABLE task_assignments(id uuid PRIMARY KEY,task_id uuid,user_id uuid);
            CREATE TABLE team_members(team_id uuid,user_id uuid,created_at timestamptz DEFAULT now(),PRIMARY KEY(team_id,user_id));
            CREATE TABLE communications(id uuid PRIMARY KEY,stato text,destinatari text,destinatari_specifici uuid[],
                data_programmata timestamptz,data_invio timestamptz,created_at timestamptz DEFAULT now());
            CREATE TABLE richieste_preventivo_fornitori(id uuid PRIMARY KEY,approvazione_stato text);
            CREATE TABLE timbrature(id uuid PRIMARY KEY,user_id uuid,data date,ora_ingresso time,ora_uscita time,
                pausa_inizio time,pausa_fine time,pausa_minuti integer,tipo text DEFAULT 'normale',stato text DEFAULT 'approved');
        `);
        await db.exec(await readFile(new URL('migrations/add-android-request-push.sql', root), 'utf8'));
        // PGlite has no network/cron extensions; only these extension declarations are replaced by the stubs above.
        const migration = (await readFile(new URL('migrations/add-unified-firebase-push.sql', root), 'utf8'))
            .replace(/^CREATE EXTENSION.*;$/gm, '');
        await db.exec(migration);
        await db.exec(migration);
        const iosMigration = await readFile(new URL('migrations/add-ios-push-tokens.sql', root), 'utf8');
        await db.exec(iosMigration);
        await db.exec(iosMigration);
        assert.equal((await db.query('SELECT count(*)::int AS n FROM cron.job')).rows[0].n, 1);
        for (let n = 1; n <= 5; n++) await db.query(
            'INSERT INTO users VALUES($1,$1,$2,$3,60)',
            [id(n), n === 3 ? 'Titolare' : n === 4 ? 'Tecnico' : 'Dipendente', n === 5 ? 'sospeso' : 'attivo']);
        const plan = async (n, timestamp) => (await db.query('SELECT * FROM clock_push_plan($1,$2)', [id(n), timestamp])).rows[0];
        assert.equal((await plan(1, '2026-10-26T06:59:00Z')).due_at.toISOString(), '2026-10-26T07:00:00.000Z');
        assert.equal((await plan(1, '2026-07-06T05:59:00Z')).due_at.toISOString(), '2026-07-06T06:00:00.000Z');
        assert.equal(await plan(1, '2026-10-25T08:00:00Z'), undefined, 'Domenica cambio ora: nessun promemoria');
        assert.equal(await plan(1, '2026-10-24T08:00:00Z'), undefined, 'Sabato escluso');
        assert.equal(await plan(1, '2026-10-26T17:00:00Z'), undefined, 'Alle 18 Roma ingresso scaduto');
        assert.equal(await plan(5, '2026-10-26T08:00:00Z'), undefined, 'Utente sospeso escluso');
        assert.equal((await plan(3, '2026-10-26T08:00:00Z')).stage, 'entry', 'Promemoria anche titolare');
        await db.query("INSERT INTO timbrature(id,user_id,data,ora_ingresso) VALUES($1,$2,'2026-10-26','08:00')", [id(10), id(1)]);
        assert.equal((await plan(1, '2026-10-26T10:59:59Z')).due_at.toISOString(), '2026-10-26T11:00:00.000Z');
        await db.exec("UPDATE timbrature SET pausa_inizio='12:00' WHERE data='2026-10-26'");
        assert.equal((await plan(1, '2026-10-26T11:00:00Z')).stage, 'break_end');
        assert.equal((await plan(1, '2026-10-26T11:00:00Z')).due_at.toISOString(), '2026-10-26T12:00:00.000Z');
        await db.exec("UPDATE timbrature SET pausa_fine='12:30',pausa_minuti=30");
        assert.equal((await plan(1, '2026-10-26T12:00:00Z')).due_at.toISOString(), '2026-10-26T15:30:00.000Z', '8 ore NETTE con pausa reale');
        await db.exec("UPDATE timbrature SET ora_uscita='16:30'");
        assert.equal(await plan(1, '2026-10-26T16:00:00Z'), undefined);
        await db.query("INSERT INTO requests(id,user_id,tipo,stato,data_inizio,data_fine) VALUES($1,$2,'ferie','approvata','2026-10-26','2026-10-27')", [id(20), id(2)]);
        assert.equal(await plan(2, '2026-10-26T08:00:00Z'), undefined);
        await db.exec("UPDATE requests SET tipo='permesso'");
        assert.equal((await plan(2, '2026-10-26T08:00:00Z')).stage, 'entry', 'Permesso parziale non esclude');
        await db.query("INSERT INTO clock_push_days VALUES($1,'2026-10-26',true)", [id(3)]);
        assert.equal(await plan(3, '2026-10-26T08:00:00Z'), undefined);
        assert.equal((await plan(3, '2026-10-27T08:00:00Z')).stage, 'entry', 'La sospensione scade domani');
        await db.exec('UPDATE push_settings SET enabled=true');
        await db.query("INSERT INTO android_push_tokens(token,user_id) VALUES('synthetic-android-token-for-clock',$1)", [id(2)]);
        await db.query("INSERT INTO ios_push_tokens(token,user_id) VALUES('synthetic-ios-token-for-clock',$1)", [id(4)]);
        await db.query('SELECT queue_clock_push($1)', ['2026-10-26T06:59:59Z']);
        const clocks = async () => (await db.query("SELECT count(*)::int AS n FROM push_outbox WHERE kind='clock_reminder'")).rows[0].n;
        assert.equal(await clocks(), 0, 'Mai prima delle 08:00');
        await db.query('SELECT queue_clock_push($1)', ['2026-10-26T07:00:00Z']);
        await db.query('SELECT queue_clock_push($1)', ['2026-10-26T08:00:00Z']);
        assert.equal(await clocks(), 2, 'Una notifica per destinatario iOS/Android, senza duplicare i tick');
        assert.equal((await db.query("SELECT count(*)::int AS n FROM push_outbox WHERE kind='clock_reminder' AND user_id=$1", [id(4)])).rows[0].n, 1,
            'I dispositivi iOS ricevono i promemoria timbrature');
        await db.query("INSERT INTO clock_push_stages VALUES($1,'2026-10-26','entry',1,'2026-10-26T08:15:00Z')", [id(2)]);
        await db.query('SELECT queue_clock_push($1)', ['2026-10-26T08:14:59Z']);
        assert.equal(await clocks(), 2, 'Rimanda rispetta la soglia');
        await db.query('SELECT queue_clock_push($1)', ['2026-10-26T08:15:00Z']);
        assert.equal(await clocks(), 3, 'Solo un rinvio esplicito produce una nuova notifica');
        await db.query('UPDATE users SET pausa_pranzo_minuti=0 WHERE id=$1', [id(4)]);
        await db.query("INSERT INTO timbrature(id,user_id,data,ora_ingresso) VALUES($1,$2,'2026-11-02','08:00')", [id(70), id(4)]);
        assert.equal((await plan(4, '2026-11-02T10:00:00Z')).stage, 'end_day', 'Nessuna pausa se configurata a zero');
        assert.equal((await plan(4, '2026-11-02T10:00:00Z')).due_at.toISOString(), '2026-11-02T15:00:00.000Z');
        await db.query('UPDATE users SET pausa_pranzo_minuti=60 WHERE id=$1', [id(4)]);
        await db.query("UPDATE timbrature SET ora_uscita='10:00' WHERE id=$1", [id(70)]);
        await db.query("INSERT INTO timbrature(id,user_id,data,ora_ingresso) VALUES($1,$2,'2026-11-02','11:00')", [id(71), id(4)]);
        assert.equal((await plan(4, '2026-11-02T10:00:00Z')).due_at.toISOString(), '2026-11-02T12:00:00.000Z', 'Somma anche i segmenti di lavoro precedenti');
        await db.query("INSERT INTO tasks VALUES($1,$2,$3,'assegnato','Test',now())", [id(30), id(1), id(40)]);
        await db.query('INSERT INTO team_members(team_id,user_id) VALUES($1,$2)', [id(40), id(2)]);
        await db.query('INSERT INTO task_assignments VALUES($1,$2,$3)', [id(42), id(30), id(4)]);
        assert.deepEqual((await db.query('SELECT * FROM push_task_recipients($1) ORDER BY 1', [id(30)])).rows.map(r => r.push_task_recipients), [id(1), id(2), id(4)]);
        await db.exec("UPDATE requests SET stato='rifiutata',risposta='Risposta prova'");
        assert.equal((await db.query("SELECT count(*)::int AS n FROM push_outbox WHERE kind='request_response'")).rows[0].n, 1);
        await db.exec("UPDATE requests SET data_fine='2026-10-28'");
        assert.equal((await db.query("SELECT count(*)::int AS n FROM push_outbox WHERE kind='request_response'")).rows[0].n, 1);
        await db.query("INSERT INTO communications(id,stato,destinatari,destinatari_specifici) VALUES($1,'bozza','specifici',ARRAY[$2::uuid])", [id(50), id(2)]);
        assert.equal((await db.query("SELECT count(*)::int AS n FROM push_outbox WHERE kind='communication'")).rows[0].n, 0);
        await db.exec("UPDATE communications SET stato='inviata',data_invio=now()");
        assert.deepEqual((await db.query("SELECT user_id FROM push_outbox WHERE kind='communication'")).rows.map(r => r.user_id), [id(2)]);
        await db.query("INSERT INTO richieste_preventivo_fornitori VALUES($1,'in_attesa')", [id(60)]);
        await db.exec("UPDATE richieste_preventivo_fornitori SET approvazione_stato='approvata'");
        assert.deepEqual((await db.query("SELECT user_id FROM push_outbox WHERE kind='approval'")).rows.map(r => r.user_id), [id(3)], 'Approvazioni solo ufficio, non broadcast');
        await db.query("SELECT set_config('request.jwt.claim.sub',$1,false)", [id(1)]);
        await db.exec('SET ROLE authenticated');
        await assert.rejects(db.query('SELECT * FROM push_outbox'), /permission denied/);
        await assert.rejects(db.query('SELECT * FROM claim_push_jobs()'), /permission denied/);
        await db.query('SELECT register_web_push_token($1)', ['synthetic-test-token-with-length']);
        await db.query('SELECT register_ios_push_token($1)', ['synthetic-ios-token-owned-by-user-one']);
        await db.query("SELECT clock_push_action('mute_today')");
        await db.exec('RESET ROLE');
        assert.equal((await db.query('SELECT user_id FROM web_push_tokens')).rows[0].user_id, id(1));
        await db.query("SELECT set_config('request.jwt.claim.sub',$1,false)", [id(2)]);
        await db.exec('SET ROLE authenticated');
        await db.query('SELECT unregister_web_push_token($1)', ['synthetic-test-token-with-length']);
        await db.query('SELECT unregister_ios_push_token($1)', ['synthetic-ios-token-owned-by-user-one']);
        await db.exec('RESET ROLE');
        assert.equal((await db.query('SELECT count(*)::int AS n FROM web_push_tokens')).rows[0].n, 1, 'Altro utente non revoca token');
        assert.equal((await db.query('SELECT count(*)::int AS n FROM ios_push_tokens WHERE token=$1', ['synthetic-ios-token-owned-by-user-one'])).rows[0].n, 1,
            'Altro utente non revoca token iOS');
        const claimed = (await db.query('SELECT * FROM claim_push_jobs()')).rows;
        assert.ok(claimed.length > 0);
        assert.ok(claimed.every(job => job.lease_id && job.status === 'sending'));
        assert.equal((await db.query('SELECT * FROM claim_push_jobs()')).rows.length, 0, 'Lease evita doppio invio concorrente');
        await db.exec("ALTER TABLE tasks ADD COLUMN scadenza date; UPDATE tasks SET scadenza='2026-10-26'");
        await db.query('SELECT queue_clock_push($1)', ['2026-10-26T10:00:00Z']);
        await db.query('SELECT queue_clock_push($1)', ['2026-10-26T10:05:00Z']);
        assert.equal((await db.query("SELECT count(*)::int AS n FROM push_outbox WHERE payload->>'reason'='deadline'")).rows[0].n, 3,
            'Scadenza entro 24h: una sola volta per ciascun destinatario diretto/squadra/multiplo');
        await db.exec("UPDATE tasks SET stato='completato'");
        assert.ok((await db.query("SELECT push_job_valid(q) AS valid FROM push_outbox q WHERE payload->>'reason'='deadline'")).rows.every(row => !row.valid),
            'Completare il lavoro annulla i promemoria scadenza pendenti');
    } finally { await db.close(); }
});
