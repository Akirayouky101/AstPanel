import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const html = await readFile(new URL('../gestione-lavorazioni.html', import.meta.url), 'utf8');

function navigationContext() {
  const nodes = Object.fromEntries([
    'searchTasks', 'statusFilter', 'priorityFilter', 'assigneeFilter', 'overdueFilter',
    'task-detail-page', 'task-list-page'
  ].map(id => [id, { value: '', scrollTop: 0, hidden: false }]));
  const filterToggle = {
    expanded: 'true',
    getAttribute() { return this.expanded; },
    setAttribute(_name, value) { this.expanded = value; }
  };
  nodes['task-filter-controls'] = { classList: { toggle(_name, open) { this.open = open; } } };
  const location = { href: 'https://test.invalid/gestione-lavorazioni.html' };
  const history = {
    state: null,
    replaceState(state, _title, url) { this.state = state; if (url) location.href = new URL(url, location.href).href; },
    pushState(state, _title, url) { this.state = state; location.href = String(url); },
    back() { this.wentBack = true; },
    go(delta) { this.delta = delta; }
  };
  const window = {
    scrollX: 0, scrollY: 620,
    scrollTo(x, y) { this.scrollX = x; this.scrollY = y; }
  };
  const context = vm.createContext({
    document: {
      getElementById: id => nodes[id],
      querySelector: () => filterToggle,
      documentElement: { classList: { remove() {} } }
    },
    window, history, location, URL,
    requestAnimationFrame: callback => callback(),
    applyFilterStyles: () => {},
    loadTasks: async refresh => { context.loaded = refresh; },
    renderTaskDetail: id => { context.rendered = id; }
  });
  const start = html.indexOf('        function captureTaskListState()');
  const end = html.indexOf("        window.addEventListener('popstate'", start);
  assert.ok(start > 0 && end > start);
  vm.runInContext(`let detailRequest = 0; let taskEditSession = null; const detailParam = 'lavorazione';\n${html.slice(start, end)}`, context);
  return { context, nodes, window, history, location, filterToggle };
}

test('Apertura e ritorno conservano ricerca, filtri e scorrimento', async () => {
  const { context, nodes, window, history, location, filterToggle } = navigationContext();
  nodes.searchTasks.value = 'impianto';
  nodes.statusFilter.value = 'in_corso';
  nodes.priorityFilter.value = 'alta';
  nodes.assigneeFilter.value = 'anna';
  nodes.overdueFilter.checked = true;
  context.viewTask('task-1');
  assert.equal(new URL(location.href).searchParams.get('lavorazione'), 'task-1');
  assert.equal(context.rendered, 'task-1');
  const state = history.state.taskListState;
  context.returnToTaskList();
  assert.equal(history.wentBack, true);

  nodes.searchTasks.value = '';
  nodes.statusFilter.value = '';
  nodes.priorityFilter.value = '';
  nodes.assigneeFilter.value = '';
  nodes.overdueFilter.checked = false;
  window.scrollY = 0;
  filterToggle.expanded = 'false';
  await context.restoreTaskList(state);
  assert.equal(context.loaded, false);
  assert.equal(nodes.searchTasks.value, 'impianto');
  assert.equal(nodes.statusFilter.value, 'in_corso');
  assert.equal(nodes.priorityFilter.value, 'alta');
  assert.equal(nodes.assigneeFilter.value, 'anna');
  assert.equal(nodes.overdueFilter.checked, true);
  assert.equal(filterToggle.expanded, 'true');
  assert.equal(window.scrollY, 620);
  assert.equal(nodes['task-detail-page'].hidden, true);
  assert.equal(nodes['task-list-page'].hidden, false);
});

test('lo scorrimento viene ripristinato dopo il rendering e il primo paint della lista', async () => {
  const { context, nodes, window } = navigationContext();
  window.scrollY = 0;
  const frames = [];
  context.requestAnimationFrame = callback => frames.push(callback);
  context.loadTasks = async refresh => {
    context.loaded = refresh;
    nodes['task-list-page'].rendered = true;
  };
  const restoring = context.restoreTaskList({
    search: 'impianto', status: 'in_corso', scrollX: 0, scrollY: 620
  });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(nodes['task-list-page'].rendered, true);
  assert.equal(window.scrollY, 0);
  assert.equal(frames.length, 1);
  frames.shift()();
  assert.equal(window.scrollY, 0);
  assert.equal(frames.length, 1);
  frames.shift()();
  await restoring;
  assert.equal(window.scrollY, 620);
});

test('uno stato salvato della vecchia Kanban ripristina filtri e ricerca nella Lista', async () => {
  const { context, nodes, window } = navigationContext();
  await context.restoreTaskList({
    view: 'kanban', status: 'completato', search: 'cliente', priority: 'alta',
    assignee: 'anna', scrollY: 620, columns: { completedColumn: 250 }
  });
  assert.equal(nodes.statusFilter.value, 'completato');
  assert.equal(nodes.searchTasks.value, 'cliente');
  assert.equal(nodes.priorityFilter.value, 'alta');
  assert.equal(nodes.assigneeFilter.value, 'anna');
  assert.equal(nodes['task-list-page'].hidden, false);
  assert.equal(window.scrollY, 620);
});

