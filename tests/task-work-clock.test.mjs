import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';

const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
const { summarize } = createRequire(import.meta.url)('../task-work-summary.js');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('La timbratura server è autorizzata, separata, serializzata e ripetibile', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(`
    CREATE ROLE anon; CREATE ROLE authenticated;
    CREATE SCHEMA auth; GRANT USAGE ON SCHEMA auth TO authenticated;
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
      SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    CREATE TABLE users(id uuid PRIMARY KEY, auth_id uuid UNIQUE, stato text, ruolo text, first_login boolean, nome text, cognome text);
    CREATE TABLE tasks(id uuid PRIMARY KEY, assigned_user_id uuid, assigned_team_id uuid, parent_task_id uuid, stato text, titolo text, progresso integer DEFAULT 0);
    CREATE TABLE task_assignments(task_id uuid, user_id uuid);
    CREATE TABLE team_members(team_id uuid, user_id uuid);
    CREATE TABLE timbrature(id uuid PRIMARY KEY);
    CREATE FUNCTION public.can_access_admin_app() RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
    GRANT SELECT ON users, tasks, task_assignments, team_members TO authenticated;
    GRANT UPDATE ON tasks TO authenticated;
    ALTER TABLE tasks ENABLE ROW LEVEL SECURITY;
    CREATE POLICY visible_tasks ON tasks FOR SELECT TO authenticated USING (
      auth.uid() = '${id(104)}'::uuid OR id <> '${id(13)}'::uuid
    );
    CREATE POLICY update_tasks ON tasks FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
    CREATE POLICY users_read ON users FOR SELECT TO authenticated USING (true);
    INSERT INTO users VALUES
      ('${id(1)}','${id(101)}','attivo','titolare',false,'Admin','Test'),
      ('${id(2)}','${id(102)}','attivo','dipendente',false,'Anna','Test'),
      ('${id(3)}','${id(103)}','attivo','dipendente',false,'Marco','Test'),
      ('${id(4)}','${id(104)}','attivo','dipendente',false,'Nascosto','Test');
    INSERT INTO tasks(id, assigned_user_id, assigned_team_id, parent_task_id, stato, titolo) VALUES
      ('${id(10)}','${id(2)}',null,null,'in_corso','Principale'),
      ('${id(11)}',null,'${id(20)}','${id(10)}','da_fare','Rientro'),
      ('${id(12)}',null,null,null,'in_corso','Altra'),
      ('${id(13)}','${id(4)}',null,'${id(10)}','in_corso','Nascosta');
    INSERT INTO team_members VALUES ('${id(20)}','${id(2)}');
    ALTER TABLE users ADD COLUMN foto_profilo text;
    ALTER TABLE tasks ADD COLUMN note_progresso text;
    CREATE TABLE admin_app_access(user_id uuid, enabled boolean);
  `);
  await db.exec(await readFile(new URL('../migrations/task-authorization.sql', import.meta.url), 'utf8'));
  const sql = await readFile(new URL('../migrations/task-work-clock.sql', import.meta.url), 'utf8');
  await db.exec(sql);
  await db.exec(sql);
  await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '${id(102)}', false)`);
  const action = (request, task, op) => db.query('SELECT public.task_work_action($1,$2,$3) AS result', [id(request), id(task), op]);
  const state = task => db.query('SELECT public.task_work_my_state($1) AS state', [id(task)]).then(r => r.rows[0].state);

  await db.query('UPDATE tasks SET progresso=25 WHERE id=$1', [id(10)]);
  await db.query("UPDATE tasks SET note_progresso='Nota' WHERE id=$1", [id(10)]);
  const first = (await action(30, 10, 'start')).rows[0].result;
  assert.deepEqual((await action(30, 10, 'start')).rows[0].result, first);
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(101)}', false);
    UPDATE tasks SET assigned_user_id = null WHERE id='${id(10)}';
    SELECT set_config('request.jwt.claim.sub', '${id(102)}', false)`);
  assert.deepEqual((await action(30, 10, 'start')).rows[0].result, first,
    'la ricevuta già confermata rimane ripetibile anche dopo la rimozione dell’assegnazione');
  await assert.rejects(action(46, 10, 'pause'), /non assegnata/);
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(101)}', false);
    UPDATE tasks SET assigned_user_id = '${id(2)}' WHERE id='${id(10)}';
    SELECT set_config('request.jwt.claim.sub', '${id(102)}', false)`);
  await assert.rejects(action(31, 10, 'start'), /già aperta/);
  await assert.rejects(action(32, 11, 'start'), /già aperta/);
  await assert.rejects(action(30, 10, 'pause'), /già utilizzato/);
  await action(33, 10, 'pause');
  let reopened = await state(10);
  assert.equal(reopened.open_task_id, id(10));
  assert.equal(reopened.sessions[0].pauses[0].ended_at, null);
  await action(34, 10, 'resume');
  await action(35, 10, 'pause');
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(101)}', false)`);
  const openReport = (await db.query('SELECT public.task_work_admin_summary($1) AS summary', [id(10)])).rows[0].summary;
  assert.equal(openReport.sessions[0].user_name, 'Anna Test');
  assert.equal(openReport.sessions[0].ended_at, null);
  assert.equal(openReport.sessions[0].pauses[1].ended_at, null);
  await db.exec(`UPDATE tasks SET stato='completato' WHERE id='${id(10)}';
    SELECT set_config('request.jwt.claim.sub', '${id(102)}', false)`);
  assert.equal((await state(10)).sessions[0].ended_at, null, 'una sessione aperta al 100% resta visibile');
  const finish = (await action(36, 10, 'finish')).rows[0].result;
  assert.deepEqual((await action(36, 10, 'finish')).rows[0].result, finish);
  reopened = await state(10);
  assert.equal(reopened.open_task_id, null);
  assert.equal(reopened.sessions[0].pauses.length, 2);
  assert.ok(reopened.sessions[0].pauses.every(p => p.ended_at));
  await assert.rejects(action(37, 10, 'start'), /non è aperta/);
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(101)}', false);
    UPDATE tasks SET stato='in_corso' WHERE id='${id(10)}';
    SELECT set_config('request.jwt.claim.sub', '${id(102)}', false)`);
  const simultaneous = await Promise.allSettled([action(37, 10, 'start'), action(43, 10, 'start')]);
  assert.equal(simultaneous.filter(result => result.status === 'fulfilled').length, 1);
  assert.equal(simultaneous.filter(result => result.status === 'rejected').length, 1);
  await action(38, 10, 'finish');
  await action(39, 11, 'start');
  assert.equal((await state(11)).open_task_id, id(11));
  await action(47, 11, 'pause');
  assert.equal((await state(11)).sessions[0].pauses[0].ended_at, null);
  await action(48, 11, 'resume');
  assert.ok((await state(11)).sessions[0].pauses[0].ended_at);
  await action(40, 11, 'finish');
  assert.equal((await state(11)).open_task_id, null);
  assert.equal((await state(11)).sessions[0].task_id, id(11));
  assert.equal((await state(10)).sessions.length, 2);
  await assert.rejects(action(41, 12, 'start'), /non assegnata/);
  await assert.rejects(state(12), /non assegnata/);

  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(103)}', false)`);
  await assert.rejects(action(42, 10, 'start'), /non assegnata/);
  await assert.rejects(state(10), /non assegnata/);
  await assert.rejects(db.query('SELECT public.task_work_admin_summary($1)', [id(10)]), /amministrativo/);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_work_sessions')).rows[0].n, 0);
  await assert.rejects(db.query('INSERT INTO task_work_sessions VALUES ($1,$2,$3,now(),null)', [id(80), id(10), id(3)]));
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(104)}', false)`);
  await action(44, 13, 'start');
  await action(45, 13, 'finish');
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(101)}', false)`);
  await db.query('UPDATE tasks SET progresso=25 WHERE id=$1', [id(10)]);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_work_sessions')).rows[0].n, 3,
    'l’amministratore non vede sessioni di lavorazioni nascoste dalle policy esistenti');
  const report = (await db.query('SELECT public.task_work_admin_summary($1) AS summary', [id(11)])).rows[0].summary;
  assert.equal(report.root_task_id, id(10));
  assert.equal(report.visibility_unverified, true);
  assert.equal(report.sessions.length, 3);
  assert.ok(report.sessions.every(s => s.task_id !== id(13)), 'i rientri nascosti non aggirano le policy');
  assert.ok(report.sessions.every(s => s.user_name === 'Anna Test'));
  assert.ok(report.sessions.some(s => s.task_title === 'Rientro'));
  assert.equal(report.sessions.find(s => s.pauses.length === 2).pauses.length, 2);
  await assert.rejects(db.query('SELECT public.task_work_admin_summary($1)', [id(13)]), /non disponibile/);
  await db.exec('RESET ROLE');
  await db.exec(`
    INSERT INTO task_assignments VALUES ('${id(10)}','${id(3)}');
    INSERT INTO task_work_sessions VALUES
      ('${id(70)}','${id(10)}','${id(2)}','2026-12-09 07:00Z','2026-12-09 11:00Z'),
      ('${id(71)}','${id(11)}','${id(2)}','2026-12-10 12:00Z','2026-12-10 14:00Z'),
      ('${id(72)}','${id(10)}','${id(3)}','2026-12-10 08:00Z',null);
    INSERT INTO task_work_pauses VALUES
      ('${id(75)}','${id(70)}','2026-12-09 08:00Z','2026-12-09 08:15Z'),
      ('${id(76)}','${id(70)}','2026-12-09 09:00Z','2026-12-09 09:15Z'),
      ('${id(77)}','${id(72)}','2026-12-10 08:30Z',null);
    SET ROLE authenticated;
  `);
  const synthetic = (await db.query('SELECT public.task_work_admin_summary($1) AS summary', [id(10)])).rows[0].summary;
  const people = summarize(synthetic.sessions.filter(s => [id(70), id(71), id(72)].includes(s.id)).map(s => ({
    userId: s.user_id, userName: s.user_name, taskId: s.task_id, taskTitle: s.task_title,
    startedAt: s.started_at, endedAt: s.ended_at,
    pauses: s.pauses.map(p => ({ startedAt: p.started_at, endedAt: p.ended_at }))
  })));
  const anna = people.find(p => p.name === 'Anna Test');
  assert.equal(anna.milliseconds, 5.5 * 3600000);
  assert.deepEqual(anna.days.map(day => day.milliseconds), [3.5 * 3600000, 2 * 3600000]);
  const marco = people.find(p => p.name === 'Marco Test');
  assert.equal(marco.partial, true);
  assert.equal(marco.milliseconds, 0.5 * 3600000);
  await db.exec('RESET ROLE');
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_work_sessions')).rows[0].n, 7);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature')).rows[0].n, 0);

  await db.exec(`UPDATE task_work_pauses SET ended_at='2026-12-10 08:45Z' WHERE id='${id(77)}';
    UPDATE task_work_sessions SET ended_at='2026-12-10 09:00Z' WHERE id='${id(72)}';
    INSERT INTO tasks(id, assigned_user_id, parent_task_id, stato, titolo)
    VALUES ('${id(14)}','${id(2)}','${id(10)}','da_fare','Manutenzione');
    INSERT INTO task_assignments VALUES ('${id(11)}','${id(3)}'), ('${id(14)}','${id(3)}');
    SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '${id(102)}', false)`);
  await action(90, 14, 'start');
  await action(91, 14, 'pause');
  assert.equal((await state(14)).open_task_id, id(14));
  assert.equal((await state(14)).sessions[0].pauses[0].ended_at, null);
  await action(92, 14, 'resume');
  await action(93, 14, 'finish');
  assert.equal((await state(14)).open_task_id, null);
  assert.equal((await state(14)).sessions[0].task_id, id(14));

  await action(94, 11, 'start');
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(103)}', false)`);
  await action(95, 11, 'start');
  assert.equal((await state(11)).open_task_id, id(11));
  await action(96, 11, 'finish');
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(102)}', false)`);
  assert.equal((await state(11)).open_task_id, id(11));
  await action(97, 11, 'finish');
});
