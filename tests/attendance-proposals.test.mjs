import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const sql = name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('proposals preserve the original until the owner accepts the current revision', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(await sql('tests/attendance-schema.sql'));
    await db.exec(`
        CREATE ROLE anon;
        CREATE ROLE service_role BYPASSRLS;
        ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;
        ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO service_role;
        CREATE SCHEMA auth;
        CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
        GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
        ALTER TABLE users ADD COLUMN auth_id uuid, ADD COLUMN first_login boolean DEFAULT false, ADD COLUMN foto_profilo text;
        ALTER TABLE timbrature ADD COLUMN approved_by uuid, ADD COLUMN approved_at timestamptz,
            ADD COLUMN rejection_reason text, ADD COLUMN posizione_gps jsonb,
            ADD COLUMN posizione_gps_uscita jsonb, ADD COLUMN latitudine_uscita numeric, ADD COLUMN longitudine_uscita numeric;
        CREATE TABLE timbrature_modifiche(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
            timbratura_id uuid REFERENCES timbrature ON DELETE CASCADE,
            campo_modificato text NOT NULL, valore_vecchio text, valore_nuovo text, motivo text, modificato_da uuid);
        CREATE FUNCTION public.get_timbratura_modifiche(timbratura_uuid uuid)
            RETURNS SETOF public.timbrature_modifiche LANGUAGE sql SECURITY DEFINER
            AS $$ SELECT * FROM public.timbrature_modifiche WHERE timbratura_id=timbratura_uuid $$;
        INSERT INTO users(id,nome,cognome,ruolo,stato,auth_id) VALUES
            ('${id(1)}','Raoul','Test','dipendente','attivo','${id(101)}'),
            ('${id(2)}','Other','Test','dipendente','attivo','${id(102)}'),
            ('${id(3)}','Office','Test','tecnico','attivo','${id(103)}'),
            ('${id(4)}','Office2','Test','segreteria','attivo','${id(104)}'),
            ('${id(5)}','Owner','Test','titolare','attivo','${id(105)}');
        ALTER TABLE users ENABLE ROW LEVEL SECURITY;
        CREATE POLICY users_select_all ON users FOR SELECT TO authenticated USING (auth.uid() IS NOT NULL);
        GRANT SELECT ON users TO authenticated;
        GRANT ALL ON timbrature, timbrature_modifiche TO service_role;
    `);
    await db.exec(await sql('migrations/add-attendance-intervals.sql'));
    await db.exec(await sql('migrations/add-manual-attendance-breaks.sql'));
    await db.exec(`
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,calcolo_versione,stato)
        VALUES ('${id(11)}','${id(1)}','2026-11-18','08:00','17:00',2,'approved'),
               ('${id(12)}','${id(2)}','2026-11-18','08:00','17:00',2,'approved');
    `);
    await db.exec(await sql('migrations/attendance-protect-user-identity.sql'));
    await db.exec(await sql('migrations/attendance-clock-access.sql'));
    const migration = await sql('migrations/attendance-proposals.sql');
    await db.exec(migration);
    await db.exec(migration);
    await db.exec(`
        CREATE FUNCTION public.web_edit_attendance(uuid,timestamptz,text,jsonb) RETURNS void LANGUAGE plpgsql AS $$ BEGIN RETURN; END $$;
        CREATE FUNCTION public.admin_edit_attendance(uuid,timestamptz,uuid,text,jsonb) RETURNS void LANGUAGE plpgsql AS $$ BEGIN RETURN; END $$;
        GRANT EXECUTE ON FUNCTION public.web_edit_attendance(uuid,timestamptz,text,jsonb) TO authenticated,service_role;
        GRANT EXECUTE ON FUNCTION public.admin_edit_attendance(uuid,timestamptz,uuid,text,jsonb) TO authenticated,service_role;
    `);
    await db.exec(await sql('migrations/attendance-admin-consent.sql'));
    const privileges = (await db.query(`SELECT
        has_function_privilege('authenticated','public.web_edit_attendance(uuid,timestamptz,text,jsonb)','EXECUTE') AS web,
        has_function_privilege('service_role','public.admin_edit_attendance(uuid,timestamptz,uuid,text,jsonb)','EXECUTE') AS admin`)).rows[0];
    assert.equal(privileges.web, false);
    assert.equal(privileges.admin, false);
    await db.exec('SET ROLE service_role');
    await assert.rejects(db.exec('SELECT accept_attendance_admin_operation(NULL::public.attendance_proposals)'), { code: '42501' });
    await assert.rejects(db.exec("UPDATE attendance_proposals SET status='accepted'"), { code: '42501' });
    await assert.rejects(db.exec("DELETE FROM attendance_proposal_events"), { code: '42501' });
    await assert.rejects(db.exec("INSERT INTO attendance_proposal_event_receipts(event_id,user_id) VALUES (1,NULL)"), { code: '42501' });
    await db.exec('RESET ROLE');
    const login = async n => db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub','${id(n)}',false)`);
    const propose = (attendance, version, values, proposal = null, revision = null) =>
        db.query('SELECT propose_attendance_edit($1,$2,$3,$4::jsonb,$5,$6) AS id',
            [attendance, version, 'Correzione', JSON.stringify(values), proposal, revision]);
    const version = (await db.query('SELECT updated_at::text AS updated_at FROM timbrature WHERE id=$1', [id(11)])).rows[0].updated_at;
    await login(102);
    await assert.rejects(db.query("SELECT * FROM attendance_hours_export('2026-11-01','2026-11-30',NULL,NULL)"), { code: '42501' });
    await assert.rejects(propose(id(11), version, { ora_ingresso: '09:00' }), { code: '42501' });
    await assert.rejects(db.query('SELECT request_attendance_correction($1,$2::jsonb,$3)', [id(11), '{"ora_ingresso":"09:00"}', '']), { code: '42501' });
    await login(105);
    await assert.rejects(db.query("SELECT * FROM attendance_hours_export('2026-11-01','2026-11-30',NULL,NULL)"), { code: '42501' });
    await login(103);
    assert.equal((await db.query("SELECT * FROM attendance_hours_export('2026-11-01','2026-11-30',$1,NULL)", [id(1)])).rows.length, 1);
    assert.equal((await db.query("SELECT * FROM attendance_hours_export('2026-11-19','2026-11-30',$1,NULL)", [id(1)])).rows.length, 0);
    assert.equal((await db.query("SELECT * FROM attendance_hours_export('2026-11-01','2026-11-17',$1,NULL)", [id(1)])).rows.length, 0);
    assert.equal((await db.query("SELECT * FROM attendance_hours_export('2026-11-01','2026-11-30',$1,'ferie')", [id(1)])).rows.length, 0);
    assert.equal((await db.query("SELECT * FROM attendance_hours_export('2026-11-18','2026-11-18',$1,'normale')", [id(2)])).rows[0].user_id, id(2));
    await assert.rejects(db.query("SELECT * FROM attendance_hours_export('2026-11-30','2026-11-01',NULL,NULL)"), { code: '22023' });
    const proposal = (await propose(id(11), version, { ora_ingresso: '09:00' })).rows[0].id;
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(11)])).rows[0].ora_ingresso, '08:00:00');
    await assert.rejects(propose(id(11), version, { ora_ingresso: '09:30' }), { code: '23505' });
    await login(102);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM attendance_proposals')).rows[0].n, 0);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [proposal]), { code: '40001' });
    await login(101);
    assert.equal((await db.query('SELECT status,after_values FROM attendance_proposals WHERE id=$1', [proposal])).rows[0].after_values.ora_ingresso, '09:00:00');
    await assert.rejects(db.query('SELECT review_attendance_proposal($1,1,$2::jsonb,$3)', [proposal, '{"ora_ingresso":"08:30"}', ' ']), /motivo del rifiuto/);
    await db.query('SELECT review_attendance_proposal($1,1,$2::jsonb,$3)', [proposal, '{"ora_ingresso":"08:30"}', 'Corretto']);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [proposal]), { code: '40001' });
    await login(103);
    await assert.rejects(propose(id(11), version, { ora_ingresso: '08:30' }, proposal, 1), { code: '40001' });
    await propose(id(11), version, { ora_ingresso: '08:30' }, proposal, 2);
    await login(101);
    await db.query('SELECT accept_attendance_proposal($1,3)', [proposal]);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(11)])).rows[0].ora_ingresso, '08:30:00');
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [proposal])).rows[0].status, 'accepted');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM attendance_proposal_events WHERE proposal_id=$1', [proposal])).rows[0].n, 4);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,3)', [proposal]), { code: '40001' });
    await login(103);
    const acceptedAlert = (await db.query('SELECT * FROM unread_attendance_proposal_events()')).rows
        .find(event => event.proposal_id === proposal && event.action === 'accepted');
    const acceptedProposal = (await db.query('SELECT before_values FROM attendance_proposals WHERE id=$1', [proposal])).rows[0];
    assert.equal(acceptedProposal.before_values.ora_ingresso, '08:00:00');
    assert.equal(acceptedAlert.detail.after.ora_ingresso, '08:30:00');
    await login(101);
    await assert.rejects(db.query("UPDATE attendance_proposals SET status='accepted' WHERE id=$1", [proposal]), { code: '42501' });

    const request = (await db.query('SELECT request_attendance_correction($1,$2::jsonb,$3) AS id',
        [id(11), '{"ora_uscita":"16:30"}', 'Uscita errata'])).rows[0].id;
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [request]), { code: '40001' });
    await login(103);
    await db.query('SELECT cancel_attendance_proposal($1,1,$2)', [request, 'Verificato']);
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [request])).rows[0].status, 'cancelled');

    await login(101);
    const noteOnly = (await db.query('SELECT request_attendance_correction($1,$2::jsonb,$3) AS id',
        [id(11), '{}', 'Controllare la pausa'])).rows[0].id;
    await login(103);
    const currentVersion = (await db.query('SELECT updated_at::text AS updated_at FROM timbrature WHERE id=$1', [id(11)])).rows[0].updated_at;
    await propose(id(11), currentVersion, { ora_ingresso: '08:45' }, noteOnly, 1);
    await db.exec(`RESET ROLE; UPDATE timbrature SET note='modificata' WHERE id='${id(11)}'`);
    await login(101);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,2)', [noteOnly]), { code: '40001' });
    const stale = (await db.query('SELECT status,accepted_at FROM attendance_proposals WHERE id=$1', [noteOnly])).rows[0];
    assert.equal(stale.status, 'pending');
    assert.equal(stale.accepted_at, null);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(11)])).rows[0].ora_ingresso, '08:30:00');

    await db.exec(`RESET ROLE;
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,calcolo_versione,stato)
        VALUES ('${id(13)}','${id(1)}','2026-11-20','08:00','17:00',2,'pending'),
               ('${id(14)}','${id(1)}','2026-11-21','08:00','17:00',2,'approved');
        INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato,valore_vecchio,valore_nuovo,motivo,modificato_da)
        VALUES ('${id(14)}','note','prima','dopo','storico','${id(3)}')`);
    const operation = (kind, attendance, updated, values, existing = null, revision = null) =>
        db.query('SELECT propose_attendance_admin_operation($1,$2,$3,$4,$5::jsonb,$6,$7) AS id',
            [kind, attendance, updated, 'Motivo ufficio', JSON.stringify(values), existing, revision]);
    const createValues = {
        user_id: id(1), data: '2026-11-22', data_uscita: '2026-11-22',
        ora_ingresso: '08:00', ora_uscita: '17:00',
        ingresso_at: '2026-11-22T07:00:00Z', uscita_at: '2026-11-22T16:00:00Z',
        tipo: 'normale', note: 'turno nuovo'
    };
    await login(101);
    await assert.rejects(operation('create', id(15), null, createValues), { code: '42501' });
    await login(103);
    await assert.rejects(operation('create', id(15), null, { ...createValues, stato: 'approved' }), { code: '22023' });
    const created = (await operation('create', id(15), null, createValues)).rows[0].id;
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(15)])).rows[0].n, 0);
    await login(102);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [created]), { code: '40001' });
    await login(101);
    await db.query('SELECT accept_attendance_proposal($1,1)', [created]);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(15)])).rows[0].ora_ingresso, '08:00:00');
    await login(103);
    await assert.rejects(operation('create', id(16), null, createValues), { code: '23505' });
    const laterValues = { ...createValues, data: '2026-11-23', data_uscita: '2026-11-23',
        ingresso_at: '2026-11-23T07:00:00Z', uscita_at: '2026-11-23T16:00:00Z' };
    const staleCreate = (await operation('create', id(16), null, laterValues)).rows[0].id;
    await db.exec(`RESET ROLE; INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,calcolo_versione,stato)
        VALUES ('${id(17)}','${id(1)}','2026-11-23','08:30','16:00',2,'approved')`);
    await login(101);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [staleCreate]), { code: '40001' });
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(16)])).rows[0].n, 0);
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [staleCreate])).rows[0].status, 'pending');
    await login(103);
    const pendingVersion = (await db.query('SELECT updated_at::text AS updated_at FROM timbrature WHERE id=$1', [id(13)])).rows[0].updated_at;
    await assert.rejects(operation('decision', id(13), pendingVersion, { other: 'approved' }), { code: '22023' });
    const decision = (await operation('decision', id(13), pendingVersion, { stato: 'rejected' })).rows[0].id;
    assert.equal((await db.query('SELECT stato FROM timbrature WHERE id=$1', [id(13)])).rows[0].stato, 'pending');
    await login(101);
    await db.query('SELECT accept_attendance_proposal($1,1)', [decision]);
    assert.equal((await db.query('SELECT stato FROM timbrature WHERE id=$1', [id(13)])).rows[0].stato, 'rejected');
    await login(103);
    const deleteVersion = (await db.query('SELECT updated_at::text AS updated_at FROM timbrature WHERE id=$1', [id(14)])).rows[0].updated_at;
    const deletion = (await operation('delete', id(14), deleteVersion, {})).rows[0].id;
    await login(101);
    await db.query('SELECT review_attendance_proposal($1,1,$2::jsonb,$3)', [deletion, '{}', 'Non voglio eliminare']);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(14)])).rows[0].n, 1);
    await login(103);
    await propose(id(14), deleteVersion, { ora_ingresso: '08:30' }, deletion, 2);
    assert.equal((await db.query('SELECT kind FROM attendance_proposals WHERE id=$1', [deletion])).rows[0].kind, 'edit');
    await login(101);
    await db.query('SELECT accept_attendance_proposal($1,3)', [deletion]);
    await login(103);
    const revisedVersion = (await db.query('SELECT updated_at::text AS updated_at FROM timbrature WHERE id=$1', [id(14)])).rows[0].updated_at;
    const deletion2 = (await operation('delete', id(14), revisedVersion, {})).rows[0].id;
    await login(101);
    await db.exec(`RESET ROLE; CREATE FUNCTION fail_delete_snapshot() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN IF NEW.action='deleted_snapshot' THEN RAISE EXCEPTION 'audit offline'; END IF; RETURN NEW; END $$;
        CREATE TRIGGER fail_delete_snapshot BEFORE INSERT ON attendance_proposal_events
        FOR EACH ROW EXECUTE FUNCTION fail_delete_snapshot()`);
    await login(101);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [deletion2]), /audit offline/);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(14)])).rows[0].n, 1);
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [deletion2])).rows[0].status, 'pending');
    await db.exec('RESET ROLE; DROP TRIGGER fail_delete_snapshot ON attendance_proposal_events');
    await login(101);
    await db.query('SELECT accept_attendance_proposal($1,1)', [deletion2]);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(14)])).rows[0].n, 0);
    const snapshot = (await db.query("SELECT detail FROM attendance_proposal_events WHERE proposal_id=$1 AND action='deleted_snapshot'", [deletion2])).rows[0].detail;
    assert.equal(snapshot.row.ora_ingresso, '08:30:00');
    assert.ok(snapshot.history.length >= 1);
    await login(103);
    const alerts = (await db.query('SELECT * FROM unread_attendance_proposal_events()')).rows;
    const refusal = alerts.find(event => event.proposal_id === deletion && event.action === 'revision_requested');
    assert.equal(refusal.detail.note, 'Non voglio eliminare');
    assert.equal(refusal.employee_name, 'Raoul Test');
    await db.query('SELECT acknowledge_attendance_proposal_event($1)', [refusal.event_id]);
    assert.ok(!(await db.query('SELECT * FROM unread_attendance_proposal_events()')).rows.some(row => row.event_id === refusal.event_id));
    await login(104);
    assert.ok((await db.query('SELECT * FROM unread_attendance_proposal_events()')).rows.some(row => row.event_id === refusal.event_id));
    await login(102);
    await assert.rejects(db.query('SELECT acknowledge_attendance_proposal_event($1)', [refusal.event_id]), { code: '42501' });
    await login(103);
    const keepVersion = (await db.query('SELECT updated_at::text AS updated_at FROM timbrature WHERE id=$1', [id(15)])).rows[0].updated_at;
    const keep = (await operation('delete', id(15), keepVersion, {})).rows[0].id;
    await login(101);
    await db.query('SELECT review_attendance_proposal($1,1,$2::jsonb,$3)', [keep, '{}', 'Turno corretto']);
    await login(103);
    await operation('delete', id(15), keepVersion, {}, keep, 2);
    await login(101);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [keep]), { code: '40001' });
    await db.query('SELECT review_attendance_proposal($1,3,$2::jsonb,$3)', [keep, '{}', 'Resto contrario']);
    await login(103);
    await db.query('SELECT keep_attendance_proposal($1,4,$2)', [keep, 'Concordato']);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(15)])).rows[0].n, 1);
    await login(101);
    const kept = (await db.query('SELECT * FROM unread_attendance_proposal_events(true)')).rows.find(row => row.proposal_id === keep);
    assert.equal(kept.action, 'kept');
    assert.equal(kept.detail.reason, 'Concordato');
    await db.query('SELECT acknowledge_attendance_proposal_event($1)', [kept.event_id]);
    assert.ok(!(await db.query('SELECT * FROM unread_attendance_proposal_events(true)')).rows.some(row => row.event_id === kept.event_id));
    const requestStale = (await db.query('SELECT request_attendance_correction($1,$2::jsonb,$3) AS id',
        [id(15), '{}', 'Controllare'])).rows[0].id;
    await db.exec(`RESET ROLE; UPDATE timbrature SET note='cambiata' WHERE id='${id(15)}'`);
    await login(103);
    await assert.rejects(db.query('SELECT keep_attendance_proposal($1,1,$2)', [requestStale, 'Verificato']), { code: '40001' });
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [requestStale])).rows[0].status, 'requested');
    await login(101);
    await assert.rejects(db.query("SELECT * FROM attendance_proposal_history('2026-11-01','2026-11-30',NULL,false)"), { code: '42501' });
    await login(105);
    assert.ok((await db.query("SELECT * FROM attendance_proposal_history('2026-11-01','2026-11-30',NULL,false)")).rows.some(row => row.action === 'revision_requested'));
    await assert.rejects(db.query("SELECT * FROM attendance_proposal_history('2026-11-01','2026-11-30',NULL,true)"), { code: '42501' });
    await login(104);
    const historyRows = (await db.query("SELECT * FROM attendance_proposal_history('2026-11-01','2026-11-30',$1,true)", [id(1)])).rows;
    assert.ok(historyRows.some(row => row.action === 'accepted'));
    assert.ok(historyRows.some(row => row.action === 'revision_requested'));
    assert.ok(historyRows.some(row => row.action === 'kept'));
    assert.ok(historyRows.some(row => row.action === 'deleted_snapshot' && row.detail.history.length >= 1));
});
