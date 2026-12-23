import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const sql = name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('employee history and acknowledgements are isolated, atomic and include alignment snapshots', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(await sql('tests/attendance-schema.sql'));
    await db.exec(`
        CREATE ROLE anon;
        CREATE ROLE service_role BYPASSRLS;
        CREATE SCHEMA auth;
        CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
        GRANT USAGE ON SCHEMA public, auth TO authenticated;
        ALTER TABLE users ADD COLUMN auth_id uuid, ADD COLUMN first_login boolean DEFAULT false;
        ALTER TABLE timbrature ADD COLUMN approved_by uuid, ADD COLUMN approved_at timestamptz;
        CREATE TABLE timbrature_modifiche(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
            timbratura_id uuid REFERENCES timbrature ON DELETE CASCADE,
            campo_modificato text NOT NULL, valore_vecchio text, valore_nuovo text,
            motivo text NOT NULL, modificato_da uuid NOT NULL, created_at timestamptz DEFAULT now());
        CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY, enabled boolean);
        INSERT INTO users(id,nome,cognome,ruolo,auth_id) VALUES
            ('${id(2)}','Admin','Test','tecnico','${id(102)}'),
            ('${id(3)}','Lorenzo','Test','dipendente','${id(103)}'),
            ('${id(4)}','Raoul','Test','dipendente','${id(104)}');
        UPDATE users SET auth_id='${id(101)}' WHERE id='${id(1)}';
        INSERT INTO admin_app_access VALUES ('${id(2)}', true);
        GRANT SELECT ON users TO authenticated;
        GRANT USAGE ON SCHEMA public TO service_role;
        GRANT SELECT, UPDATE ON timbrature TO service_role;
        GRANT SELECT, UPDATE ON users, admin_app_access TO service_role;
        GRANT SELECT, INSERT ON timbrature_modifiche TO service_role;
    `);
    await db.exec(await sql('migrations/add-attendance-intervals.sql'));
    await db.exec(await sql('migrations/add-manual-attendance-breaks.sql'));
    await db.exec(await sql('migrations/attendance-day-alignment.sql'));
    await db.exec(`
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,stato)
        VALUES ('${id(11)}','${id(4)}','2026-11-18','08:00','17:00','approved');
        INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato,valore_vecchio,valore_nuovo,motivo,modificato_da)
        VALUES ('${id(11)}','ora_ingresso','09:00','08:00','storico','${id(2)}');
    `);
    const migration = await sql('migrations/attendance-employee-changes.sql');
    await db.exec(migration);
    await db.exec(migration);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM attendance_employee_changes WHERE acknowledged_at IS NOT NULL')).rows[0].n, 1);
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(102)}',false)`);
    const edit = (values, version) => db.query(
        'SELECT web_edit_attendance($1,$2,$3,$4::jsonb)',
        [id(11), version, 'Correzione', JSON.stringify(values)]);
    await assert.rejects(edit({ ora_ingresso: '08:15' }, '2000-01-01T00:00:00Z'), { code: '40001' });
    await db.query(`SELECT web_edit_attendance($1, (SELECT updated_at FROM timbrature WHERE id=$1), $2, $3::jsonb)`,
        [id(11), 'Correzione', JSON.stringify({ ora_ingresso: '08:15' })]);
    await db.exec("ALTER TABLE attendance_employee_changes ADD CONSTRAINT force_failure CHECK (reason <> 'force fail')");
    await assert.rejects(db.query(`SELECT web_edit_attendance($1, (SELECT updated_at FROM timbrature WHERE id=$1), $2, $3::jsonb)`,
        [id(11), 'force fail', JSON.stringify({ ora_ingresso: '08:30' })]), { code: '23514' });
    assert.equal((await db.query("SELECT ora_ingresso FROM timbrature WHERE id=$1", [id(11)])).rows[0].ora_ingresso, '08:15:00');
    await db.exec('ALTER TABLE attendance_employee_changes DROP CONSTRAINT force_failure');
    await db.exec(`
        INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato,valore_vecchio,valore_nuovo,motivo,modificato_da)
        VALUES ('${id(11)}','ora_ingresso','fake','fake','falso','${id(2)}');
    `);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM attendance_employee_changes WHERE reason='falso'")).rows[0].n, 0);
    await db.exec(`
        INSERT INTO attendance_alignment_audit(actor_id,source_id,target_id,day,reason,before_rows,before_history,after_rows)
        VALUES ('${id(2)}','${id(3)}','${id(4)}','2026-11-18','Allineamento',
            '[{"data":"2026-11-18","ora_ingresso":"08:00","note":"privata"}]',
            '[]','[{"data":"2026-11-18","ora_ingresso":"09:00","latitudine_ingresso":42}]');
        INSERT INTO attendance_alignment_audit(actor_id,source_id,target_id,day,reason,before_rows,before_history,after_rows)
        VALUES ('${id(2)}','${id(3)}','${id(4)}','2026-11-18','nessuna variazione',
            '[{"data":"2026-11-18","ora_ingresso":"08:00"}]', '[]',
            '[{"data":"2026-11-18","ora_ingresso":"08:00"}]');
    `);
    assert.equal((await db.query("SELECT count(*)::int AS n FROM attendance_employee_changes WHERE reason='nessuna variazione'")).rows[0].n, 0);
    const targetChangeID = (await db.query("SELECT id FROM attendance_employee_changes WHERE acknowledged_at IS NULL LIMIT 1")).rows[0].id;
    await db.exec('SET ROLE authenticated');
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(103)}',false)`);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM attendance_employee_changes')).rows[0].n, 0);
    const allIDs = (await db.query('SELECT acknowledge_attendance_changes(ARRAY[$1::uuid]) AS n', [targetChangeID])).rows[0].n;
    assert.equal(allIDs, 0);
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(104)}',false)`);
    const rows = (await db.query('SELECT * FROM attendance_employee_changes ORDER BY created_at, kind')).rows;
    assert.equal(rows.length, 3);
    assert.equal(rows.filter(row => row.acknowledged_at === null).length, 2);
    const alignment = rows.find(row => row.kind === 'alignment');
    assert.equal(alignment.source_name, 'Lorenzo Test');
    assert.equal(alignment.before_values[0].ora_ingresso, '08:00');
    assert.equal(alignment.after_values[0].ora_ingresso, '09:00');
    assert.equal(alignment.before_values[0].note, undefined);
    assert.equal(alignment.after_values[0].latitudine_ingresso, undefined);
    const unread = rows.filter(row => row.acknowledged_at === null).map(row => row.id);
    await db.query('SELECT acknowledge_attendance_changes($1::uuid[])', [unread]);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM attendance_employee_changes WHERE acknowledged_at IS NULL')).rows[0].n, 0);
    await assert.rejects(db.query('UPDATE attendance_employee_changes SET reason=$1', ['manomesso']), { code: '42501' });
    await db.exec('RESET ROLE');
    await db.exec(`
        UPDATE timbrature SET ingresso_at='2026-11-18 07:15Z', uscita_at='2026-11-18 16:00Z'
            WHERE id='${id(11)}';
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,ingresso_at,uscita_at,stato)
        VALUES ('${id(12)}','${id(3)}','2026-11-18','09:00','18:00',
            '2026-11-18 08:00Z','2026-11-18 17:00Z','approved');
        SELECT set_config('request.jwt.claim.sub','${id(102)}',false);
    `);
    await db.query(`SELECT align_attendance_day($1,$2,'2026-11-18','allineamento effettivo',
        (SELECT jsonb_agg(jsonb_build_object('id',id,'updated_at',updated_at))
            FROM timbrature_giornaliere WHERE user_id=$1 AND giorno='2026-11-18'),
        (SELECT jsonb_agg(jsonb_build_object('id',id,'updated_at',updated_at))
            FROM timbrature_giornaliere WHERE user_id=$2 AND giorno='2026-11-18'))`, [id(3), id(4)]);
    const actual = (await db.query("SELECT * FROM attendance_employee_changes WHERE reason='allineamento effettivo'")).rows[0];
    assert.equal(actual.employee_id, id(4));
    assert.equal(actual.source_name, 'Lorenzo Test');
    assert.equal(actual.before_values[0].ora_ingresso, '08:15:00');
    assert.equal(actual.after_values[0].ora_ingresso, '09:00:00');
    assert.equal(actual.acknowledged_at, null);
    await db.exec('SET ROLE service_role');
    await db.query(`SELECT admin_edit_attendance(id, updated_at, $2, $3, $4::jsonb)
        FROM timbrature WHERE user_id=$1`, [id(4), id(2), 'app admin', JSON.stringify({ ora_ingresso: '09:15' })]);
    await db.exec('RESET ROLE');
    assert.equal((await db.query("SELECT count(*)::int AS n FROM attendance_employee_changes WHERE reason='app admin'")).rows[0].n, 1);
});
