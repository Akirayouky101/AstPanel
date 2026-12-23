import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const script = await readFile(new URL('../task-return.js', import.meta.url), 'utf8');
const calendarScript = await readFile(new URL('../data-migration.js', import.meta.url), 'utf8');
const calendarStart = calendarScript.indexOf('    async syncCalendarFromTasks() {');
const calendarEnd = calendarScript.indexOf('\n};\n\nconsole.log', calendarStart);
assert.ok(calendarStart > 0 && calendarEnd > calendarStart);
const calendar = vm.runInNewContext(`({ ${calendarScript.slice(calendarStart, calendarEnd)} })`, { window: {}, console, Date });

function fixture() {
  const ids = 'return-action return-root-summary return-client return-root-label return-root return-title return-prev return-next return-month return-calendar return-common-time return-apply-time return-days return-users return-note return-error return-close return-save'.split(' ');
  let modal;
  class Element {
    constructor(tag) { this.tag = tag; this.children = []; this.events = {}; this.attributes = {}; this.value = ''; this.style = {}; this.dataset = {}; this.isConnected = true; }
    set innerHTML(value) {
      this.markup = value;
      if (this.tag !== 'dialog') return;
      this.nodes = Object.fromEntries(ids.map(id => [id, new Element('div')]));
      this.nodes['return-root'].tag = 'select';
      this.form = new Element('form');
      this.form.querySelectorAll = () => [];
    }
    append(...children) { this.children.push(...children); if (this.tag === 'select' && !this.value && children[0]?.value) this.value = children[0].value; }
    appendChild(child) { this.append(child); return child; }
    replaceChildren(...children) { this.children = children; }
    setAttribute(key, value) { this.attributes[key] = value; }
    removeAttribute(key) { delete this.attributes[key]; }
    addEventListener(name, callback) { this.events[name] = callback; }
    querySelector(selector) { return selector === 'form' ? this.form : this.nodes[selector.slice(1)]; }
    querySelectorAll(selector) {
      if (selector === 'input:checked') return this.children.flatMap(label => label.children.filter(child => child.checked));
      return [];
    }
    showModal() { this.open = true; }
    close() { this.open = false; this.events.close?.(); }
    remove() { this.isConnected = false; }
    focus() { this.focused = true; }
    getBoundingClientRect() { return { left: 20, right: 700, top: 20, bottom: 700, width: 252, height: 190 }; }
    async fire(name, event = {}) { return this.events[name]?.({ preventDefault() {}, stopPropagation() {}, ...event }); }
  }
  const roots = [
    { id: 'open', titolo: 'Lavorazione', codice_lavorazione: 'L01', stato: 'in_corso', client_id: 'client', assigned_user_id: 'u' },
    { id: 'closed', titolo: 'Completata', codice_lavorazione: 'L02', stato: 'completato', progresso: 100, client_id: 'client', assigned_user_id: 'u' }
  ];
  const writes = [];
  class Query {
    constructor(table) { this.table = table; this.filters = []; this.isSingle = false; }
    select() { return this; } order() { return this; } range() { return this; } limit() { return this; }
    eq(key, value) { this.filters.push(row => row[key] === value); return this; }
    is(key, value) { this.filters.push(row => (row[key] ?? null) === value); return this; }
    lte(key, value) { this.filters.push(row => row[key] <= value); return this; }
    single() { this.isSingle = true; return this; } maybeSingle() { this.isSingle = true; return this; }
    then(resolve) {
      let data = this.table === 'tasks' ? roots : this.table === 'clients' ? [{ id: 'client', ragione_sociale: 'Cliente test' }] :
        this.table === 'users' ? [{ id: 'u', nome: 'Anna', cognome: 'Rossi', ruolo: 'tecnico' }] :
        this.table === 'task_assignments' ? [{ task_id: 'open', user_id: 'u' }, { task_id: 'closed', user_id: 'u' }] : [];
      for (const filter of this.filters) data = data.filter(filter);
      resolve({ data: this.isSingle ? data[0] || null : data, error: null });
    }
  }
  const document = { createElement(tag) { const result = new Element(tag); if (tag === 'dialog') modal = result; return result; },
    createTextNode(value) { return { textContent: value }; }, body: { appendChild() {} } };
  const window = { document, crypto: { randomUUID: () => 'fixed-id' }, confirm: () => true,
    supabaseClient: { from: table => new Query(table), rpc: async (name, data) => { writes.push({ name, data }); return { data: {}, error: null }; } } };
  const context = vm.createContext({ window, document, crypto: window.crypto, Date, console });
  vm.runInContext(script, context);
  return { window, roots, writes, get modal() { return modal; } };
}

