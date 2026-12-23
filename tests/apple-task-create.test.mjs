import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('Apple task creation preserves fields and RLS, rolls back, and retries once', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(`
    CREATE ROLE anon; CREATE ROLE authenticated;
    CREATE SCHEMA auth;
    GRANT USAGE ON SCHEMA auth TO authenticated;
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
      SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    CREATE TABLE users(id uuid PRIMARY KEY);
    CREATE TABLE teams(id uuid PRIMARY KEY);
    CREATE TABLE clients(id uuid PRIMARY KEY);
    CREATE TABLE tasks(
      id uuid PRIMARY KEY, titolo text NOT NULL, descrizione text, indirizzo_lavoro text, categoria text,
      ore_stimate numeric, costo_stimato numeric, priorita text, stato text, wizard_completed boolean,
      progresso integer, note_progresso text, data_inizio date, scadenza date, ora_inizio time, ora_fine time,
      client_id uuid REFERENCES clients, assigned_user_id uuid REFERENCES users,
      assigned_team_id uuid REFERENCES teams, giornate_json text, parent_task_id uuid REFERENCES tasks,
      visit_kind text,
      CHECK ((assigned_user_id IS NOT NULL) <> (assigned_team_id IS NOT NULL))
    );
    CREATE TABLE task_assignments(
      task_id uuid REFERENCES tasks, user_id uuid REFERENCES users, ore_assegnate numeric,
      CHECK (user_id <> '${id(9)}')
    );
    CREATE TABLE components(id uuid PRIMARY KEY, giacenza numeric);
    CREATE TABLE impegni_magazzino(id uuid PRIMARY KEY, quantita_impegnata numeric);
    INSERT INTO users VALUES ('${id(2)}'), ('${id(3)}'), ('${id(9)}');
    INSERT INTO teams VALUES ('${id(4)}');
    INSERT INTO clients VALUES ('${id(5)}');
    INSERT INTO components VALUES ('${id(6)}', 15);
    INSERT INTO impegni_magazzino VALUES ('${id(7)}', 4);
    ALTER TABLE tasks ENABLE ROW LEVEL SECURITY;
    ALTER TABLE task_assignments ENABLE ROW LEVEL SECURITY;
    GRANT SELECT, INSERT ON tasks, task_assignments TO authenticated;
    CREATE POLICY task_select ON tasks FOR SELECT TO authenticated USING (auth.uid() = '${id(101)}');
    CREATE POLICY task_insert ON tasks FOR INSERT TO authenticated WITH CHECK (auth.uid() = '${id(101)}');
    CREATE POLICY assignment_insert ON task_assignments FOR INSERT TO authenticated WITH CHECK (auth.uid() = '${id(101)}');
    CREATE POLICY assignment_select ON task_assignments FOR SELECT TO authenticated USING (auth.uid() = '${id(101)}');
  `);
  const migration = await readFile(new URL('../migrations/apple-task-create.sql', import.meta.url), 'utf8');
  await db.exec(migration);
  await db.exec(migration);
  const privileges = (await db.query(`SELECT
    has_function_privilege('anon','public.apple_admin_create_task(uuid,jsonb,uuid[])','EXECUTE') AS anon,
    has_function_privilege('authenticated','public.apple_admin_create_task(uuid,jsonb,uuid[])','EXECUTE') AS authenticated`)).rows[0];
  assert.deepEqual(privileges, { anon: false, authenticated: true });
  await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '${id(101)}', false)`);

  const values = {
    titolo: 'Intervento sintetico', descrizione: 'Descrizione', indirizzo_lavoro: 'Via esempio 1',
    categoria: 'Installazione', ore_stimate: 7.5, costo_stimato: 245.75, priorita: 'alta',
    stato: 'in_corso', wizard_completed: true, progresso: 35, note_progresso: 'Nota',
    data_inizio: '2026-12-20', scadenza: '2026-12-22', ora_inizio: '08:30', ora_fine: '17:15',
    client_id: id(5), assigned_user_id: id(2), assigned_team_id: null
  };
  const editor = await readFile(new URL('../ASTIOS/ASTPanel/Views/TaskManagementView.swift', import.meta.url), 'utf8');
  const editorValues = editor.split('let values: [String: Any] = [')[1].split('\n            ]')[0];
  const editorKeys = [...editorValues.matchAll(/^\s*"([^"]+)":/gm)].map(match => match[1]).sort();
  assert.deepEqual(editorKeys, Object.keys(values).sort(), 'The test covers every field sent by the Apple editor');
  const create = (taskId, data = values, users = [id(2), id(3)]) =>
    db.query('SELECT public.apple_admin_create_task($1, $2::jsonb, $3::uuid[]) AS result', [taskId, JSON.stringify(data), users]);

  // Discard the first response as if the connection failed after commit.
  await create(id(10));
  const result = (await create(id(10))).rows[0].result;
  for (const key of ['titolo', 'descrizione', 'indirizzo_lavoro', 'categoria', 'priorita', 'stato', 'note_progresso',
    'client_id', 'assigned_user_id', 'assigned_team_id', 'wizard_completed', 'progresso']) {
    assert.equal(result[key], values[key], key);
  }
  assert.equal(Number(result.ore_stimate), 7.5);
  assert.equal(Number(result.costo_stimato), 245.75);
  assert.equal(result.data_inizio.slice(0, 10), values.data_inizio);
  assert.equal(result.scadenza.slice(0, 10), values.scadenza);
  assert.equal(result.ora_inizio, '08:30:00');
  assert.equal(result.ora_fine, '17:15:00');
  assert.equal(result.parent_task_id, null);
  assert.equal(result.giornate_json, null);
  assert.deepEqual((await db.query('SELECT user_id, ore_assegnate FROM task_assignments ORDER BY user_id')).rows.map(row =>
    [row.user_id, Number(row.ore_assegnate)]), [[id(2), 7.5], [id(3), 7.5]]);
  await assert.rejects(create(id(10), { ...values, costo_stimato: 1 }), { code: '22023' });
  await assert.rejects(create(id(11), values, [id(2), id(9)]), { code: '23514' });
  assert.equal((await db.query('SELECT count(*)::int AS n FROM tasks WHERE id=$1', [id(11)])).rows[0].n, 0);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM apple_task_create_receipts WHERE id=$1', [id(11)])).rows[0].n, 0);
  await create(id(11), values, [id(2)]);
  const linked = (await create(id(12), { ...values, parent_task_id: id(10), visit_kind: 'return' })).rows[0].result;
  assert.equal(linked.parent_task_id, id(10));
  assert.equal(linked.visit_kind, 'return');
  await assert.rejects(create(id(12), { ...values, assigned_team_id: id(4) }), { code: '22023' });
  await assert.rejects(create(id(12), values, [id(2), id(2)]), { code: '22023' });

  const teamValues = { ...values, client_id: null, assigned_user_id: null, assigned_team_id: id(4) };
  const team = (await create(id(13), teamValues, [])).rows[0].result;
  assert.equal(team.assigned_team_id, id(4));
  assert.equal(team.assigned_user_id, null);
  assert.equal(team.client_id, null);
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(102)}', false)`);
  await assert.rejects(create(id(14)), { code: '42501' });
  await assert.rejects(create(id(10)));
  await db.exec('RESET ROLE');

  assert.equal((await db.query('SELECT count(*)::int AS n FROM tasks')).rows[0].n, 4);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_assignments')).rows[0].n, 5);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM apple_task_create_receipts')).rows[0].n, 4);
  assert.equal(Number((await db.query('SELECT giacenza FROM components')).rows[0].giacenza), 15);
  assert.equal(Number((await db.query('SELECT quantita_impegnata FROM impegni_magazzino')).rows[0].quantita_impegnata), 4);
  await db.query("UPDATE tasks SET stato='completato' WHERE id=$1", [id(10)]);
  await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '${id(101)}', false)`);
  const maintenance = { ...values, parent_task_id: id(10), visit_kind: 'maintenance' };
  assert.equal((await create(id(15), maintenance)).rows[0].result.visit_kind, 'maintenance');
  assert.equal((await create(id(15), maintenance)).rows[0].result.id, id(15));
  await assert.rejects(create(id(16), { ...values, parent_task_id: id(10), visit_kind: 'return' }), { code: '22023' });
  await db.exec('RESET ROLE');
  assert.equal(Number((await db.query('SELECT giacenza FROM components')).rows[0].giacenza), 15);
  assert.equal(Number((await db.query('SELECT quantita_impegnata FROM impegni_magazzino')).rows[0].quantita_impegnata), 4);
});