test('Un dettaglio aperto direttamente torna alla lista senza uscire dal pannello', async () => {
  const { context, history, location } = navigationContext();
  location.href += '?lavorazione=task-1';
  context.returnToTaskList();
  assert.equal(new URL(location.href).searchParams.has('lavorazione'), false);
  assert.equal(history.wentBack, undefined);
});

test('dalla modifica il ritorno alla lista conferma e salta il dettaglio intermedio', () => {
  const { context, history } = navigationContext();
  history.state = { fromTaskList: true, fromTaskDetail: true };
  vm.runInContext('taskEditSession = { saved: false };', context);
  let discard;
  context.confirmTaskEditExit = callback => { discard = callback; };
  context.closeTaskEditPage = () => { context.closed = true; };
  context.returnToTaskList();
  assert.equal(history.delta, undefined);
  assert.equal(context.closed, undefined);
  discard();
  assert.equal(context.closed, true);
  assert.equal(vm.runInContext('taskEditSession.saved', context), true);
  assert.equal(history.delta, -2);
});

test('una modifica aperta direttamente ritorna alla lista senza parametri di dettaglio', () => {
  const { context, history, location } = navigationContext();
  location.href += '?lavorazione=task-1&modifica=1';
  vm.runInContext('taskEditSession = { saved: false };', context);
  context.confirmTaskEditExit = callback => callback();
  context.closeTaskEditPage = () => {};
  context.returnToTaskList();
  const url = new URL(location.href);
  assert.equal(url.searchParams.has('lavorazione'), false);
  assert.equal(url.searchParams.has('modifica'), false);
  assert.equal(history.wentBack, undefined);
});

test('il controllo del rimbalzo è limitato al documento nelle viste dettaglio e modifica', () => {
  assert.match(html, /html\.task-detail-active,\s*html\.task-edit-active\s*\{\s*overscroll-behavior-y:\s*none/);
  assert.match(html, /if \(new URLSearchParams\(location\.search\)\.has\('lavorazione'\)\) document\.documentElement\.classList\.add\('task-detail-active'\)/);
  const restore = html.slice(html.indexOf('        async function restoreTaskList'), html.indexOf('        function viewTask'));
  assert.match(restore, /document\.documentElement\.classList\.remove\('task-detail-active'\)/);
  const detail = html.slice(html.indexOf('        async function renderTaskDetail'), html.indexOf('        let taskEditSession = null;'));
  assert.match(detail, /document\.documentElement\.classList\.add\('task-detail-active'\)/);
});

test('Il filtro assegnatario si popola anche senza il vecchio campo di modifica', async () => {
  const options = [];
  const filter = {
    value: '',
    set innerHTML(_value) { options.length = 0; },
    appendChild(option) { options.push(option); }
  };
  const context = vm.createContext({
    document: {
      getElementById: id => id === 'assigneeFilter' ? filter : null,
      createElement: () => ({})
    },
    window: { dataManager: { getUtenti: async () => [
      { id: 'anna', nome: 'Anna', cognome: 'Rossi', stato: 'attivo' },
      { id: 'mario', nome: 'Mario', cognome: 'Neri', stato: 'disattivo' }
    ] } },
    console
  });
  const start = html.indexOf('        async function loadUsersDropdown()');
  const end = html.indexOf('        let previousAssignmentType', start);
  assert.ok(start > 0 && end > start);
  vm.runInContext(html.slice(start, end), context);
  await context.loadUsersDropdown();
  assert.equal(options.length, 1);
  assert.equal(options[0].value, 'anna');
  assert.equal(options[0].textContent, 'Anna Rossi');
});

test('La perdita di fuoco della ricerca non ridisegna la lista durante il click sul dettaglio', () => {
  const nodes = Object.fromEntries(['searchTasks', 'statusFilter', 'priorityFilter', 'assigneeFilter', 'overdueFilter'].map(id => [id, {
    listeners: {},
    addEventListener(event, callback) { (this.listeners[event] ||= []).push(callback); },
    dispatch(event) { this.listeners[event]?.forEach(callback => callback()); }
  }]));
  let reloads = 0;
  const context = vm.createContext({
    document: { getElementById: id => nodes[id] },
    loadTasks: () => { reloads++; },
    applyFilterStyles: () => {}
  });
  const start = html.indexOf('        function setupFilters()');
  const end = html.indexOf('        function drag(', start);
  assert.ok(start > 0 && end > start);
  vm.runInContext(html.slice(start, end), context);
  context.setupFilters();
  nodes.searchTasks.dispatch('input');
  assert.equal(reloads, 1);
  nodes.searchTasks.dispatch('change');
  assert.equal(reloads, 1);
  nodes.statusFilter.dispatch('change');
  assert.equal(reloads, 2);
});
