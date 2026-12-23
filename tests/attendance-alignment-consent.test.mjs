import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';
import '../attendance-utils.js';

const sql = name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('daily alignment remains pending until its recipient accepts, preserving history and rejecting conflicts', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(await sql('tests/attendance-schema.sql'));
    await db.exec(`
        CREATE ROLE anon; CREATE ROLE service_role BYPASSRLS;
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
            timbratura_id uuid REFERENCES timbrature ON DELETE CASCADE, campo_modificato text,
            valore_vecchio text, valore_nuovo text, motivo text, modificato_da uuid);
        CREATE FUNCTION public.get_timbratura_modifiche(timbratura_uuid uuid)
            RETURNS SETOF public.timbrature_modifiche LANGUAGE sql SECURITY DEFINER
            AS $$ SELECT * FROM public.timbrature_modifiche WHERE timbratura_id=timbratura_uuid $$;
        INSERT INTO users(id,nome,cognome,ruolo,stato,auth_id) VALUES
            ('${id(1)}','Office','Test','tecnico','attivo','${id(101)}'),
            ('${id(2)}','Lorenzo','Test','dipendente','attivo','${id(102)}'),
            ('${id(3)}','Raoul','Test','dipendente','attivo','${id(103)}'),
            ('${id(4)}','Other','Test','dipendente','attivo','${id(104)}'),
            ('${id(5)}','Office','Segreteria','segreteria','attivo','${id(105)}'),
            ('${id(6)}','Office','Titolare','titolare','attivo','${id(106)}');
        ALTER TABLE users ENABLE ROW LEVEL SECURITY;
        CREATE POLICY users_select_all ON users FOR SELECT TO authenticated USING (auth.uid() IS NOT NULL);
        GRANT SELECT ON users TO authenticated;
        GRANT ALL ON timbrature, timbrature_modifiche TO service_role;
    `);
    await db.exec(await sql('migrations/add-attendance-intervals.sql'));
    await db.exec(await sql('migrations/add-manual-attendance-breaks.sql'));
    await db.exec(await sql('migrations/attendance-day-alignment.sql'));
    await db.exec(await sql('migrations/attendance-month-alignment.sql'));
    await db.exec(await sql('migrations/attendance-protect-user-identity.sql'));
    await db.exec(await sql('migrations/attendance-clock-access.sql'));
    await db.exec(await sql('migrations/attendance-proposals.sql'));
    await db.exec(`
        CREATE FUNCTION public.web_edit_attendance(uuid,timestamptz,text,jsonb) RETURNS void LANGUAGE plpgsql AS $$ BEGIN RETURN; END $$;
        CREATE FUNCTION public.admin_edit_attendance(uuid,timestamptz,uuid,text,jsonb) RETURNS void LANGUAGE plpgsql AS $$ BEGIN RETURN; END $$;
    `);
    await db.exec(await sql('migrations/attendance-admin-consent.sql'));
    const migration = await sql('migrations/attendance-alignment-consent.sql');
    await db.exec(migration);
    await db.exec(migration);
    await db.exec('SET ROLE service_role');
    await assert.rejects(db.exec('SELECT accept_attendance_day_alignment(NULL::public.attendance_proposals)'), { code: '42501' });
    await assert.rejects(db.exec('DELETE FROM attendance_alignment_audit'), { code: '42501' });
    await db.exec('RESET ROLE');
    await db.exec(`
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(11)}','${id(2)}','2026-11-17','21:11','01:30','2026-11-18',2,'approved'),
               ('${id(12)}','${id(3)}','2026-11-18','08:00','17:00','2026-11-18',2,'approved');
        INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato,motivo,modificato_da)
        VALUES ('${id(12)}','ora_ingresso','rettifica','${id(1)}');
    `);
    const login = async n => db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub','${id(n)}',false)`);
    const snapshot = async employee => (await db.query(
        'SELECT id,updated_at::text AS updated_at FROM timbrature_giornaliere WHERE user_id=$1 AND giorno=$2 ORDER BY id',
        [employee, '2026-11-18'])).rows;
    const source = await snapshot(id(2));
    const target = await snapshot(id(3));
    const propose = () => db.query('SELECT propose_attendance_day_alignment($1,$2,$3,$4,$5::jsonb,$6::jsonb) AS id',
        [id(2), id(3), '2026-11-18', 'Allineamento', JSON.stringify(source), JSON.stringify(target)]);
    await login(102);
    await assert.rejects(propose(), { code: '42501' });
    for (const actor of [105, 106]) {
        await login(actor);
        const proposal = (await propose()).rows[0].id;
        await db.query('SELECT cancel_attendance_proposal($1,1,$2)', [proposal, 'Verifica']);
    }
    await login(101);
    const proposal = (await propose()).rows[0].id;
    const pending = (await db.query('SELECT * FROM attendance_proposals WHERE id=$1', [proposal])).rows[0];
    assert.equal(pending.source_name, 'Lorenzo Test');
    assert.equal(pending.before_values[0].ora_ingresso, '08:00:00');
    assert.equal(pending.after_values[0].ora_ingresso, '21:11:00');
    assert.equal(pending.after_values[0].ora_uscita, '01:30:00');
    assert.equal(pending.after_values[0].data_uscita, '2026-11-18');
    assert.equal((await snapshot(id(3)))[0].id, id(12));
    await assert.rejects(propose(), { code: '23505' });
    await assert.rejects(db.query('SELECT align_attendance_day($1,$2,$3,$4,$5::jsonb,$6::jsonb)',
        [id(2), id(3), '2026-11-18', 'Bypass', JSON.stringify(source), JSON.stringify(target)]), { code: '42501' });
    await login(104);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [proposal]), { code: '40001' });
    await login(103);
    await db.query('SELECT review_attendance_proposal($1,1,$2::jsonb,$3)', [proposal, '{}', 'Controllare la pausa']);
    assert.equal((await snapshot(id(3)))[0].id, id(12));
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [proposal]), { code: '40001' });
    await login(101);
    await db.query('SELECT cancel_attendance_proposal($1,2,$2)', [proposal, 'Da correggere']);
    const replacement = (await propose()).rows[0].id;
    await db.exec(`RESET ROLE; UPDATE timbrature SET note='cambiata' WHERE id='${id(12)}'`);
    await login(103);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [replacement]), { code: '40001' });
    assert.equal((await snapshot(id(3)))[0].id, id(12));
    await login(101);
    await db.query('SELECT cancel_attendance_proposal($1,1,$2)', [replacement, 'Aggiornare']);
    await db.exec('RESET ROLE');
    const fresh = await snapshot(id(3));
    await login(101);
    const approved = (await db.query('SELECT propose_attendance_day_alignment($1,$2,$3,$4,$5::jsonb,$6::jsonb) AS id',
        [id(2), id(3), '2026-11-18', 'Allineamento', JSON.stringify(source), JSON.stringify(fresh)])).rows[0].id;
    await db.exec(`RESET ROLE;
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(13)}','${id(3)}','2026-11-17','20:00','23:00','2026-11-17',2,'approved')`);
    await login(103);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [approved]), { code: '40001' });
    await db.exec(`RESET ROLE; DELETE FROM timbrature WHERE id='${id(13)}';
        ALTER TABLE attendance_alignment_audit ADD CONSTRAINT force_failure CHECK (reason <> 'Allineamento')`);
    await login(103);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [approved]), { code: '23514' });
    assert.equal((await snapshot(id(3)))[0].id, id(12));
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [approved])).rows[0].status, 'pending');
    await db.exec('RESET ROLE; ALTER TABLE attendance_alignment_audit DROP CONSTRAINT force_failure');
    await login(103);
    const started = performance.now();
    await db.query('SELECT accept_attendance_proposal($1,1)', [approved]);
    t.diagnostic(`RPC isolated execution and response: ${(performance.now() - started).toFixed(1)} ms`);
    assert.equal((await snapshot(id(3))).length, 1);
    const row = (await db.query('SELECT ora_ingresso,ora_uscita,data_uscita::text FROM timbrature WHERE user_id=$1', [id(3)])).rows[0];
    assert.deepEqual(row, { ora_ingresso: '21:11:00', ora_uscita: '01:30:00', data_uscita: '2026-11-18' });
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [approved])).rows[0].status, 'accepted');
    await login(101);
    const acceptedAlert = (await db.query('SELECT * FROM unread_attendance_proposal_events()')).rows
        .find(event => event.proposal_id === approved && event.action === 'accepted');
    assert.ok(acceptedAlert);
    assert.equal(acceptedAlert.detail.after[0].ora_ingresso, '21:11:00');
    assert.equal(acceptedAlert.detail.after[0].ora_uscita, '01:30:00');
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [approved]), { code: '40001' });
    await db.exec('RESET ROLE');
    const audit = (await db.query('SELECT * FROM attendance_alignment_audit')).rows[0];
    assert.equal(audit.before_rows[0].id, id(12));
    assert.equal(audit.before_history[0].campo_modificato, 'ora_ingresso');
    const archived = (await db.query("SELECT detail FROM attendance_proposal_events WHERE proposal_id=$1 AND action='deleted_snapshot'", [approved])).rows[0].detail;
    assert.equal(archived.history[0].campo_modificato, 'ora_ingresso');

    await db.exec(await sql('migrations/attendance-replace-day-alignment.sql'));
    await db.exec(await sql('migrations/attendance-replace-day-alignment.sql'));
    await login(101);
    const alignedTarget = await snapshot(id(3));
    const stale = (await db.query('SELECT propose_attendance_day_alignment($1,$2,$3,$4,$5::jsonb,$6::jsonb) AS id',
        [id(2), id(3), '2026-11-18', 'Nuovo allineamento', JSON.stringify(source), JSON.stringify(alignedTarget)])).rows[0].id;
    await db.exec(`RESET ROLE;
        UPDATE timbrature SET note='modificata dopo la proposta' WHERE user_id='${id(3)}';
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(14)}','${id(3)}','2026-11-18','07:10','08:00','2026-11-18',2,'approved')`);
    await login(103);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [stale]), { code: '40001' });
    const currentTarget = await snapshot(id(3));
    const replace = (revision, targetSnapshot) => db.query(
        'SELECT replace_attendance_day_alignment($1,$2,$3,$4,$5,$6,$7::jsonb,$8::jsonb) AS id',
        [stale, revision, id(2), id(3), '2026-11-18', 'Riallineamento', JSON.stringify(source), JSON.stringify(targetSnapshot)]);
    await assert.rejects(replace(1, currentTarget), { code: '42501' });
    await login(101);
    await assert.rejects(replace(2, currentTarget), { code: '40001' });
    await assert.rejects(replace(1, alignedTarget), { code: '40001' });
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [stale])).rows[0].status, 'pending');
    const resent = (await replace(1, currentTarget)).rows[0].id;
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [stale])).rows[0].status, 'cancelled');
    const renewed = (await db.query('SELECT status,before_values FROM attendance_proposals WHERE id=$1', [resent])).rows[0];
    assert.equal(renewed.status, 'pending');
    assert.equal(renewed.before_values.length, 2);
    assert.equal((await db.query("SELECT detail->>'replacement_id' AS id FROM attendance_proposal_events WHERE proposal_id=$1 AND action='replaced'", [stale])).rows[0].id, resent);
    await assert.rejects(replace(1, currentTarget), { code: '40001' });
    await login(103);
    await db.query('SELECT accept_attendance_proposal($1,1)', [resent]);
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [resent])).rows[0].status, 'accepted');
});

