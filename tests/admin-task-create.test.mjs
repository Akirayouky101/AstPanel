import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
const sql = name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('Task creation is authorized, atomic, retry-safe and creates one warehouse commitment', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(`
    CREATE ROLE anon; CREATE ROLE authenticated;
    CREATE SCHEMA auth;
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
      SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    CREATE TABLE users(id uuid PRIMARY KEY, auth_id uuid, ruolo text, stato text, first_login boolean);
    CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY REFERENCES users, enabled boolean);
    CREATE FUNCTION task_auth_is_admin() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$
      SELECT bool_and(lower(u.stato)='attivo' AND
        (lower(u.ruolo) IN ('admin','amministratore','tecnico','titolare','segreteria')
         OR (NOT coalesce(u.first_login,false) AND EXISTS
            (SELECT 1 FROM admin_app_access a WHERE a.user_id=u.id AND a.enabled))))
      FROM users u WHERE u.auth_id=auth.uid() HAVING count(*)=1
    $$;
    CREATE TABLE clients(id uuid PRIMARY KEY);
    CREATE TABLE components(id uuid PRIMARY KEY, deleted_at timestamptz, giacenza numeric DEFAULT 10);
    CREATE TABLE tasks(id uuid PRIMARY KEY, titolo text, descrizione text, categoria text, client_id uuid REFERENCES clients,
      assigned_user_id uuid REFERENCES users, assigned_team_id uuid, priorita text, data_inizio date, scadenza date,
      ora_inizio time, ora_fine time, giornate_json text, ore_stimate numeric, costo_stimato numeric,
      stato text, wizard_completed boolean, progresso integer, created_by uuid REFERENCES users,
      parent_task_id uuid REFERENCES tasks, preventivo_id uuid, visit_kind text);
    CREATE TABLE preventivi(id uuid PRIMARY KEY, cliente_id uuid REFERENCES clients, stato text);
    CREATE TABLE task_preventivi(task_id uuid REFERENCES tasks, preventivo_id uuid REFERENCES preventivi);
    CREATE TABLE task_assignments(task_id uuid REFERENCES tasks, user_id uuid REFERENCES users,
      ruolo_assegnazione text, ore_assegnate numeric, CHECK (user_id <> '${id(9)}'));
    CREATE TABLE task_components(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), task_id uuid REFERENCES tasks,
      component_id uuid REFERENCES components, quantita numeric(12,2), CHECK (component_id <> '${id(8)}'));
    CREATE TABLE impegni_magazzino(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), prodotto_id uuid,
      quantita_impegnata numeric, tipo_impegno text, lavorazione_id uuid, stato text, created_by uuid,
      note text, created_at timestamptz DEFAULT now());
    CREATE TABLE push_outbox(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), event_key text, user_id uuid,
      kind text, entity_id uuid, status text DEFAULT 'pending', attempts integer DEFAULT 0, created_at timestamptz DEFAULT now());
    CREATE FUNCTION simulate_push() RETURNS trigger LANGUAGE plpgsql AS $$
    DECLARE task_id uuid;
    BEGIN
      task_id := CASE WHEN TG_TABLE_NAME='tasks' THEN (to_jsonb(NEW)->>'id')::uuid ELSE (to_jsonb(NEW)->>'task_id')::uuid END;
      INSERT INTO push_outbox(event_key, user_id, kind, entity_id)
      SELECT TG_TABLE_NAME || ':' || gen_random_uuid(), t.assigned_user_id, 'task', task_id FROM tasks t WHERE t.id=task_id;
      RETURN NEW;
    END $$;
    CREATE TRIGGER push_task AFTER INSERT OR UPDATE ON tasks FOR EACH ROW EXECUTE FUNCTION simulate_push();
    CREATE TRIGGER push_assignment AFTER INSERT ON task_assignments FOR EACH ROW EXECUTE FUNCTION simulate_push();
    INSERT INTO users VALUES ('${id(1)}','${id(101)}','tecnico','attivo',false),
      ('${id(2)}','${id(102)}','dipendente','attivo',false),
      ('${id(9)}','${id(109)}','dipendente','attivo',false),
      ('${id(10)}','${id(110)}','tecnico','attivo',false);
    INSERT INTO admin_app_access VALUES ('${id(1)}',true), ('${id(10)}',true);
    INSERT INTO clients VALUES ('${id(3)}');
    INSERT INTO components(id,deleted_at) VALUES ('${id(4)}',null), ('${id(8)}',null);
    INSERT INTO preventivi VALUES ('${id(11)}','${id(3)}','accettato');
    INSERT INTO tasks(id,titolo,client_id,assigned_user_id,stato)
      VALUES ('${id(12)}','Lavorazione madre','${id(3)}','${id(2)}','da_fare');
    DELETE FROM push_outbox;
  `);
  const warehouse = await sql('sync-task-components-impegni.sql');
  const end = warehouse.indexOf('EXECUTE FUNCTION sync_task_component_impegno();') +
    'EXECUTE FUNCTION sync_task_component_impegno();'.length;
  await db.exec(warehouse.slice(0, end));
  const migration = await sql('migrations/admin-task-create.sql');
  await db.exec(migration);
  await db.exec(migration);
  const privileges = (await db.query(`SELECT
    has_function_privilege('anon','public.admin_create_task(uuid,jsonb)','EXECUTE') AS anon,
    has_function_privilege('authenticated','public.admin_create_task(uuid,jsonb)','EXECUTE') AS authenticated`)).rows[0];
  assert.deepEqual(privileges, { anon: false, authenticated: true });
  const payload = {
    titolo: 'Intervento', descrizione: '', categoria: '', cliente_id: id(3), priorita: 'media',
    data_inizio: '2026-11-25', scadenza: '2026-11-25',
    giornate: [{ data: '2026-11-25', ora_inizio: '08:00', ora_fine: '17:00', giornata_intera: true }],
    dipendenti: [id(2)], materiali: [{ component_id: id(4), quantita: 3 }],
    preventivi: [id(11)], parent_task_id: id(12)
  };
  const create = (taskId, data) => db.query('SELECT public.admin_create_task($1,$2::jsonb) AS result', [taskId, JSON.stringify(data)]);
  await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '${id(101)}', false)`);
  const result = (await create(id(5), payload)).rows[0].result;
  assert.equal(result.created_by, id(1));
  assert.equal(result.parent_task_id, id(12));
  assert.equal(result.preventivo_id, id(11));
  assert.equal(Number(result.ore_stimate), 8);
  assert.equal((await create(id(5), payload)).rows[0].result.id, id(5));
  await assert.rejects(create(id(5), { ...payload, titolo: 'Altro' }), { code: '22023' });
  await assert.rejects(create(id(6), { ...payload, dipendenti: [id(2), id(9)] }), { code: '23514' });
  await assert.rejects(create(id(7), { ...payload, materiali: [{ component_id: id(4), quantita: 0 }] }), { code: '22023' });
  await assert.rejects(create(id(6), { ...payload, materiali: [...payload.materiali, { component_id: id(8), quantita: 1 }] }), { code: '23514' });
  await assert.rejects(create(id(6), { ...payload, preventivi: [id(3)] }), { code: '22023' });
  await assert.rejects(create(id(6), { ...payload, preventivi: [id(11), id(11)] }), { code: '22023' });
  await assert.rejects(create(id(6), { ...payload, parent_task_id: id(4) }), { code: '22023' });
  await assert.rejects(create(id(6), { ...payload, giornate: [payload.giornate[0], payload.giornate[0]] }), { code: '22023' });
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(110)}', false)`);
  await assert.rejects(create(id(5), payload), { code: '22023' });
  await db.exec(`SELECT set_config('request.jwt.claim.sub', '${id(101)}', false)`);
  await assert.rejects(db.query('SELECT * FROM admin_task_create_receipts'), { code: '42501' });
  await db.exec('RESET ROLE');
  assert.equal((await db.query('SELECT count(*)::int AS n FROM tasks')).rows[0].n, 2);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_assignments')).rows[0].n, 1);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_preventivi')).rows[0].n, 1);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM admin_task_create_receipts')).rows[0].n, 1);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM push_outbox')).rows[0].n, 1);
  const commitments = await db.query('SELECT quantita_impegnata, created_by FROM impegni_magazzino');
  assert.equal(commitments.rows.length, 1);
  assert.equal(Number(commitments.rows[0].quantita_impegnata), 3);
  assert.equal(commitments.rows[0].created_by, id(1));
  await db.query('INSERT INTO task_components(task_id,component_id,quantita) VALUES ($1,$2,2)', [id(12), id(4)]);
  const before = (await db.query('SELECT count(*)::int AS n, sum(quantita_impegnata) AS quantity FROM impegni_magazzino')).rows[0];
  const stockBefore = (await db.query('SELECT giacenza FROM components WHERE id=$1', [id(4)])).rows[0].giacenza;
  await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '${id(101)}', false)`);
  const returnPayload = {
    ...payload, titolo: 'Rientro - Lavorazione madre', descrizione: 'Nota',
    data_inizio: '2026-11-25', scadenza: '2026-12-03',
    giornate: [
      { data: '2026-11-25', ora_inizio: '08:00', ora_fine: '17:00', giornata_intera: false },
      { data: '2026-11-26', ora_inizio: '08:00', ora_fine: '17:00', giornata_intera: false },
      { data: '2026-12-03', ora_inizio: '10:00', ora_fine: '15:00', giornata_intera: false }
    ],
    dipendenti: [id(2), id(10)], materiali: [], preventivi: []
  };
  const scheduled = (await create(id(13), returnPayload)).rows[0].result;
  assert.equal(scheduled.parent_task_id, id(12));
  assert.equal(scheduled.data_inizio.slice(0, 10), '2026-11-25');
  assert.deepEqual(JSON.parse(scheduled.giornate_json).map(d => [d.data, d.ora_inizio, d.ora_fine]),
    [['2026-11-25', '08:00', '17:00'], ['2026-11-26', '08:00', '17:00'], ['2026-12-03', '10:00', '15:00']]);
  assert.equal((await create(id(13), returnPayload)).rows[0].result.id, id(13));
  await db.exec('RESET ROLE');
  assert.equal((await db.query('SELECT stato FROM tasks WHERE id=$1', [id(12)])).rows[0].stato, 'da_fare');
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_components WHERE task_id=$1', [id(13)])).rows[0].n, 0);
  assert.deepEqual((await db.query('SELECT count(*)::int AS n, sum(quantita_impegnata) AS quantity FROM impegni_magazzino')).rows[0], before);
  assert.equal((await db.query('SELECT giacenza FROM components WHERE id=$1', [id(4)])).rows[0].giacenza, stockBefore);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_assignments WHERE task_id=$1', [id(13)])).rows[0].n, 2);
  await db.exec(`UPDATE tasks SET stato='completato' WHERE id='${id(12)}'; SET ROLE authenticated`);
  await assert.rejects(create(id(14), returnPayload), { code: '22023' });
  const maintenance = { ...returnPayload, titolo: 'Manutenzione', visit_kind: 'maintenance' };
  assert.equal((await create(id(14), maintenance)).rows[0].result.visit_kind, 'maintenance');
  assert.equal((await create(id(14), maintenance)).rows[0].result.id, id(14));
  await db.exec('RESET ROLE');
  assert.equal((await db.query('SELECT count(*)::int AS n FROM tasks WHERE parent_task_id=$1', [id(12)])).rows[0].n, 3);
  assert.equal((await db.query('SELECT stato FROM tasks WHERE id=$1', [id(12)])).rows[0].stato, 'completato');
  assert.deepEqual(JSON.parse((await db.query('SELECT giornate_json FROM tasks WHERE id=$1', [id(14)])).rows[0].giornate_json).map(d => d.data),
    ['2026-11-25', '2026-11-26', '2026-12-03']);
  assert.equal((await db.query('SELECT count(*)::int AS n FROM task_components WHERE task_id=$1', [id(14)])).rows[0].n, 0);
  assert.deepEqual((await db.query('SELECT count(*)::int AS n, sum(quantita_impegnata) AS quantity FROM impegni_magazzino')).rows[0], before);
  assert.equal((await db.query('SELECT giacenza FROM components WHERE id=$1', [id(4)])).rows[0].giacenza, stockBefore);
  const rows = await db.query(`SELECT row_to_json(t) AS task,
    (SELECT json_agg(json_build_object('user_id', a.user_id)) FROM task_assignments a WHERE a.task_id=t.id) AS assignments
    FROM tasks t WHERE t.id IN ($1,$2)`, [id(13), id(14)]);
  assert.equal(rows.rows.length, 2);
  const tasks = rows.rows.map(row => ({ ...row.task, task_assignments: row.assignments }));
  const source = await sql('data-migration.js');
  const start = source.indexOf('    async syncCalendarFromTasks() {');
  const calendarEnd = source.indexOf('\n};\n\nconsole.log', start);
  const manager = vm.runInNewContext(`({ ${source.slice(start, calendarEnd)} })`, { window: {}, console, Date });
  manager.getLavorazioni = async () => tasks;
  const allEvents = await manager.syncCalendarFromTasks();
  const page = await sql('calendario-dipendente.html');
  const initStart = page.indexOf('        async function initCalendar() {');
  const initEnd = page.indexOf('\n        async function renderSimpleList', initStart);
  const refreshStart = page.indexOf('        async function refreshCalendar() {', initEnd);
  const refreshEnd = page.indexOf("\n        window.addEventListener('calendarSynced'", refreshStart);
  assert.ok(initStart > 0 && initEnd > initStart && refreshStart > initEnd && refreshEnd > refreshStart);
  for (const userId of [id(2), id(10), id(9)]) {
    let options, refreshed, opened;
    const context = {
      window: { AuthHelper: { getCurrentUser: () => ({ id: userId }) }, dataManager: manager },
      document: { getElementById: () => ({}) }, console,
      FullCalendar: { Calendar: class {
        constructor(_element, config) { options = config; }
        render() {} removeAllEvents() {} addEventSource(events) { refreshed = events; }
      } },
      updateCalTopTitle() {}, updateStats: async () => {}, showEventDetails(event) { opened = event.extendedProps.taskId; }
    };
    await vm.runInNewContext(`let calendar; ${page.slice(initStart, initEnd)}\n${page.slice(refreshStart, refreshEnd)}\ninitCalendar()`, context);
    assert.equal(options.events.length, userId === id(9) ? 0 : 6);
    assert.equal(options.displayEventEnd, true);
    await vm.runInNewContext('refreshCalendar()', context);
    assert.equal(refreshed.length, options.events.length);
    if (options.events.length) {
      options.eventClick({ jsEvent: { preventDefault() {} }, event: options.events[0] });
      assert.equal(opened, options.events[0].extendedProps.taskId);
    }
    for (const taskId of [id(13), id(14)]) {
      const mine = options.events.filter(event => event.extendedProps.taskId === taskId);
      if (userId === id(9)) { assert.equal(mine.length, 0); continue; }
      assert.deepEqual(Array.from(mine, event => [event.start, event.end, event.extendedProps.parentTaskId]), [
        ['2026-11-25T08:00', '2026-11-25T17:00', id(12)],
        ['2026-11-26T08:00', '2026-11-26T17:00', id(12)],
        ['2026-12-03T10:00', '2026-12-03T15:00', id(12)]
      ]);
    }
  }
  for (const state of ['completata', 'annullato', 'annullata']) {
    await db.query('UPDATE tasks SET stato=$1 WHERE id=$2', [state, id(12)]);
    await db.exec('SET ROLE authenticated');
    await assert.rejects(create(id(15), returnPayload), { code: '22023' });
    await db.exec('RESET ROLE');
  }
  await db.exec(`UPDATE admin_app_access SET enabled=false WHERE user_id='${id(1)}'; SET ROLE authenticated`);
  assert.equal((await create(id(5), payload)).rows[0].result.id, id(5));
  await db.exec(`RESET ROLE; UPDATE admin_app_access SET enabled=true WHERE user_id='${id(1)}';
    UPDATE users SET first_login=true WHERE id='${id(1)}'; SET ROLE authenticated`);
  assert.equal((await create(id(5), payload)).rows[0].result.id, id(5));
  await db.exec(`RESET ROLE; UPDATE users SET first_login=false, stato='sospeso' WHERE id='${id(1)}'; SET ROLE authenticated`);
  await assert.rejects(create(id(5), payload), { code: '42501' });
  await db.exec(`RESET ROLE; UPDATE users SET stato='attivo', ruolo='dipendente', first_login=true WHERE id='${id(1)}'; SET ROLE authenticated`);
  await assert.rejects(create(id(5), payload), { code: '42501' });
  await db.exec(`RESET ROLE; UPDATE users SET first_login=false WHERE id='${id(1)}'; SET ROLE authenticated`);
  assert.equal((await create(id(5), payload)).rows[0].result.id, id(5));
  await db.exec(`RESET ROLE; UPDATE admin_app_access SET enabled=false WHERE user_id='${id(1)}'; SET ROLE authenticated`);
  await assert.rejects(create(id(5), payload), { code: '42501' });
});
