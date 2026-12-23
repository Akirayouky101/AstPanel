import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';
import { runInNewContext } from 'node:vm';

const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const source = path => readFile(new URL(`../${path}`, import.meta.url), 'utf8');

async function fixture(t) {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(`
    CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role BYPASSRLS;
    CREATE SCHEMA auth; GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
      SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    CREATE TABLE users(id uuid PRIMARY KEY, auth_id uuid UNIQUE, ruolo text, stato text,
      first_login boolean, nome text, cognome text, foto_profilo text);
    CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY REFERENCES users, enabled boolean,
      updated_by uuid REFERENCES users, updated_at timestamptz);
    CREATE TABLE clients(id uuid PRIMARY KEY);
    CREATE TABLE teams(id uuid PRIMARY KEY);
    CREATE TABLE tasks(id uuid PRIMARY KEY, titolo text, descrizione text, categoria text,
      indirizzo_lavoro text, client_id uuid REFERENCES clients, assigned_user_id uuid REFERENCES users,
      assigned_team_id uuid REFERENCES teams, priorita text, data_inizio date, scadenza date,
      ora_inizio time, ora_fine time, giornate_json text, ore_stimate numeric, costo_stimato numeric,
      stato text, wizard_completed boolean, progresso integer DEFAULT 0, created_by uuid REFERENCES users,
      parent_task_id uuid REFERENCES tasks, preventivo_id uuid, note_progresso text, firma_cliente text,
      firma_timestamp timestamptz, pdf_report_url text, updated_at timestamptz, data_completamento date,
      visit_kind text,
      CHECK ((assigned_user_id IS NOT NULL) <> (assigned_team_id IS NOT NULL)));
    CREATE TABLE task_assignments(task_id uuid REFERENCES tasks, user_id uuid REFERENCES users,
      ruolo_assegnazione text, ore_assegnate numeric);
    CREATE TABLE team_members(team_id uuid REFERENCES teams, user_id uuid REFERENCES users);
    CREATE TABLE components(id uuid PRIMARY KEY, deleted_at timestamptz, giacenza numeric DEFAULT 10);
    CREATE TABLE preventivi(id uuid PRIMARY KEY, cliente_id uuid REFERENCES clients, stato text);
    CREATE TABLE task_preventivi(task_id uuid REFERENCES tasks, preventivo_id uuid REFERENCES preventivi);
    CREATE TABLE task_components(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), task_id uuid REFERENCES tasks,
      component_id uuid REFERENCES components, quantita numeric(12,2));
    CREATE TABLE impegni_magazzino(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), prodotto_id uuid,
      quantita_impegnata numeric, tipo_impegno text, lavorazione_id uuid, stato text, created_by uuid,
      note text, created_at timestamptz DEFAULT now());
    CREATE FUNCTION can_access_admin_app() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$
      SELECT EXISTS (SELECT 1 FROM users u JOIN admin_app_access a ON a.user_id=u.id
        WHERE u.auth_id=auth.uid() AND u.stato='attivo' AND a.enabled)
    $$;
    CREATE FUNCTION calcola_carico_lavoro(uuid,date DEFAULT CURRENT_DATE,date DEFAULT CURRENT_DATE)
      RETURNS TABLE(n bigint) LANGUAGE plpgsql SECURITY DEFINER AS $$ BEGIN RETURN QUERY SELECT count(*) FROM tasks; END $$;
    CREATE FUNCTION get_dashboard_disponibilita() RETURNS TABLE(n bigint)
      LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$ BEGIN RETURN QUERY SELECT count(*) FROM tasks; END $$;
    CREATE FUNCTION trova_n_dipendenti_disponibili(date,date,numeric DEFAULT 8,integer DEFAULT 3)
      RETURNS TABLE(n bigint) LANGUAGE plpgsql SECURITY DEFINER AS $$ BEGIN RETURN QUERY SELECT count(*) FROM users; END $$;
    ALTER TABLE tasks ENABLE ROW LEVEL SECURITY;
    ALTER TABLE task_assignments ENABLE ROW LEVEL SECURITY;
    ALTER TABLE users ENABLE ROW LEVEL SECURITY;
    CREATE POLICY tasks_legacy ON tasks FOR ALL TO authenticated USING (true) WITH CHECK (true);
    CREATE POLICY assignments_legacy ON task_assignments FOR ALL TO authenticated USING (true) WITH CHECK (true);
    CREATE POLICY users_read ON users FOR SELECT TO authenticated USING (true);
    CREATE POLICY users_write_legacy ON users FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
    GRANT ALL ON tasks, task_assignments, team_members, users, admin_app_access TO anon, authenticated, service_role;
    GRANT UPDATE(assigned_user_id) ON tasks TO PUBLIC;
    GRANT INSERT(team_id,user_id) ON team_members TO PUBLIC;
    GRANT UPDATE(auth_id,ruolo,first_login) ON users TO authenticated;
    GRANT SELECT ON clients, teams TO authenticated;
    GRANT SELECT, INSERT, UPDATE, DELETE ON task_components TO authenticated;
    INSERT INTO users VALUES
      ('${id(1)}','${id(101)}','titolare','attivo',false,'Admin','Test',null),
      ('${id(2)}','${id(102)}','dipendente','attivo',false,'Assegnato','Test',null),
      ('${id(3)}','${id(103)}','dipendente','attivo',false,'Altro','Test',null),
      ('${id(4)}','${id(104)}','dipendente','attivo',false,'Admin app','Test',null),
      ('${id(5)}','${id(105)}','dipendente','sospeso',false,'Sospeso','Test',null),
      ('${id(6)}','${id(106)}','tecnico','attivo',true,'Primo login','Test',null),
      ('${id(7)}','${id(107)}','tecnico','attivo',false,'Tecnico','Test',null),
      ('${id(8)}','${id(108)}','segreteria','attivo',false,'Ufficio','Test',null);
    INSERT INTO admin_app_access VALUES ('${id(1)}',true),('${id(4)}',true),('${id(6)}',true);
    INSERT INTO clients VALUES ('${id(20)}');
    INSERT INTO teams VALUES ('${id(21)}'),('${id(22)}');
    INSERT INTO components(id) VALUES ('${id(23)}');
    INSERT INTO tasks(id,titolo,assigned_user_id,assigned_team_id,parent_task_id,stato,client_id) VALUES
      ('${id(10)}','Principale','${id(2)}',null,null,'in_corso','${id(20)}'),
      ('${id(11)}','Rientro',null,'${id(21)}','${id(10)}','da_fare','${id(20)}'),
      ('${id(12)}','Multipla','${id(1)}',null,null,'in_corso','${id(20)}'),
      ('${id(13)}','Non assegnata','${id(3)}',null,null,'in_corso','${id(20)}');
    INSERT INTO team_members VALUES ('${id(21)}','${id(2)}');
    INSERT INTO task_assignments(task_id,user_id) VALUES ('${id(12)}','${id(2)}');
  `);
  const sync = await source('sync-task-components-impegni.sql');
  await db.exec(sync.slice(0, sync.indexOf('CREATE OR REPLACE FUNCTION completa_lavorazione_con_impegno()')));
  return db;
}