function findLabel(node, value) {
  if (node.attributes['aria-label'] === value) return node;
  for (const child of node.children) {
    if (!child.children) continue;
    const result = findLabel(child, value);
    if (result) return result;
  }
}

async function setTime(node, label, value) {
  const input = findLabel(node, label);
  assert.ok(input, label);
  input.value = value;
  await input.fire('input');
}

for (const kind of ['return', 'maintenance']) test(`${kind}: tre date, orario comune, variazione e calendario`, async () => {
  const f = fixture();
  const parent = { isConnected: true, style: { display: 'flex' }, setAttribute() {}, removeAttribute() {} };
  if (kind === 'return') await f.window.TaskReturn.open({ taskId: 'open', date: '2026-12-20', returnTo: parent });
  else await f.window.TaskReturn.open({ date: '2026-12-20' });
  const modal = f.modal, nodes = modal.nodes;
  if (kind === 'return') assert.equal(parent.style.display, 'none');
  else {
    nodes['return-root'].value = 'closed';
    await nodes['return-root'].fire('change');
  }
  assert.equal(nodes['return-action'].textContent, kind === 'return' ? 'Programma rientro' : 'Programma manutenzione');
  assert.match(nodes['return-client'].textContent, /Cliente test/);
  await nodes['return-calendar'].children.find(item => item.attributes['aria-label'] === '21 dicembre 2026').fire('click');
  await nodes['return-next'].fire('click');
  await nodes['return-calendar'].children.find(item => item.attributes['aria-label'] === '3 gennaio 2027').fire('click');
  await setTime(nodes['return-common-time'], 'Inizio orario comune', '0830');
  assert.equal(findLabel(nodes['return-common-time'], 'Inizio orario comune').value, '08:30');
  await setTime(nodes['return-common-time'], 'Fine orario comune', '12:15');
  assert.equal(nodes['return-common-time'].children[0].children[1].textContent, 'Durata: 3 h 45 min');
  await nodes['return-apply-time'].fire('click');
  await findLabel(nodes['return-days'], 'Apri selettore inizio 2027-01-03').fire('click');
  await findLabel(nodes['return-days'], '10 ore inizio 2027-01-03').fire('click');
  await findLabel(nodes['return-days'], '07 minuti inizio 2027-01-03').fire('click');
  await setTime(nodes['return-days'], 'Fine 2027-01-03', '15:22');
  await modal.form.fire('submit');
  assert.equal(f.writes.length, 1);
  const saved = f.writes[0].data.p_data;
  assert.equal(saved.visit_kind, kind);
  assert.equal(saved.parent_task_id, kind === 'return' ? 'open' : 'closed');
  assert.deepEqual(JSON.parse(JSON.stringify(saved.giornate)).map(day => [day.data, day.ora_inizio, day.ora_fine]),
    [['2026-12-20', '08:30', '12:15'], ['2026-12-21', '08:30', '12:15'], ['2027-01-03', '10:07', '15:22']]);
  if (kind === 'return') assert.equal(parent.style.display, 'flex');
  assert.equal(f.roots[1].stato, 'completato');
  calendar.getLavorazioni = async () => [{ id: kind, parent_task_id: saved.parent_task_id, titolo: 'Intervento', stato: 'da_fare',
    assigned_user_id: 'u', data_inizio: saved.data_inizio, scadenza: saved.scadenza, giornate_json: JSON.stringify(saved.giornate) }];
  const events = await calendar.syncCalendarFromTasks();
  assert.deepEqual(Array.from(events, event => [event.start, event.end]), [
    ['2026-12-20T08:30', '2026-12-20T12:15'],
    ['2026-12-21T08:30', '2026-12-21T12:15'],
    ['2027-01-03T10:07', '2027-01-03T15:22']
  ]);
  assert.ok(events.every(event => event.extendedProps.taskId === kind));
});

