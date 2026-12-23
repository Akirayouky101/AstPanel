import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const sql = name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('legacy history is private, month-filtered, paginated and excludes new changes', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(await sql('tests/attendance-schema.sql'));
    await db.exec(`
        CREATE ROLE anon; CREATE ROLE service_role BYPASSRLS;
        CREATE SCHEMA auth;
        CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
        GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
        ALTER TABLE users ADD COLUMN auth_id uuid, ADD COLUMN first_login boolean DEFAULT false;
        ALTER TABLE timbrature ADD COLUMN posizione_gps jsonb;
        CREATE TABLE timbrature_modifiche(
            id uuid PRIMARY KEY DEFAULT gen_random_uuid(), timbratura_id uuid REFERENCES timbrature ON DELETE CASCADE,
            campo_modificato text, valore_vecchio text, valore_nuovo text, motivo text,
            modificato_da uuid, created_at timestamptz DEFAULT now());
        INSERT INTO users(id,nome,cognome,ruolo,stato,auth_id) VALUES
            ('${id(1)}','Raoul','Test','dipendente','attivo','${id(101)}'),
            ('${id(2)}','Lorenzo','Test','dipendente','attivo','${id(102)}');
    `);
    await db.exec(await sql('migrations/add-attendance-intervals.sql'));
    await db.exec(await sql('migrations/add-manual-attendance-breaks.sql'));
    await db.exec(await sql('migrations/attendance-day-alignment.sql'));
    await db.exec(await sql('migrations/attendance-proposals.sql'));
    await db.exec(`
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,stato)
        VALUES ('${id(11)}','${id(1)}','2026-11-18','08:00','17:00','approved'),
               ('${id(12)}','${id(2)}','2026-11-18','09:00','17:00','approved');
        INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato,valore_vecchio,valore_nuovo,motivo,created_at)
        VALUES ('${id(11)}','pausa_fine','13:00','13:30','Storico','2026-11-19'),
               ('${id(12)}','ora_ingresso','08:00','09:00','Privato','2026-11-19');
        INSERT INTO attendance_alignment_audit(actor_id,source_id,target_id,day,reason,before_rows,before_history,after_rows,created_at)
        VALUES ('${id(2)}','${id(2)}','${id(1)}','2026-11-20','Allineato',
            '[{"data":"2026-11-20","ora_ingresso":"08:00","posizione_gps":{"secret":"private"}}]',
            '[{"campo_modificato":"ora_uscita","valore_vecchio":"16:00","valore_nuovo":"17:00","motivo":"precedente","posizione_gps":"private"}]',
            '[{"data":"2026-11-20","ora_ingresso":"09:00"}]','2026-11-21');
    `);
    const migration = await sql('migrations/attendance-legacy-history.sql');
    await db.exec(migration);
    const cutoff = (await db.query('SELECT installed_at::text AS stamp FROM attendance_history_cutover')).rows[0].stamp;
    await db.exec(migration);
    assert.equal((await db.query('SELECT installed_at::text AS stamp FROM attendance_history_cutover')).rows[0].stamp, cutoff);
    await db.exec(`
        INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato,valore_vecchio,valore_nuovo,motivo,created_at)
        VALUES ('${id(11)}','pausa_fine','13:30','14:00','Nuovo',clock_timestamp() + interval '1 second');
        SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub','${id(101)}',false);
    `);
    const query = (from, to, offset = 0, limit = 200) =>
        db.query('SELECT * FROM attendance_legacy_history($1,$2,$3,$4)', [from, to, offset, limit]);
    const rows = (await query('2026-11-01', '2026-11-30')).rows;
    assert.equal(rows.length, 2);
    assert.equal(rows[0].source_name, 'Lorenzo Test');
    assert.equal(rows[0].history[0].valore_nuovo, '17:00');
    assert.ok(!JSON.stringify(rows).includes('posizione_gps'));
    assert.equal(rows[1].before_values.pausa_fine, '13:00');
    assert.equal((await query('2026-11-01', '2026-11-30', 1, 1)).rows[0].id, rows[1].id);
    assert.equal((await query('2026-10-01', '2026-10-31')).rows.length, 0);
    await assert.rejects(query('2026-11-30', '2026-11-01'), { code: '22023' });
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(102)}',false)`);
    const other = (await query('2026-11-01', '2026-11-30')).rows;
    assert.equal(other.length, 1);
    assert.equal(other[0].reason, 'Privato');
    await db.exec('RESET ROLE; SET ROLE anon');
    await assert.rejects(query('2026-11-01', '2026-11-30'), { code: '42501' });
});
