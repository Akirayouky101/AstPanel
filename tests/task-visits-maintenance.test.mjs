import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('visit_kind separates initial, return and maintenance without copying stock or hours', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(`
    CREATE ROLE anon;
    CREATE ROLE authenticated;
    CREATE SCHEMA auth;
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
      SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    CREATE TABLE users(id uuid PRIMARY KEY, auth_id uuid, ruolo text, stato text, first_login boolean,
      nome text, cognome text, foto_profilo text);
    CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY, enabled boolean);
    CREATE TABLE task_assignments(task_id uuid, user_id uuid);
    CREATE TABLE team_members(team_id uuid, user_id uuid);
    CREATE TABLE task_components(task_id uuid, component_id uuid, quantita numeric);
    CREATE TABLE tasks(id uuid PRIMARY KEY, titolo text, categoria text, stato text,
      assigned_user_id uuid, assigned_team_id uuid, parent_task_id uuid REFERENCES tasks(id),
      data_inizio date, scadenza date, progresso integer, client_id uuid,
      visit_kind text);
    CREATE TABLE task_work_sessions(id uuid PRIMARY KEY, task_id uuid, user_id uuid,
      started_at timestamptz, ended_at timestamptz);
    CREATE TABLE task_work_pauses(id uuid PRIMARY KEY, session_id uuid,
      started_at timestamptz, ended_at timestamptz);
    INSERT INTO users VALUES
      ('${id(1)}','${id(101)}','titolare','attivo',false,'Admin','Test',null),
      ('${id(2)}','${id(102)}','dipendente','attivo',false,'Anna','Test',null),
      ('${id(3)}','${id(103)}','dipendente','attivo',false,'Marco','Test',null);
    INSERT INTO admin_app_access VALUES ('${id(1)}',true);
    INSERT INTO tasks(id,titolo,categoria,stato,assigned_user_id,visit_kind) VALUES
      ('${id(10)}','Impianto','installazione','in_corso','${id(2)}','initial');
    ALTER TABLE tasks ENABLE ROW LEVEL SECURITY;
    GRANT SELECT, INSERT, UPDATE, DELETE ON tasks, task_assignments, team_members, users, admin_app_access, task_components,
      task_work_sessions, task_work_pauses TO authenticated;
  `);
  await db.exec(await readFile(new URL('../migrations/task-authorization.sql', import.meta.url), 'utf8'));
  await db.exec(await readFile(new URL('../migrations/task-visits-and-maintenance.sql', import.meta.url), 'utf8'));

  await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub','${id(101)}',false)`);
  await db.query(`INSERT INTO tasks(id,titolo,categoria,stato,assigned_user_id,parent_task_id,visit_kind)
    VALUES($1,'Rientro','', 'da_fare',$2,$3,'return')`,
    [id(11), id(2), id(10)]);
  await db.query(`INSERT INTO tasks(id,titolo,categoria,stato,assigned_user_id,parent_task_id,visit_kind)
    VALUES($1,'Manutenzione','manutenzione','da_fare',$2,$3,'maintenance')`,
    [id(12), id(3), id(10)]);
  await db.query(`INSERT INTO task_components(task_id,component_id,quantita) VALUES($1,$2,3)`,
    [id(10), id(20)]);
  const components = await db.query('SELECT count(*)::int AS n FROM task_components');
  assert.equal(components.rows[0].n, 1,
    'la manutenzione non copia i materiali della principale');

  await assert.rejects(db.query(`INSERT INTO tasks(id,titolo,stato,visit_kind,parent_task_id)
    VALUES($1,'Iniziale errato','da_fare','initial',$2)`, [id(13), id(10)]),
    { code: '22023' });
  await assert.rejects(db.query(`INSERT INTO tasks(id,titolo,stato,visit_kind)
    VALUES($1,'Rientro isolato','da_fare','return')`, [id(14)]),
    { code: '22023' });
  await db.query(`UPDATE tasks SET visit_kind='maintenance' WHERE id=$1`, [id(11)]);
  const row = (await db.query('SELECT visit_kind,parent_task_id FROM tasks WHERE id=$1', [id(11)])).rows[0];
  assert.equal(row.visit_kind, 'maintenance');
  assert.equal(row.parent_task_id, id(10));

  await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(102)}',false)`);
  await assert.rejects(db.query(`UPDATE tasks SET visit_kind='initial' WHERE id=$1`, [id(11)]),
    { code: '42501' });

  await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(101)}',false)`);
  await db.query(`INSERT INTO task_work_sessions(id,task_id,user_id,started_at,ended_at)
    VALUES($1,$2,$3,now()-interval '2 hour',now())`, [id(30), id(11), id(2)]);
  const summary = (await db.query('SELECT task_work_admin_summary($1) AS result', [id(10)])).rows[0].result;
  assert.equal(summary.root_task_id, id(10));
  assert.equal(summary.maintenance.filter(item => item.task_id === id(11)).length, 1);
  assert.equal(summary.maintenance.filter(item => item.task_id === id(12)).length, 1);
  assert.equal(summary.returns.length, 0);
  assert.equal(summary.sessions[0].visit_kind, 'maintenance');

  await db.exec('RESET ROLE');
  const warehouseAfter = await db.query(`SELECT count(*)::int AS n FROM pg_trigger
    WHERE tgrelid='public.tasks'::regclass
      AND tgname IN ('task_visit_kind_normalize',
                     'task_visit_kind_admin_guard')`);
  assert.equal(warehouseAfter.rows[0].n, 2);
});

