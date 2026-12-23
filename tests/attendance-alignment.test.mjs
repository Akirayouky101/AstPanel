import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';
import '../attendance-utils.js';

const sql = name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('day alignment is atomic, authorized, concurrent-safe and preserves overnight history', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(await sql('tests/attendance-schema.sql'));
    await db.exec(`
        CREATE ROLE anon;
        CREATE SCHEMA auth;
        CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
        ALTER TABLE users ADD COLUMN auth_id uuid, ADD COLUMN first_login boolean DEFAULT false;
        ALTER TABLE timbrature ADD COLUMN approved_by uuid, ADD COLUMN approved_at timestamptz;
        GRANT USAGE ON SCHEMA public, auth TO authenticated;
        GRANT SELECT ON users TO authenticated;
        CREATE TABLE timbrature_modifiche(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
            timbratura_id uuid REFERENCES timbrature ON DELETE CASCADE,
            campo_modificato text, motivo text, modificato_da uuid);
        INSERT INTO users(id,nome,cognome,ruolo,stato,auth_id) VALUES
            ('${id(1)}','Admin','Test','tecnico','attivo','${id(101)}'),
            ('${id(2)}','Source','Test','dipendente','attivo','${id(102)}'),
            ('${id(3)}','Target','Test','dipendente','attivo','${id(103)}');
    `);
    await db.exec(await sql('migrations/add-attendance-intervals.sql'));
    await db.exec(await sql('migrations/add-manual-attendance-breaks.sql'));
    const migration = await sql('migrations/attendance-day-alignment.sql');
    await db.exec(migration);
    await db.exec(migration);
    await db.exec(`
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(11)}','${id(2)}','2026-11-17','22:00','07:00','2026-11-18',2,'approved'),
               ('${id(12)}','${id(3)}','2026-11-18','08:00','17:00','2026-11-18',2,'approved');
        INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato,motivo,modificato_da)
        VALUES ('${id(12)}','ora_ingresso','rettifica','${id(1)}');
        SELECT set_config('request.jwt.claim.sub','${id(101)}',false);
    `);
    const snapshot = async user => (await db.query(
        'SELECT id, updated_at FROM timbrature_giornaliere WHERE user_id=$1 AND giorno=$2 ORDER BY id',
        [user, '2026-11-18'])).rows;
    const source = await snapshot(id(2));
    const target = await snapshot(id(3));
    const align = (s = source, d = target) => db.query(
        'SELECT align_attendance_day($1,$2,$3,$4,$5::jsonb,$6::jsonb) AS result',
        [id(2), id(3), '2026-11-18', 'Correzione concordata', JSON.stringify(s), JSON.stringify(d)]);

    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(102)}',false)`);
    await assert.rejects(align(), { code: '42501' });
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(101)}',false)`);
    await assert.rejects(align(source, []), { code: '40001' });
    assert.equal((await snapshot(id(3)))[0].id, id(12));

    await db.exec(`INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(13)}','${id(3)}','2026-11-17','20:00','23:00','2026-11-17',2,'approved')`);
    await assert.rejects(align(), /si sovrapporrebbe/);
    assert.equal((await snapshot(id(3)))[0].id, id(12));
    await db.exec(`DELETE FROM timbrature WHERE id='${id(13)}'`);

    await db.exec("ALTER TABLE attendance_alignment_audit ADD CONSTRAINT force_failure CHECK (reason <> 'Correzione concordata')");
    await assert.rejects(align(), { code: '23514' });
    assert.equal((await snapshot(id(3)))[0].id, id(12));
    await db.exec('ALTER TABLE attendance_alignment_audit DROP CONSTRAINT force_failure');
    await db.exec('SET ROLE authenticated');
    const result = (await align()).rows[0].result;
    assert.equal((await db.query('SELECT count(*)::int AS count FROM attendance_alignment_audit')).rows[0].count, 1);
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(102)}',false)`);
    assert.equal((await db.query('SELECT count(*)::int AS count FROM attendance_alignment_audit')).rows[0].count, 0);
    await db.exec('RESET ROLE');
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(101)}',false)`);
    assert.deepEqual(result, { created: 1, removed: 1 });
    const rows = (await db.query('SELECT data::text,data_uscita::text,ora_ingresso,ora_uscita FROM timbrature WHERE user_id=$1', [id(3)])).rows;
    assert.deepEqual(rows.map(row => [row.data, row.data_uscita, row.ora_ingresso, row.ora_uscita]),
        [['2026-11-17', '2026-11-18', '22:00:00', '07:00:00']]);
    const audit = (await db.query('SELECT * FROM attendance_alignment_audit')).rows[0];
    assert.equal(audit.before_rows[0].id, id(12));
    assert.equal(audit.before_history[0].campo_modificato, 'ora_ingresso');
    assert.equal(audit.after_rows.length, 1);
    await assert.rejects(align(), { code: '40001' });
    await db.exec(`INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(14)}','${id(3)}','2026-11-18','08:00','09:00','2026-11-18',2,'pending')`);
    const updatedTarget = await snapshot(id(3));
    await assert.rejects(align(source, updatedTarget), /non approvati/);
    assert.equal((await snapshot(id(3))).length, 2);
});