const login = (db, n, role = 'authenticated') =>
  db.exec(`RESET ROLE; SET ROLE ${role}; SELECT set_config('request.jwt.claim.sub', '${n ? id(n) : ''}', false)`);

test('effective RLS blocks escalation and preserves web, Android and Apple database operations', async t => {
  const db = await fixture(t);
  const triggerBefore = (await db.query("SELECT pg_get_triggerdef(oid) AS d FROM pg_trigger WHERE tgname='trigger_sync_task_component_impegno'")).rows;
  const rpcBefore = (await db.query("SELECT pg_get_functiondef('get_dashboard_disponibilita()'::regprocedure) AS d")).rows[0].d;
  const preflight = await db.exec(await source('migrations/task-authorization-preflight.sql'));
  const rollback = preflight.at(-1).rows[0].ripristino_sql;
  assert.ok(rollback.startsWith('BEGIN;'));
  await login(db, 103);
  await db.query('INSERT INTO task_assignments(task_id,user_id) VALUES ($1,$2)', [id(10),id(3)]);
  await db.exec('RESET ROLE');
  await db.query('DELETE FROM task_assignments WHERE task_id=$1 AND user_id=$2', [id(10),id(3)]);

  const authSql = await source('migrations/task-authorization.sql');
  const clockSql = await source('migrations/task-work-clock.sql');
  const rpcSql = await source('migrations/task-authorization-rpc.sql');
  await db.exec(await source('migrations/admin-task-create.sql'));
  await db.exec(await source('migrations/apple-task-create.sql'));
  for (let i=0; i<2; i++) {
    await db.exec(authSql);
    await db.exec(clockSql);
    await db.exec(rpcSql);
  }
  await db.exec(`
    CREATE POLICY legacy_sessions_read ON task_work_sessions FOR SELECT TO authenticated USING (true);
    CREATE POLICY legacy_pauses_read ON task_work_pauses FOR SELECT TO authenticated USING (true);
    GRANT UPDATE(ended_at) ON task_work_sessions TO authenticated;
    GRANT SELECT(result) ON task_work_requests TO PUBLIC;
  `);
  await db.exec(clockSql);
  await db.exec(await source('migrations/task-authorization-postcheck.sql'));
  const action = (req, task, op) => db.query('SELECT task_work_action($1,$2,$3) AS result', [id(req),id(task),op]);

  await login(db, 103);
  assert.deepEqual((await db.query('SELECT id FROM tasks ORDER BY id')).rows.map(r=>r.id), [id(13)]);
  for (const table of ['task_assignments','team_members']) {
    const column = table === 'task_assignments' ? 'task_id' : 'team_id';
    await assert.rejects(db.query(`INSERT INTO ${table}(${column},user_id) VALUES ($1,$2)`,
      [id(table === 'task_assignments' ? 10 : 21),id(3)]), {code:'42501'});
    assert.equal((await db.query(`UPDATE ${table} SET user_id=$1 RETURNING user_id`, [id(3)])).rows.length,0);
    assert.equal((await db.query(`DELETE FROM ${table} RETURNING user_id`)).rows.length,0);
  }
  assert.equal((await db.query('UPDATE tasks SET assigned_user_id=$1 WHERE id=$2 RETURNING id',[id(3),id(10)])).rows.length,0);
  await assert.rejects(db.query('UPDATE tasks SET assigned_team_id=$1,assigned_user_id=null WHERE id=$2',[id(21),id(13)]),{code:'42501'});
  await assert.rejects(action(200,10,'start'),{code:'42501'});
  await assert.rejects(action(200,11,'start'),{code:'42501'});
  for (const statement of [
    `UPDATE users SET ruolo='titolare'`, `UPDATE users SET first_login=false`,
    `UPDATE admin_app_access SET enabled=true`, `TRUNCATE tasks`, `TRUNCATE team_members`
  ]) await assert.rejects(db.exec(statement),{code:'42501'});
  await assert.rejects(db.query('UPDATE users SET auth_id=$1 WHERE id=$2',[id(103),id(1)]),{code:'42501'});

  await login(db,102);
  assert.deepEqual((await db.query('SELECT id FROM tasks ORDER BY id')).rows.map(r=>r.id),[id(10),id(11),id(12)]);
  for (const [field,value] of [['assigned_user_id',id(3)],['parent_task_id',id(13)],['client_id',null],['titolo','Altro']]) {
    await assert.rejects(db.query(`UPDATE tasks SET ${field}=$1 WHERE id=$2`,[value,id(10)]),{code:'42501'});
  }
  assert.equal((await db.query('UPDATE task_assignments SET task_id=$1 WHERE user_id=$2 RETURNING user_id',
    [id(13),id(2)])).rows.length,0);
  assert.equal((await db.query('UPDATE team_members SET team_id=$1 WHERE user_id=$2 RETURNING user_id',
    [id(22),id(2)])).rows.length,0);
  await db.query("UPDATE users SET foto_profilo='foto' WHERE id=$1",[id(2)]);
  assert.equal((await db.query("UPDATE users SET foto_profilo='altra' WHERE id=$1 RETURNING id",[id(3)])).rows.length,0);

  // These are the current web and native task update payloads, not an expanded API.
  await db.query(`UPDATE tasks SET note_progresso='Nota web',progresso=35,stato='in_corso',
    updated_at=now() WHERE id=$1`,[id(10)]);
  for (const platform of ['Android','iOS']) {
    await db.query('UPDATE tasks SET note_progresso=$1,ora_inizio=$2,ora_fine=$3 WHERE id=$4',
      [`Nota ${platform}`,'08:30','16:30',id(11)]);
    await db.query('UPDATE tasks SET firma_cliente=$1,firma_timestamp=now(),pdf_report_url=$2 WHERE id=$3',
      ['data:image/png;base64,fixture',`https://example.invalid/${platform}.pdf`,id(11)]);
  }
  const start = (await action(201,10,'start')).rows[0].result;
  assert.deepEqual((await action(201,10,'start')).rows[0].result,start);
  await action(202,10,'pause');
  await assert.rejects(db.query('INSERT INTO task_work_sessions VALUES ($1,$2,$3,now(),null)',[id(220),id(13),id(3)]),{code:'42501'});
  await assert.rejects(db.exec("UPDATE task_work_pauses SET ended_at=now()"),{code:'42501'});
  await assert.rejects(db.exec("UPDATE task_work_sessions SET ended_at=now()"),{code:'42501'});
  await assert.rejects(db.exec('DELETE FROM task_work_requests'),{code:'42501'});
  await action(203,10,'finish');
  for (const [req,task] of [[204,11],[206,12]]) {
    await action(req,task,'start'); await action(req+1,task,'finish');
  }
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_work_sessions')).rows[0].n,3);

  // Sharing the same task does not share session or pause ownership.
  await login(db,101);
  await db.query('INSERT INTO task_assignments(task_id,user_id) VALUES ($1,$2)',[id(10),id(3)]);
  await db.query('INSERT INTO team_members VALUES ($1,$2)',[id(22),id(3)]);
  await db.query('UPDATE team_members SET team_id=$1 WHERE team_id=$2',[id(21),id(22)]);
  await login(db,103);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_work_sessions')).rows[0].n,0);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_work_pauses')).rows[0].n,0);
  const state = (await db.query('SELECT task_work_my_state($1) AS s',[id(10)])).rows[0].s;
  assert.deepEqual(state.sessions,[]);
  await assert.rejects(action(201,10,'start'),{code:'22023'});
  await assert.rejects(db.query('SELECT task_work_admin_summary($1)',[id(10)]),{code:'42501'});
  await assert.rejects(db.query('SELECT get_dashboard_disponibilita()'),{code:'42501'});
  await assert.rejects(db.query('SELECT calcola_carico_lavoro($1)',[id(2)]),{code:'42501'});
  await assert.rejects(db.query('SELECT trova_n_dipendenti_disponibili(CURRENT_DATE,CURRENT_DATE)'),{code:'42501'});

  const appleValues = {
    titolo:'Intervento Apple',descrizione:'',indirizzo_lavoro:'',categoria:'',ore_stimate:2,costo_stimato:0,
    priorita:'media',stato:'da_fare',wizard_completed:true,progresso:0,note_progresso:'',
    data_inizio:'2026-12-20',scadenza:'2026-12-20',ora_inizio:'08:30',ora_fine:'10:30',
    client_id:id(20),assigned_user_id:id(2),assigned_team_id:null
  };
  const apple = n => db.query('SELECT apple_admin_create_task($1,$2::jsonb,$3::uuid[]) AS r',
    [id(n),JSON.stringify(appleValues),[id(2)]]);
  await assert.rejects(apple(30),{code:'42501'});
  await login(db,104); // Explicit admin-app grant, even with employee web role.
  const created = (await apple(30)).rows[0].r;
  assert.equal(created.id,id(30));
  assert.equal((await apple(30)).rows[0].r.id,id(30));
  await db.query("UPDATE tasks SET titolo='Modifica admin Apple' WHERE id=$1",[id(30)]);
  await db.query('SELECT get_dashboard_disponibilita()');
  const payload = {
    titolo:'Intervento Android',descrizione:'',categoria:'',cliente_id:id(20),priorita:'media',
    data_inizio:'2026-12-21',scadenza:'2026-12-21',
    giornate:[{data:'2026-12-21',ora_inizio:'09:00',ora_fine:'11:00',giornata_intera:false}],
    dipendenti:[id(2)],materiali:[],preventivi:[],parent_task_id:id(10)
  };
  await login(db,101);
  const android = () => db.query('SELECT admin_create_task($1,$2::jsonb) AS r',[id(31),JSON.stringify(payload)]);
  assert.equal((await android()).rows[0].r.parent_task_id,id(10));
  assert.equal((await android()).rows[0].r.id,id(31));
  await db.query('INSERT INTO task_components(task_id,component_id,quantita) VALUES ($1,$2,3)',[id(10),id(23)]);
  assert.equal((await db.query('SELECT task_work_admin_summary($1) AS s',[id(10)])).rows[0].s.sessions.length,2);
  for (const n of [107,108]) {
    await login(db,n); // Web technician and office roles do not require a native app grant.
    await db.query('INSERT INTO tasks(id,titolo,assigned_user_id) VALUES ($1,$2,$3)',[id(n),'Web',id(2)]);
    await db.query('DELETE FROM tasks WHERE id=$1',[id(n)]);
  }
  await login(db,101);
  await db.query(`INSERT INTO tasks(id,titolo,assigned_user_id,parent_task_id,stato,progresso) VALUES
    ($1,'Principale riservata',$2,null,'in_corso',0),
    ($3,'Rientro assegnato',$4,$1,'in_corso',40),
    ($5,'Altro intervento',$6,$1,'in_corso',80)`,
  [id(40),id(1),id(41),id(2),id(42),id(3)]);
  await login(db,102);
  const context = {
    window: { supabase: { rpc: async (name, args) => {
      try {
        assert.equal(name,'task_auth_sync_parent_progress');
        await db.query('SELECT task_auth_sync_parent_progress($1)',[args.p_parent_id]);
        return {error:null};
      } catch (error) { return {error}; }
    } } },
    console: {log() {}, error() {}}
  };
  runInNewContext(await source('data-migration.js'),context);
  await context.window.dataManager._syncParentProgress(id(40));
  assert.equal((await db.query('SELECT id FROM tasks WHERE id=$1',[id(40)])).rows.length,0);
  assert.equal((await db.query('UPDATE tasks SET progresso=99 WHERE id=$1 RETURNING id',[id(40)])).rows.length,0);
  await assert.rejects(context.window.dataManager._syncParentProgress(id(13)),{code:'42501'});
  await db.exec('RESET ROLE');
  assert.equal((await db.query('SELECT progresso FROM tasks WHERE id=$1',[id(40)])).rows[0].progresso,60);
  await login(db,105);
  {
    const n = 105;
    assert.equal((await db.query('SELECT count(*)::int AS n FROM tasks')).rows[0].n,0);
    await assert.rejects(action(210,10,'start'),{code:'42501'});
    await assert.rejects(apple(n),{code:'42501'});
  }
  await login(db,106);
  {
    const n = 106;
    assert.equal((await db.query('SELECT count(*)::int AS n FROM tasks')).rows[0].n,9);
    await assert.rejects(action(210,10,'start'),{code:'42501'});
    await db.query('SELECT apple_admin_create_task($1,$2::jsonb,$3::uuid[]) AS r',
      [id(n), JSON.stringify({
        titolo:'Tecnico delegato', descrizione:'', indirizzo_lavoro:'', categoria:'',
        ore_stimate:1,costo_stimato:0,priorita:'media',stato:'da_fare',wizard_completed:true,
        progresso:0,note_progresso:'',data_inizio:'2026-12-20',scadenza:'2026-12-20',
        ora_inizio:'08:00',ora_fine:'09:00',client_id:id(20),assigned_user_id:id(2),assigned_team_id:null
      }), [id(2)]]);
  }
  await login(db,null,'anon');
  for (const table of ['tasks','task_assignments','team_members']) {
    await assert.rejects(db.query(`SELECT * FROM ${table}`),{code:'42501'});
    await assert.rejects(db.query(`TRUNCATE ${table}`),{code:'42501'});
  }
  await assert.rejects(db.query('INSERT INTO team_members VALUES ($1,$2)',[id(21),id(3)]),{code:'42501'});
  await assert.rejects(db.query('SELECT get_dashboard_disponibilita()'),{code:'42501'});
  await assert.rejects(db.query('SELECT sync_lavorazione_impegno($1,$2)',[id(10),id(23)]),{code:'42501'});
  await assert.rejects(db.exec('SELECT result FROM task_work_requests'),{code:'42501'});
  await login(db,102);
  await assert.rejects(db.query('SELECT sync_lavorazione_impegno($1,$2)',[id(10),id(23)]),{code:'42501'});
  await db.exec('RESET ROLE');
  assert.equal(Number((await db.query('SELECT quantita_impegnata FROM impegni_magazzino')).rows[0].quantita_impegnata),3);
  assert.equal(Number((await db.query('SELECT giacenza FROM components')).rows[0].giacenza),10);
  assert.deepEqual((await db.query("SELECT pg_get_triggerdef(oid) AS d FROM pg_trigger WHERE tgname='trigger_sync_task_component_impegno'")).rows,triggerBefore);
  await login(db,null,'service_role');
  await db.query('SELECT get_dashboard_disponibilita()');
  await db.query('SELECT sync_lavorazione_impegno($1,$2)',[id(10),id(23)]);
  await db.exec('RESET ROLE');

  // Restoring metadata must not delete sessions or alter warehouse definitions.
  await db.exec(rollback);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_work_sessions')).rows[0].n,3);
  assert.equal((await db.query("SELECT pg_get_functiondef('get_dashboard_disponibilita()'::regprocedure) AS d")).rows[0].d,rpcBefore);
  await login(db,103);
  await db.query('INSERT INTO task_assignments(task_id,user_id) VALUES ($1,$2)',[id(11),id(3)]);
  await db.exec('RESET ROLE');
});