test('monthly proposals require individual consent, including new sample shifts', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(await sql('tests/attendance-schema.sql'));
    await db.exec(`
        CREATE ROLE anon; CREATE ROLE service_role BYPASSRLS;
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
            timbratura_id uuid REFERENCES timbrature ON DELETE CASCADE, campo_modificato text,
            valore_vecchio text, valore_nuovo text, motivo text, modificato_da uuid);
        CREATE FUNCTION public.get_timbratura_modifiche(timbratura_uuid uuid)
            RETURNS SETOF public.timbrature_modifiche LANGUAGE sql SECURITY DEFINER
            AS $$ SELECT * FROM public.timbrature_modifiche WHERE timbratura_id=timbratura_uuid $$;
        INSERT INTO users(id,nome,cognome,ruolo,stato,auth_id) VALUES
            ('${id(1)}','Office','Test','tecnico','attivo','${id(101)}'),
            ('${id(2)}','Lorenzo','Test','dipendente','attivo','${id(102)}'),
            ('${id(3)}','Raoul','Test','dipendente','attivo','${id(103)}'),
            ('${id(4)}','Other','Test','dipendente','attivo','${id(104)}');
        ALTER TABLE users ENABLE ROW LEVEL SECURITY;
        CREATE POLICY users_select_all ON users FOR SELECT TO authenticated USING (auth.uid() IS NOT NULL);
        GRANT SELECT ON users TO authenticated;
        GRANT ALL ON timbrature, timbrature_modifiche TO service_role;
    `);
    for (const migration of ['add-attendance-intervals.sql', 'add-manual-attendance-breaks.sql',
        'attendance-day-alignment.sql', 'attendance-month-alignment.sql', 'attendance-protect-user-identity.sql',
        'attendance-clock-access.sql', 'attendance-proposals.sql', 'attendance-alignment-consent.sql',
        'attendance-month-alignment-consent.sql']) await db.exec(await sql(`migrations/${migration}`));
    await db.exec(await sql('migrations/attendance-month-alignment-consent.sql'));
    await db.exec('SET ROLE service_role');
    await assert.rejects(db.exec('SELECT accept_attendance_month_alignment(NULL::public.attendance_proposals)'), { code: '42501' });
    await db.exec('RESET ROLE');
    await db.exec(`
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato,note)
        VALUES ('${id(11)}','${id(2)}','2026-11-18','08:00','17:00','2026-11-18',2,'approved',NULL),
               ('${id(12)}','${id(3)}','2026-11-18','08:15','17:15','2026-11-18',2,'approved','Nota personale'),
               ('${id(13)}','${id(3)}','2026-11-18','20:00','21:00','2026-11-18',2,'approved',NULL),
               ('${id(14)}','${id(4)}','2026-11-18','08:30','17:30','2026-11-18',2,'approved',NULL),
               ('${id(16)}','${id(3)}','2026-11-20','08:05','17:05','2026-11-20',2,'approved',NULL);
        INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato,motivo,modificato_da)
        VALUES ('${id(12)}','note','storico','${id(1)}');
    `);
    const login = async n => db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub','${id(n)}',false)`);
    const expected = (await db.query(`SELECT DISTINCT id,user_id,updated_at::text AS updated_at FROM timbrature_giornaliere
        WHERE giorno >= '2026-11-01' AND giorno < '2026-12-01'
        AND user_id IN ('${id(2)}','${id(3)}','${id(4)}')`)).rows;
    const draft = { id: id(17), ...globalThis.AttendanceUtils.manualInterval('2026-11-20', '08:00', '17:00'),
        pausa_inizio: null, pausa_fine: null, pausa_inizio_at: null, pausa_fine_at: null, pausa_minuti: 0 };
    const assignments = [
        { source_id: id(11), target_id: id(3), target_row_id: id(12) },
        { source_id: id(11), target_id: id(4), target_row_id: id(14) },
        { source_id: id(17), target_id: id(3), target_row_id: id(16) },
        { source_id: id(17), target_id: id(4), target_row_id: null }
    ];
    const propose = () => db.query(
        'SELECT propose_attendance_month_alignment($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb) AS result',
        [id(2), '2026-11-01', 'Correzione', [id(3), id(4)], JSON.stringify(expected),
            [], JSON.stringify([draft]), JSON.stringify(assignments)]);
    await login(102);
    await assert.rejects(propose(), { code: '42501' });
    await login(101);
    await assert.rejects(db.query(
        'SELECT align_attendance_month($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb)',
        [id(2), '2026-11-01', 'Bypass', [id(3), id(4)], JSON.stringify(expected),
            [], JSON.stringify([draft]), JSON.stringify(assignments)]), { code: '42501' });
    const anon = (await db.query(`SELECT has_function_privilege('anon',
        'public.propose_attendance_month_alignment(uuid,date,text,uuid[],jsonb,date[],jsonb,jsonb)', 'EXECUTE') AS allowed`)).rows[0];
    assert.equal(anon.allowed, false);
    const serviceLegacy = (await db.query(`SELECT has_function_privilege('service_role',
        'public.align_attendance_month(uuid,date,text,uuid[],jsonb,date[],jsonb,jsonb)', 'EXECUTE') AS allowed`)).rows[0];
    assert.equal(serviceLegacy.allowed, false);
    const created = (await propose()).rows[0].result;
    await assert.rejects(propose(), /proposta mensile in sospeso/);
    assert.equal(created.proposals, 3);
    const proposals = (await db.query("SELECT id,employee_id,status,before_values,after_values,source_name FROM attendance_proposals WHERE kind='alignment_month'")).rows;
    const byEmployee = employee => proposals.find(row => row.employee_id === employee);
    assert.equal(byEmployee(id(3)).source_name, 'Lorenzo Test');
    assert.equal(byEmployee(id(3)).before_values[0].ora_ingresso, '08:15:00');
    assert.equal(byEmployee(id(3)).after_values[0].ora_ingresso, '08:00:00');
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(12)])).rows[0].ora_ingresso, '08:15:00');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(17)])).rows[0].n, 0);
    await login(103);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [byEmployee(id(3)).id]), /Attendi/);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [byEmployee(id(4)).id]), { code: '40001' });
    await login(102);
    await db.query('SELECT accept_attendance_proposal($1,1)', [byEmployee(id(2)).id]);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(17)])).rows[0].n, 1);
    await db.exec("RESET ROLE; ALTER TABLE attendance_alignment_audit ADD CONSTRAINT force_failure CHECK (target_id <> '" + id(3) + "')");
    await login(103);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [byEmployee(id(3)).id]), { code: '23514' });
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(12)])).rows[0].ora_ingresso, '08:15:00');
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [byEmployee(id(3)).id])).rows[0].status, 'pending');
    await db.exec('RESET ROLE; ALTER TABLE attendance_alignment_audit DROP CONSTRAINT force_failure');
    await login(103);
    await db.query('SELECT accept_attendance_proposal($1,1)', [byEmployee(id(3)).id]);
    assert.equal((await db.query('SELECT ora_ingresso,note FROM timbrature WHERE id=$1', [id(12)])).rows[0].ora_ingresso, '08:00:00');
    assert.equal((await db.query('SELECT note FROM timbrature WHERE id=$1', [id(12)])).rows[0].note, 'Nota personale');
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(13)])).rows[0].ora_ingresso, '20:00:00');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature_modifiche WHERE timbratura_id=$1', [id(12)])).rows[0].n, 2);
    await login(104);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(14)])).rows[0].ora_ingresso, '08:30:00');
    await db.exec(`RESET ROLE; UPDATE timbrature SET ora_ingresso='08:05' WHERE id='${id(11)}'`);
    await login(104);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [byEmployee(id(4)).id]), { code: '40001' });
    await db.exec(`RESET ROLE; UPDATE timbrature SET ora_ingresso='08:00' WHERE id='${id(11)}'`);
    await login(104);
    await db.query('SELECT accept_attendance_proposal($1,1)', [byEmployee(id(4)).id]);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(14)])).rows[0].ora_ingresso, '08:00:00');
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE user_id=$1 AND data=$2', [id(4), '2026-11-20'])).rows[0].n, 1);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [byEmployee(id(4)).id]), { code: '40001' });

    await db.exec(`RESET ROLE;
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(20)}','${id(2)}','2026-11-21','22:00','07:00','2026-11-22',2,'approved'),
               ('${id(21)}','${id(3)}','2026-11-21','22:15','07:15','2026-11-22',2,'approved'),
               ('${id(22)}','${id(4)}','2026-11-21','22:30','07:30','2026-11-22',2,'approved')`);
    const updated = (await db.query(`SELECT DISTINCT id,user_id,updated_at::text AS updated_at FROM timbrature_giornaliere
        WHERE giorno >= '2026-11-01' AND giorno < '2026-12-01'
        AND user_id IN ('${id(2)}','${id(3)}','${id(4)}')`)).rows;
    const nightAssignments = [
        { source_id: id(20), target_id: id(3), target_row_id: id(21) },
        { source_id: id(20), target_id: id(4), target_row_id: id(22) }
    ];
    const proposeNight = excluded => db.query(
        'SELECT propose_attendance_month_alignment($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb) AS result',
        [id(2), '2026-11-01', 'Notturno', [id(3), id(4)], JSON.stringify(updated),
            excluded, '[]', JSON.stringify(nightAssignments)]);
    await login(101);
    await assert.rejects(proposeNight(['2026-11-22']), /giornata esclusa/);
    assert.equal((await proposeNight([])).rows[0].result.proposals, 2);
    const night = (await db.query("SELECT id,employee_id FROM attendance_proposals WHERE reason='Notturno'")).rows;
    const raoul = night.find(row => row.employee_id === id(3)).id;
    const other = night.find(row => row.employee_id === id(4)).id;
    await login(103);
    await db.query('SELECT review_attendance_proposal($1,1,$2::jsonb,$3)', [raoul, '{}', 'Controllare uscita']);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [raoul]), { code: '40001' });
    await login(104);
    await db.query('SELECT accept_attendance_proposal($1,1)', [other]);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(22)])).rows[0].ora_ingresso, '22:00:00');
    await login(103);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(21)])).rows[0].ora_ingresso, '22:15:00');
    await login(101);
    await db.query('SELECT cancel_attendance_proposal($1,2,$2)', [raoul, 'Da rivedere']);
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [raoul])).rows[0].status, 'cancelled');

    await db.exec(`RESET ROLE;
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(31)}','${id(3)}','2026-11-23','08:15','17:15','2026-11-23',2,'approved'),
               ('${id(32)}','${id(2)}','2026-11-24','08:00','17:00','2026-11-24',2,'approved'),
               ('${id(33)}','${id(4)}','2026-11-24','08:30','17:30','2026-11-24',2,'approved')`);
    const snapshot = (await db.query(`SELECT DISTINCT id,user_id,updated_at::text AS updated_at FROM timbrature_giornaliere
        WHERE giorno >= '2026-11-01' AND giorno < '2026-12-01'
        AND user_id IN ('${id(2)}','${id(3)}','${id(4)}')`)).rows;
    const newDraft = { id: id(30), ...globalThis.AttendanceUtils.manualInterval('2026-11-23', '08:00', '17:00'),
        pausa_inizio: null, pausa_fine: null, pausa_inizio_at: null, pausa_fine_at: null, pausa_minuti: 0 };
    const independent = [
        { source_id: id(30), target_id: id(3), target_row_id: id(31) },
        { source_id: id(32), target_id: id(4), target_row_id: id(33) }
    ];
    await login(101);
    await db.query('SELECT propose_attendance_month_alignment($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb)',
        [id(2), '2026-11-01', 'Indipendente', [id(3), id(4)], JSON.stringify(snapshot),
            [], JSON.stringify([newDraft]), JSON.stringify(independent)]);
    const group = (await db.query("SELECT id,employee_id FROM attendance_proposals WHERE reason='Indipendente'")).rows;
    const groupId = employee => group.find(row => row.employee_id === employee).id;
    await login(104);
    await db.query('SELECT accept_attendance_proposal($1,1)', [groupId(id(4))]);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(33)])).rows[0].ora_ingresso, '08:00:00');
    await login(102);
    await db.query('SELECT review_attendance_proposal($1,1,$2::jsonb,$3)', [groupId(id(2)), '{}', 'Turno da rivedere']);
    await login(103);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [groupId(id(3))]), /Attendi/);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(31)])).rows[0].ora_ingresso, '08:15:00');

    await db.exec('RESET ROLE');
    await db.exec(await sql('migrations/attendance-admin-consent.sql'));
    const shiftMigration = await sql('migrations/attendance-month-shift-consent.sql');
    await db.exec(shiftMigration);
    await db.exec(shiftMigration);
    await db.exec(`
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(41)}','${id(2)}','2026-12-01','08:00','17:00','2026-12-01',2,'approved'),
               ('${id(42)}','${id(2)}','2026-12-02','08:00','17:00','2026-12-02',2,'approved'),
               ('${id(43)}','${id(3)}','2026-12-01','08:15','17:15','2026-12-01',2,'approved'),
               ('${id(44)}','${id(3)}','2026-12-02','08:30','17:30','2026-12-02',2,'approved')`);
    const december = (await db.query(`SELECT DISTINCT id,user_id,updated_at::text AS updated_at FROM timbrature_giornaliere
        WHERE giorno >= '2026-12-01' AND giorno < '2027-01-01' AND user_id IN ('${id(2)}','${id(3)}')`)).rows;
    await login(101);
    await db.query('SELECT propose_attendance_month_alignment($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb)',
        [id(2), '2026-12-01', 'Turni separati', [id(3)], JSON.stringify(december), [], '[]',
            JSON.stringify([{ source_id: id(41), target_id: id(3), target_row_id: id(43) },
                { source_id: id(42), target_id: id(3), target_row_id: id(44) }])]);
    const shiftProposal = (await db.query("SELECT id FROM attendance_proposals WHERE reason='Turni separati'")).rows[0].id;
    await login(104);
    await assert.rejects(db.query('SELECT decide_attendance_month_shift($1,1,0,true,NULL)', [shiftProposal]), { code: '40001' });
    await login(103);
    await assert.rejects(db.query('SELECT accept_attendance_proposal($1,1)', [shiftProposal]), /decisione per ogni turno/);
    await assert.rejects(db.query("SELECT review_attendance_proposal($1,1,'{}'::jsonb,'No')", [shiftProposal]), /decisione per ogni turno/);
    await assert.rejects(db.query('SELECT decide_attendance_month_shift($1,1,1,false,$2)', [shiftProposal, ' ']), { code: '22023' });
    await db.exec(`RESET ROLE; ALTER TABLE attendance_alignment_audit
        ADD CONSTRAINT force_shift_failure CHECK (day <> '2026-12-01'::date OR target_id <> '${id(3)}')`);
    await login(103);
    await assert.rejects(db.query('SELECT decide_attendance_month_shift($1,1,0,true,NULL)', [shiftProposal]), { code: '23514' });
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(43)])).rows[0].ora_ingresso, '08:15:00');
    assert.equal((await db.query('SELECT revision FROM attendance_proposals WHERE id=$1', [shiftProposal])).rows[0].revision, 1);
    await db.exec('RESET ROLE; ALTER TABLE attendance_alignment_audit DROP CONSTRAINT force_shift_failure');
    await db.exec(`UPDATE attendance_proposals SET after_values=jsonb_set(after_values,'{0,ora_ingresso}','"07:00:00"'::jsonb)
        WHERE id='${shiftProposal}'`);
    await login(103);
    await assert.rejects(db.query('SELECT decide_attendance_month_shift($1,1,0,true,NULL)', [shiftProposal]), { code: '40001' });
    await db.exec(`RESET ROLE; UPDATE attendance_proposals
        SET after_values=jsonb_set(after_values,'{0}',alignment_payload->'operations'->0->'after')
        WHERE id='${shiftProposal}'`);
    await login(103);
    await db.query('SELECT decide_attendance_month_shift($1,1,0,true,NULL)', [shiftProposal]);
    await assert.rejects(db.query('SELECT decide_attendance_month_shift($1,1,1,false,$2)', [shiftProposal, 'Non posso']), { code: '40001' });
    await db.query('SELECT decide_attendance_month_shift($1,2,1,false,$2)', [shiftProposal, 'Non posso']);
    const result = (await db.query('SELECT status,revision,alignment_payload FROM attendance_proposals WHERE id=$1', [shiftProposal])).rows[0];
    assert.equal(result.status, 'revision_requested');
    assert.equal(result.revision, 3);
    assert.equal(result.alignment_payload.shift_decisions['0'].status, 'accepted');
    assert.equal(result.alignment_payload.shift_decisions['1'].note, 'Non posso');
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(43)])).rows[0].ora_ingresso, '08:00:00');
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(44)])).rows[0].ora_ingresso, '08:30:00');
    await login(101);
    await db.query('SELECT keep_attendance_proposal($1,3,$2)', [shiftProposal, 'Preso atto']);
    assert.equal((await db.query('SELECT status FROM attendance_proposals WHERE id=$1', [shiftProposal])).rows[0].status, 'cancelled');
    const kept = (await db.query("SELECT detail FROM attendance_proposal_events WHERE proposal_id=$1 AND action='kept'", [shiftProposal])).rows[0].detail;
    assert.equal(kept.before.length, 1);
    assert.equal(kept.before[0].ora_ingresso, '08:30:00');

    await db.exec(`RESET ROLE;
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(51)}','${id(3)}','2026-12-10','08:30','17:30','2026-12-10',2,'approved'),
               ('${id(52)}','${id(3)}','2026-12-11','08:30','17:30','2026-12-11',2,'approved')`);
    const snapshot2 = (await db.query(`SELECT DISTINCT id,user_id,updated_at::text AS updated_at FROM timbrature_giornaliere
        WHERE giorno >= '2026-12-01' AND giorno < '2027-01-01' AND user_id IN ('${id(2)}','${id(3)}')`)).rows;
    const drafts = [10, 11].map((day, index) => ({
        id: id(53 + index), ...globalThis.AttendanceUtils.manualInterval(`2026-12-${day}`, '08:00', '17:00'),
        pausa_inizio: null, pausa_fine: null, pausa_inizio_at: null, pausa_fine_at: null, pausa_minuti: 0
    }));
    await login(101);
    await db.query('SELECT propose_attendance_month_alignment($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb)',
        [id(2), '2026-12-01', 'Campione separato', [id(3)], JSON.stringify(snapshot2), [], JSON.stringify(drafts),
            JSON.stringify([{ source_id: id(53), target_id: id(3), target_row_id: id(51) },
                { source_id: id(54), target_id: id(3), target_row_id: id(52) }])]);
    const dependent = (await db.query("SELECT id,employee_id FROM attendance_proposals WHERE reason='Campione separato'")).rows;
    const sourceId = dependent.find(row => row.employee_id === id(2)).id;
    const targetId = dependent.find(row => row.employee_id === id(3)).id;
    await login(103);
    await assert.rejects(db.query('SELECT decide_attendance_month_shift($1,1,0,true,NULL)', [targetId]), /campione deve prima accettare/);
    await login(102);
    await db.query('SELECT decide_attendance_month_shift($1,1,0,true,NULL)', [sourceId]);
    await login(103);
    await db.query('SELECT decide_attendance_month_shift($1,1,0,true,NULL)', [targetId]);
    await assert.rejects(db.query('SELECT decide_attendance_month_shift($1,2,1,true,NULL)', [targetId]), /campione deve prima accettare/);
    await login(102);
    await db.query('SELECT decide_attendance_month_shift($1,2,1,false,$2)', [sourceId, 'Non posso']);
    await login(103);
    await assert.rejects(db.query('SELECT decide_attendance_month_shift($1,2,1,true,NULL)', [targetId]), /campione deve prima accettare/);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(51)])).rows[0].ora_ingresso, '08:00:00');
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(52)])).rows[0].ora_ingresso, '08:30:00');
});