test('monthly alignment preserves extra shifts and atomically inserts a missing sample shift', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(await sql('tests/attendance-schema.sql'));
    await db.exec(`
        CREATE ROLE anon;
        CREATE SCHEMA auth;
        CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
        ALTER TABLE users ADD COLUMN auth_id uuid, ADD COLUMN first_login boolean DEFAULT false;
        ALTER TABLE timbrature ADD COLUMN approved_by uuid, ADD COLUMN approved_at timestamptz;
        CREATE TABLE timbrature_modifiche(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
            timbratura_id uuid REFERENCES timbrature ON DELETE CASCADE,
            campo_modificato text, valore_vecchio text, valore_nuovo text, motivo text, modificato_da uuid);
        INSERT INTO users(id,nome,cognome,ruolo,stato,auth_id) VALUES
            ('${id(1)}','Admin','Test','tecnico','attivo','${id(101)}'),
            ('${id(2)}','Source','Test','dipendente','attivo','${id(102)}'),
            ('${id(3)}','Target','One','dipendente','attivo','${id(103)}'),
            ('${id(4)}','Target','Two','dipendente','attivo','${id(104)}');
    `);
    await db.exec(await sql('migrations/add-attendance-intervals.sql'));
    await db.exec(await sql('migrations/add-manual-attendance-breaks.sql'));
    await db.exec(await sql('migrations/attendance-day-alignment.sql'));
    const migration = await sql('migrations/attendance-month-alignment.sql');
    await db.exec(migration);
    await db.exec(migration);
    await db.exec(`
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato,note)
        VALUES ('${id(11)}','${id(2)}','2026-11-18','08:00','17:00','2026-11-18',2,'approved',NULL),
               ('${id(12)}','${id(3)}','2026-11-18','08:15','17:15','2026-11-18',2,'approved','Nota personale'),
               ('${id(13)}','${id(3)}','2026-11-18','20:00','21:00','2026-11-18',2,'approved',NULL),
               ('${id(14)}','${id(4)}','2026-11-18','08:30','17:30','2026-11-18',2,'approved',NULL),
               ('${id(15)}','${id(3)}','2026-11-19','08:00','17:00','2026-11-19',2,'approved',NULL),
               ('${id(16)}','${id(3)}','2026-11-20','08:05','17:05','2026-11-20',2,'approved',NULL);
        SELECT set_config('request.jwt.claim.sub','${id(101)}',false);
    `);
    const snapshotMonth = async () => (await db.query(`SELECT DISTINCT id,user_id,updated_at FROM timbrature_giornaliere
        WHERE giorno >= '2026-11-01' AND giorno < '2026-12-01'
            AND user_id IN ('${id(2)}','${id(3)}','${id(4)}')`)).rows;
    let expected = await snapshotMonth();
    const draft = { id: id(17), ...globalThis.AttendanceUtils.manualInterval('2026-11-20', '08:00', '17:00'),
        pausa_inizio: null, pausa_fine: null, pausa_inizio_at: null, pausa_fine_at: null, pausa_minuti: 0 };
    const assignments = [
        { source_id: id(11), target_id: id(3), target_row_id: id(12) },
        { source_id: id(11), target_id: id(4), target_row_id: id(14) },
        { source_id: id(17), target_id: id(3), target_row_id: id(16) },
        { source_id: id(17), target_id: id(4), target_row_id: null }
    ];
    const align = (excluded, changes = assignments, snapshot = expected) => db.query(
        'SELECT align_attendance_month($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb) AS result',
        [id(2), '2026-11-01', 'Correzione concordata', [id(3), id(4)], JSON.stringify(snapshot),
            excluded, JSON.stringify([draft]), JSON.stringify(changes)]);
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(102)}',false)`);
    await assert.rejects(align(['2026-11-19']), { code: '42501' });
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(101)}',false)`);
    await db.exec('BEGIN');
    const partialSnapshot = expected.filter(row => row.user_id !== id(4));
    const partial = await db.query(
        'SELECT align_attendance_month($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb) AS result',
        [id(2), '2026-11-01', 'Correzione', [id(3)], JSON.stringify(partialSnapshot), [], '[]',
            JSON.stringify([{ source_id: id(11), target_id: id(3), target_row_id: id(12) }])]);
    assert.deepEqual(partial.rows[0].result, { created: 0, updated: 1 });
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(14)])).rows[0].ora_ingresso, '08:30:00');
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(15)])).rows[0].ora_ingresso, '08:00:00');
    await db.exec('ROLLBACK');
    await db.exec('BEGIN');
    await db.exec(`INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(30)}','${id(2)}','2026-11-25','08:00','17:00','2026-11-25',2,'pending')`);
    const snapshotWithPending = (await snapshotMonth()).filter(row => row.user_id !== id(4));
    const partialWithPending = await db.query(
        'SELECT align_attendance_month($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb) AS result',
        [id(2), '2026-11-01', 'Correzione', [id(3)], JSON.stringify(snapshotWithPending), [], '[]',
            JSON.stringify([{ source_id: id(11), target_id: id(3), target_row_id: id(12) }])]);
    assert.deepEqual(partialWithPending.rows[0].result, { created: 0, updated: 1 });
    await db.exec('ROLLBACK');
    await db.query("UPDATE timbrature SET stato='pending' WHERE id=$1", [id(11)]);
    expected = await snapshotMonth();
    await assert.rejects(align(['2026-11-19']), /campione non valido/);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(12)])).rows[0].ora_ingresso, '08:15:00');
    await db.query("UPDATE timbrature SET stato='approved' WHERE id=$1", [id(11)]);
    expected = await snapshotMonth();
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(17)])).rows[0].n, 0);
    await assert.rejects(align(['2026-11-19'], [...assignments, assignments[0]]), /abbinato più volte/);
    await db.query("UPDATE timbrature SET stato='pending' WHERE id=$1", [id(16)]);
    expected = await snapshotMonth();
    await assert.rejects(align(['2026-11-19']), /destinazione non valido/);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE id=$1', [id(17)])).rows[0].n, 0);
    await db.query("UPDATE timbrature SET stato='approved' WHERE id=$1", [id(16)]);
    expected = await snapshotMonth();
    await db.exec('SET ROLE authenticated');
    const result = (await align(['2026-11-19'])).rows[0].result;
    await db.exec('RESET ROLE');
    assert.deepEqual(result, { created: 2, updated: 3 });
    const rows = (await db.query('SELECT id,ora_ingresso,note FROM timbrature WHERE id IN ($1,$2,$3,$4) ORDER BY id',
        [id(12), id(13), id(15), id(17)])).rows;
    assert.equal(rows[0].ora_ingresso, '08:00:00');
    assert.equal(rows[0].note, 'Nota personale');
    assert.equal(rows[1].ora_ingresso, '20:00:00');
    assert.equal(rows[2].ora_ingresso, '08:00:00');
    assert.equal(rows[3].id, id(17));
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature_modifiche')).rows[0].n, 3);
    await assert.rejects(align(['2026-11-19']), { code: '40001' });
    await db.exec(`INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,data_uscita,calcolo_versione,stato)
        VALUES ('${id(18)}','${id(2)}','2026-11-21','22:00','07:00','2026-11-22',2,'approved'),
               ('${id(19)}','${id(3)}','2026-11-21','22:15','07:15','2026-11-22',2,'approved')`);
    const updatedSnapshot = (await db.query(`SELECT DISTINCT id,user_id,updated_at FROM timbrature_giornaliere
        WHERE giorno >= '2026-11-01' AND giorno < '2026-12-01'
            AND user_id IN ('${id(2)}','${id(3)}','${id(4)}')`)).rows;
    await assert.rejects(db.query(
        'SELECT align_attendance_month($1,$2,$3,$4,$5::jsonb,$6::date[],$7::jsonb,$8::jsonb)',
        [id(2), '2026-11-01', 'Correzione', [id(3), id(4)], JSON.stringify(updatedSnapshot),
            ['2026-11-19', '2026-11-22'], '[]',
            JSON.stringify([{ source_id: id(18), target_id: id(3), target_row_id: id(19) }])]),
        /attraversa una giornata esclusa/);
    assert.equal((await db.query('SELECT ora_ingresso FROM timbrature WHERE id=$1', [id(19)])).rows[0].ora_ingresso, '22:15:00');
});
