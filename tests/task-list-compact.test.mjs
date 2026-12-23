import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const appointments = require('../task-appointments.js');
const panelToday = require('../panel-today.js');
const html = await readFile(new URL('../gestione-lavorazioni.html', import.meta.url), 'utf8');

class Element {
  constructor(tag) { this.tag = tag; this.children = []; this.attributes = {}; this.hidden = false; this.textContent = ''; }
  append(...items) { this.children.push(...items); }
  appendChild(item) { this.children.push(item); return item; }
  replaceChildren(...items) { this.children = items; }
  setAttribute(name, value) { this.attributes[name] = value; }
  addEventListener(name, callback) { this[name] = callback; }
}

const nodes = Object.fromEntries(['tasksTableBody', 'searchTasks', 'statusFilter', 'priorityFilter', 'assigneeFilter', 'overdueFilter']
  .map(id => [id, new Element('div')]));
for (const node of Object.values(nodes)) node.value = '';
class TestDate extends Date {
  constructor(...args) { super(...(args.length ? args : ['2026-12-11T12:00:00'])); }
}
const context = vm.createContext({
  document: { createElement: tag => new Element(tag), getElementById: id => nodes[id] },
  window: { PanelToday: panelToday, matchMedia: () => ({ matches: true }), TaskAppointments: { next: (tasks, id) => appointments.next(tasks, id, new Date('2026-12-11T12:00:00')) } },
  Date: TestDate,
  getStatusText: status => status,
  viewTask: id => { context.opened = id; },
  console
});
const start = html.indexOf('        function taskListFamilies(');
const end = html.indexOf('        function createTaskCard(', start);
const matchStart = html.indexOf('        function taskListMatches(');
const matchEnd = html.indexOf('        async function getFilteredTasks(', matchStart);
assert.ok(start > 0 && end > start && matchEnd > matchStart);
vm.runInContext(html.slice(start, end) + html.slice(matchStart, matchEnd), context);

test('Elenco raggruppato: filtri, ricerca, rientri ordinati e dettaglio', async () => {
  const tasks = [
    { id: 'later', parent_task_id: 'root', titolo: 'Secondo rientro', stato: 'da_fare', scadenza: '2026-12-17', ora_inizio: '10:00', user_name: 'Anna' },
    { id: 'root', titolo: 'Impianto', stato: 'in_corso', client_name: 'Cliente', user_name: 'Anna' },
    { id: 'first', parent_task_id: 'root', titolo: 'Primo rientro', stato: 'da_fare', scadenza: '2026-12-15', ora_inizio: '08:00', user_name: 'Anna' },
    { id: 'empty', titolo: 'Senza data', stato: 'in_corso' },
    { id: 'closed', titolo: 'Finita', stato: 'completato' },
    { id: 'todo', titolo: 'Da iniziare', stato: 'da_fare' }
  ];
  context._tasksCache = tasks;
  context.getFilteredTasks = async () => tasks;
  const load = () => context.loadTasksList(false);
  const rows = () => nodes.tasksTableBody.children;
  await load();
  assert.equal(rows().length, 4);
  const root = rows()[0];
  assert.equal(root.children[0].children[3].children[1].textContent, '15/12/2026 · 08:00');
  assert.equal(rows()[1].children[0].children[3].children[1].textContent, 'Da programmare');
  const count = root.children[0].children[0].children[1];
  assert.equal(count.textContent, '3 interventi');
  assert.equal(root.children.length, 1);
  root.children[0].children[0].children[0].click();
  assert.equal(context.opened, 'root');
  context.opened = null;
  root.children[0].click({ target: { closest: () => null } });
  assert.equal(context.opened, 'root');
  nodes.statusFilter.value = 'da_fare';
  await load();
  assert.equal(rows().length, 1);
  assert.equal(rows()[0].children[0].children[0].children[0].textContent, 'Da iniziare');
  nodes.statusFilter.value = 'in_corso';
  await load();
  assert.equal(rows().length, 2);
  nodes.statusFilter.value = 'completato';
  await load();
  assert.equal(rows().length, 1);
  assert.equal(rows()[0].children[0].children[0].children[0].textContent, 'Finita');
  nodes.statusFilter.value = '';
  nodes.searchTasks.value = 'secondo rientro';
  await load();
  assert.equal(rows().length, 1);
  assert.equal(rows()[0].children[0].children[0].children[0].textContent, 'Impianto');
});

test('Da fare ordina scadenze e prossimi appuntamenti, mantenendo stabili le date uguali', async () => {
  const tasks = [
    { id: 'none', titolo: 'Senza appuntamenti', stato: 'da_fare' },
    { id: 'late', titolo: 'Appuntamento lontano', stato: 'da_fare', giornate_json: [{ data: '2026-12-20' }] },
    { id: 'overdue2', titolo: 'Scaduta recente', stato: 'da_fare', scadenza: '2026-12-10' },
    { id: 'early', titolo: 'Appuntamento vicino', stato: 'da_fare', giornate_json: [{ data: '2026-12-22' }, { data: '2026-12-15' }] },
    { id: 'overdue1', titolo: 'Scaduta vecchia', stato: 'da_fare', scadenza: '2026-12-01' },
    { id: 'overdue1b', titolo: 'Scaduta stesso giorno', stato: 'da_fare', scadenza: '2026-12-01' },
    { id: 'same', titolo: 'Stesso giorno', stato: 'da_fare', giornate_json: [{ data: '2026-12-15', ora_inizio: '08:00' }] },
    { id: 'family', titolo: 'Rientro prossimo', stato: 'da_fare' },
    { id: 'child', parent_task_id: 'family', stato: 'da_fare', giornate_json: [{ data: '2026-12-13' }] }
  ];
  context._tasksCache = tasks;
  context.getFilteredTasks = async () => tasks;
  nodes.searchTasks.value = '';
  nodes.statusFilter.value = 'da_fare';
  await context.loadTasksList(false);
  const titles = () => nodes.tasksTableBody.children.map(row => row.children[0].children[0].children[0].textContent);
  assert.deepEqual(titles(), ['Scaduta vecchia', 'Scaduta stesso giorno', 'Scaduta recente', 'Rientro prossimo', 'Appuntamento vicino', 'Stesso giorno', 'Appuntamento lontano', 'Senza appuntamenti']);
  nodes.statusFilter.value = '';
  await context.loadTasksList(false);
  assert.deepEqual(titles(), ['Senza appuntamenti', 'Appuntamento lontano', 'Scaduta recente', 'Appuntamento vicino', 'Scaduta vecchia', 'Scaduta stesso giorno', 'Stesso giorno', 'Rientro prossimo']);
});

test('Raggruppa discendenti e segnala collegamenti circolari e giornate errate', () => {
  const families = context.taskListFamilies([
    { id: 'c', parent_task_id: 'b' }, { id: 'a' }, { id: 'b', parent_task_id: 'a' }
  ]);
  assert.equal(families.length, 1);
  assert.equal(families[0].returns.length, 2);
  assert.throws(() => context.taskListFamilies([{ id: 'a', parent_task_id: 'b' }, { id: 'b', parent_task_id: 'a' }]), /circolare/);
  assert.throws(() => context.taskListSchedule({ giornate_json: '{' }), /non leggibili/);
});
