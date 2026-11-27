import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import '../attendance-utils.js';

const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
const sql = name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('Attendance edits and audit are atomic, authorized, concurrent-safe and retain historical breaks', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(await sql('tests/attendance-schema.sql'));
  await db.exec(`
    CREATE ROLE anon; CREATE ROLE service_role;
    ALTER TABLE users ADD COLUMN first_login boolean DEFAULT false;
    CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY REFERENCES users, enabled boolean NOT NULL);
    CREATE TABLE timbrature_modifiche(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
      timbratura_id uuid REFERENCES timbrature ON DELETE CASCADE, campo_modificato varchar(50),
      valore_vecchio text, valore_nuovo text, motivo text NOT NULL, modificato_da uuid REFERENCES users,
      created_at timestamptz DEFAULT now());
    INSERT INTO users(id,nome,cognome,ruolo,stato) VALUES ('${id(1)}','Admin','Test','tecnico','attivo');
    INSERT INTO admin_app_access VALUES ('${id(1)}', true);
  `);
  await db.exec(await sql('migrations/add-attendance-intervals.sql'));
  await db.exec(await sql('migrations/add-manual-attendance-breaks.sql'));
  const migration = await sql('migrations/admin-attendance-edit.sql');
  await db.exec(migration);
  await db.exec(migration);
  const privilege = await db.query(`SELECT has_function_privilege('authenticated',
    'public.admin_edit_attendance(uuid,timestamptz,uuid,text,jsonb)', 'EXECUTE') AS allowed`);
  assert.equal(privilege.rows[0].allowed, false);
  await db.exec('GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO service_role');

  const legacy = (await db.query('SELECT * FROM timbrature LIMIT 1')).rows[0];
  const edit = (recordId, version, actor, reason, values) => db.query(
    'SELECT public.admin_edit_attendance($1,$2,$3,$4,$5::jsonb) AS result',
    [recordId, version, actor, reason, JSON.stringify(values)]);
  await db.exec('SET ROLE service_role');
  const saved = (await edit(legacy.id, legacy.updated_at, id(1), 'Correzione', { note: 'Nuova nota' })).rows[0].result;
  await db.exec('RESET ROLE');
  assert.equal(saved.pausa_minuti, 60);
  assert.equal(Number(saved.ore_lavorate), 8);
  assert.equal(saved.note, 'Nuova nota');
  const audit = await db.query('SELECT campo_modificato,valore_vecchio,valore_nuovo,motivo FROM timbrature_modifiche');
  assert.deepEqual(audit.rows.map(x => x.campo_modificato), ['note']);
  assert.equal(audit.rows[0].valore_nuovo, 'Nuova nota');
  await assert.rejects(edit(legacy.id, legacy.updated_at, id(1), 'conflitto', { note: 'Persa' }), { code: '40001' });
  await assert.rejects(edit(legacy.id, saved.updated_at, id(1), 'vietato', { stato: 'rejected' }), { code: '22023' });

  await db.exec("ALTER TABLE timbrature_modifiche ADD CONSTRAINT audit_forced_failure CHECK (motivo <> 'fallimento')");
  await assert.rejects(edit(legacy.id, saved.updated_at, id(1), 'fallimento', { note: 'Non salvata' }), { code: '23514' });
  assert.equal((await db.query('SELECT note FROM timbrature WHERE id=$1', [legacy.id])).rows[0].note, 'Nuova nota');
  assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature_modifiche')).rows[0].n, 1);
  const interval = globalThis.AttendanceUtils.manualInterval('2026-03-28', '22:00', '06:00');
  const night = (await edit(legacy.id, saved.updated_at, id(1), 'Turno notturno', interval)).rows[0].result;
  assert.equal(night.data_uscita, '2026-03-29');
  assert.equal(Number(night.ore_lavorate), 6);
  assert.equal(night.pausa_minuti, 60);
  await db.query('UPDATE admin_app_access SET enabled=false WHERE user_id=$1', [id(1)]);
  await assert.rejects(edit(legacy.id, night.updated_at, id(1), 'revocato', { note: 'No' }), { code: '42501' });
});