test('Validazione e selettore ancorato con tutte le ore e i minuti', async () => {
  const f = fixture();
  await f.window.TaskReturn.open({ taskId: 'open', date: '2026-12-20' });
  const modal = f.modal, nodes = modal.nodes;
  const common = nodes['return-common-time'];
  await setTime(common, 'Inizio orario comune', '12:00');
  await setTime(common, 'Fine orario comune', '12:00');
  assert.match(common.children[0].children[1].textContent, /successiva/);
  await nodes['return-apply-time'].fire('click');
  assert.equal(findLabel(nodes['return-days'], 'Inizio 2026-12-20').value, '');
  const field = common.children[0].children[0].children[1];
  const toggle = findLabel(field, 'Apri selettore fine orario comune');
  const panel = field.children[2];
  assert.equal(panel.hidden, true);
  await toggle.fire('click');
  assert.equal(panel.hidden, false);
  assert.equal(toggle.attributes['aria-expanded'], 'true');
  const hours = panel.children[0].children[0].children[1].children;
  const minutes = panel.children[0].children[1].children[1].children;
  assert.equal(hours.length, 24);
  assert.equal(minutes.length, 60);
  assert.equal(hours[12].attributes['aria-pressed'], 'true');
  assert.equal(minutes[0].attributes['aria-pressed'], 'true');
  await hours[13].fire('click');
  assert.equal(hours[13].attributes['aria-pressed'], 'true');
  await minutes[17].fire('click');
  assert.equal(panel.hidden, true);
  assert.equal(findLabel(common, 'Fine orario comune').value, '13:17');
  assert.equal(common.children[0].children[1].textContent, 'Durata: 1 h 17 min');
  await toggle.fire('click');
  assert.equal(hours[13].attributes['aria-pressed'], 'true');
  assert.equal(minutes[17].attributes['aria-pressed'], 'true');
  await minutes[17].fire('keydown', { key: 'ArrowDown' });
  assert.equal(minutes[20].focused, true);
  await panel.fire('keydown', { key: 'Escape' });
  assert.equal(panel.hidden, true);
  assert.equal(toggle.focused, true);
  await toggle.fire('click');
  const shortcuts = panel.children[1].children;
  assert.deepEqual(shortcuts.map(button => button.textContent), ['00', '15', '30', '45']);
  await shortcuts[2].fire('click');
  assert.equal(findLabel(common, 'Fine orario comune').value, '13:30');
  assert.equal(panel.hidden, true);
  assert.doesNotMatch(modal.markup, /<header\b|Scegli orario|Usa orario/);
  await nodes['return-apply-time'].fire('click');
  await setTime(nodes['return-days'], 'Fine 2026-12-20', '11:59');
  assert.match(nodes['return-days'].children[0].children[1].children[1].textContent, /successiva/);
  await modal.form.fire('submit');
  assert.equal(f.writes.length, 0);
  await setTime(nodes['return-days'], 'Fine 2026-12-20', '2501');
  assert.equal(findLabel(nodes['return-days'], 'Fine 2026-12-20').value, '25:01');
  assert.match(nodes['return-days'].children[0].children[1].children[1].textContent, /formato 24 ore/);
});

test('Applica solo alle date selezionate e lascia modificabili i singoli orari', async () => {
  const f = fixture();
  await f.window.TaskReturn.open({ taskId: 'open', date: '2026-12-20' });
  const nodes = f.modal.nodes;
  await nodes['return-calendar'].children.find(item => item.attributes['aria-label'] === '21 dicembre 2026').fire('click');
  await nodes['return-calendar'].children.find(item => item.attributes['aria-label'] === '21 dicembre 2026').fire('click');
  await setTime(nodes['return-common-time'], 'Inizio orario comune', '07:15');
  await setTime(nodes['return-common-time'], 'Fine orario comune', '09:45');
  await nodes['return-apply-time'].fire('click');
  assert.equal(nodes['return-days'].children.length, 1);
  await setTime(nodes['return-days'], 'Fine 2026-12-20', '10:10');
  await f.modal.form.fire('submit');
  assert.deepEqual(JSON.parse(JSON.stringify(f.writes[0].data.p_data.giornate)).map(day => [day.data, day.ora_inizio, day.ora_fine]),
    [['2026-12-20', '07:15', '10:10']]);
});