test('ambiguous auth identity cannot become an administrator or clock on an assigned task', async t => {
  const db = await fixture(t);
  await db.exec('ALTER TABLE users DROP CONSTRAINT users_auth_id_key');
  await db.query(`INSERT INTO users(id,auth_id,ruolo,stato,first_login)
    VALUES ($1,$2,'titolare','attivo',false)`,[id(9),id(102)]);
  await db.exec(await source('migrations/task-authorization.sql'));
  await db.exec(await source('migrations/task-work-clock.sql'));
  await login(db,102);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM tasks')).rows[0].n,0);
  await assert.rejects(db.query("SELECT task_work_action($1,$2,'start')",[id(250),id(10)]),{code:'42501'});
});

test('admin app roles and explicit grants preserve the existing delegation rules', async t => {
  const db = await fixture(t);
  await db.exec(`
    UPDATE users SET first_login=false;
    UPDATE users SET first_login=true WHERE id='${id(6)}';
    UPDATE users SET ruolo='amministratore' WHERE id='${id(7)}';
    UPDATE users SET first_login=true WHERE id='${id(4)}';
  `);
  await db.exec(await source('migrations/admin-app-access-by-grant.sql'));
  await db.exec(await source('migrations/task-authorization.sql'));
  await login(db,103);
  assert.equal((await db.query('SELECT task_auth_is_admin() AS admin')).rows[0].admin,false,
    'un ordinary employee cannot become an administrator');
  await login(db,107);
  assert.equal((await db.query('SELECT task_auth_is_admin() AS admin')).rows[0].admin,true,
    'admin role remains administrative regardless of first_login');

  await login(db,104);
  assert.equal((await db.query('SELECT task_auth_is_admin() AS admin')).rows[0].admin,false,
    'app-enabled employee with first_login=true is not a task administrator delegate');
  await db.exec('RESET ROLE');
  await db.exec(`UPDATE users SET first_login=false WHERE id='${id(4)}'`);
  await login(db,104);
  assert.equal((await db.query('SELECT task_auth_is_admin() AS admin')).rows[0].admin,true,
    'explicit app grant with first_login=false delegates administrative access');
  await login(db,103);
  await assert.rejects(db.query('SELECT set_admin_app_access($1,false)', [id(2)]),
    { code: '42501' });
  await login(db,101);
  await db.query('SELECT set_admin_app_access($1,false)', [id(4)]);
  await login(db,104);
  assert.equal((await db.query('SELECT task_auth_is_admin() AS admin')).rows[0].admin,false,
    'removing the app grant removes delegation');
  await db.exec('RESET ROLE');
});

test('inherited trust-anchor writes abort the migration instead of pretending to revoke them', async t => {
  const db = await fixture(t);
  await db.exec('CREATE ROLE legacy_writer; GRANT UPDATE(ruolo) ON users TO legacy_writer; GRANT legacy_writer TO authenticated');
  await assert.rejects(db.exec(await source('migrations/task-authorization.sql')), /ereditati inattesi/);
  await db.exec('ROLLBACK');
  assert.equal((await db.query("SELECT relrowsecurity FROM pg_class WHERE oid='team_members'::regclass")).rows[0].relrowsecurity,false);
});