test('migration leaves historical tasks and existing update triggers untouched', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(`
    CREATE ROLE anon;
    CREATE ROLE authenticated;
    CREATE TABLE tasks(id uuid PRIMARY KEY, titolo text, categoria text,
      parent_task_id uuid REFERENCES tasks(id) ON DELETE SET NULL,
      data_inizio date, scadenza date, updated_at timestamptz);
    CREATE TABLE users(id uuid PRIMARY KEY, nome text, cognome text);
    CREATE TABLE task_work_sessions(id uuid PRIMARY KEY, task_id uuid, user_id uuid,
      started_at timestamptz, ended_at timestamptz);
    CREATE TABLE task_work_pauses(id uuid PRIMARY KEY, session_id uuid,
      started_at timestamptz, ended_at timestamptz);
    CREATE FUNCTION task_auth_is_admin() RETURNS boolean LANGUAGE sql AS $$
      SELECT nullif(current_setting('test.admin', true), '')::boolean
    $$;
    CREATE TABLE trigger_events(kind text);
    CREATE FUNCTION mock_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN NEW.updated_at := CURRENT_TIMESTAMP; RETURN NEW; END $$;
    CREATE FUNCTION mock_http() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER AS $$
    BEGIN INSERT INTO trigger_events VALUES ('http'); RETURN NEW; END $$;
    CREATE FUNCTION mock_push() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER AS $$
    BEGIN
      IF (to_jsonb(NEW)-'updated_at') = (to_jsonb(OLD)-'updated_at') THEN RETURN NEW; END IF;
      INSERT INTO trigger_events VALUES ('push'); RETURN NEW;
    END $$;
    CREATE TRIGGER update_tasks_updated_at BEFORE UPDATE ON tasks
      FOR EACH ROW EXECUTE FUNCTION mock_updated_at();
    CREATE TRIGGER "notify-on-task" AFTER UPDATE ON tasks
      FOR EACH ROW EXECUTE FUNCTION mock_http();
    CREATE TRIGGER unified_firebase_push AFTER UPDATE ON tasks
      FOR EACH ROW EXECUTE FUNCTION mock_push();
    INSERT INTO tasks VALUES
      ('${id(40)}','Radice','manutenzione',NULL,NULL,NULL,'2020-01-01'),
      ('${id(41)}','Figlio manutenzione','manutenzione','${id(40)}',NULL,NULL,'2020-01-02'),
      ('${id(42)}','Figlio senza categoria',NULL,'${id(41)}',NULL,NULL,'2020-01-03');
    GRANT SELECT, UPDATE ON tasks TO authenticated;
    GRANT SELECT ON users, task_work_sessions, task_work_pauses TO authenticated;
    GRANT EXECUTE ON FUNCTION task_auth_is_admin() TO authenticated;
  `);
  const migration = await readFile(new URL('../migrations/task-visits-and-maintenance.sql', import.meta.url), 'utf8');
  await db.exec(migration);
  await db.exec(migration);
  const legacy = (await db.query('SELECT id, parent_task_id, visit_kind, updated_at::text FROM tasks ORDER BY id')).rows;
  assert.deepEqual(legacy.map(row => row.visit_kind), [null, null, null]);
  assert.deepEqual(legacy.map(row => row.parent_task_id), [null, id(40), id(41)]);
  assert.deepEqual(legacy.map(row => row.updated_at.slice(0, 10)), ['2020-01-01', '2020-01-02', '2020-01-03']);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM trigger_events')).rows[0].n, 0);

  await db.exec('BEGIN');
  await db.query(`UPDATE tasks SET visit_kind='return' WHERE id=$1`, [id(41)]);
  assert.deepEqual((await db.query('SELECT kind FROM trigger_events ORDER BY kind')).rows.map(row => row.kind), ['http', 'push']);
  assert.notEqual((await db.query('SELECT updated_at::text FROM tasks WHERE id=$1', [id(41)])).rows[0].updated_at.slice(0, 10), '2020-01-02');
  await db.exec('ROLLBACK');

  await db.query(`UPDATE tasks SET categoria='altro' WHERE id=$1`, [id(41)]);
  assert.equal((await db.query('SELECT visit_kind FROM tasks WHERE id=$1', [id(41)])).rows[0].visit_kind, null);
  assert.deepEqual((await db.query('SELECT kind FROM trigger_events ORDER BY kind')).rows.map(row => row.kind), ['http', 'push']);
  assert.notEqual((await db.query('SELECT updated_at::text FROM tasks WHERE id=$1', [id(41)])).rows[0].updated_at.slice(0, 10), '2020-01-02');

  await db.exec(`SET ROLE authenticated; SELECT set_config('test.admin','',false)`);
  await assert.rejects(db.query('SELECT task_work_admin_summary($1)', [id(40)]), { code: '42501' });
  await assert.rejects(db.query(`UPDATE tasks SET visit_kind='maintenance' WHERE id=$1`, [id(41)]), { code: '42501' });
  await db.exec(`SELECT set_config('test.admin','true',false)`);
  const summary = (await db.query('SELECT task_work_admin_summary($1) AS result', [id(42)])).rows[0].result;
  assert.equal(summary.root_task_id, id(40));
  assert.equal(summary.initial_task_id, id(40));
  assert.deepEqual(summary.maintenance, []);
  assert.deepEqual(summary.returns, []);
  assert.equal(summary.visibility_unverified, true);
  await db.query(`UPDATE tasks SET visit_kind='maintenance' WHERE id=$1`, [id(41)]);
  await db.exec('RESET ROLE');
  await db.query('DELETE FROM tasks WHERE id=$1', [id(40)]);
  assert.equal((await db.query('SELECT parent_task_id FROM tasks WHERE id=$1', [id(41)])).rows[0].parent_task_id, null);
});
