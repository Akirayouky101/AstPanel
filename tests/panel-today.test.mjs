import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const today = require('../panel-today.js');
const source = await readFile(new URL('../panel-today.js', import.meta.url), 'utf8');

test('le scadute sono lavorazioni principali aperte, con le stesse famiglie della lista', () => {
    const tasks = [
        { id: 'child', parent_task_id: 'a', scadenza: '2020-01-01', stato: 'da_fare' },
        { id: 'a', scadenza: '2020-01-01', stato: 'in_corso' },
        { id: 'b', scadenza: '2020-01-01', stato: 'completato' },
        { id: 'c', scadenza: '2020-01-01', stato: 'annullata' },
        { id: 'd', scadenza: '2099-01-01', stato: 'da_fare' }
    ];
    assert.deepEqual(today.families(tasks).filter(f => today.overdue(f.root, new Date('2026-12-16T12:00:00'))).map(f => f.root.id), ['a']);
    assert.deepEqual(['pending', 'pendente', 'in_attesa', 'approved'].map(status => today.pending({ status })), [true, true, true, false]);
});

test('gli eventi di oggi comprendono giornate intere e rispettano la fine esclusiva', () => {
    const date = '2026-12-16';
    const events = [
        { start: date, end: '2026-12-17', allDay: true },
        { start: '2026-12-15', end: date, allDay: true },
        { start: date + 'T09:00:00', end: date + 'T10:00:00' },
        { start: date, display: 'background' }
    ];
    assert.deepEqual(events.map(event => today.eventOnDay(event, date)), [true, false, true, false]);
});

test('i contatori restano in caricamento e mostrano errore invece di zero al fallimento', async () => {
    const nodes = Object.fromEntries(['overdue', 'appointments'].map(id => ['today-' + id, { textContent: '' }]));
    let resolveTasks;
    const window = {
        TasksAPI: { getAll: () => new Promise(resolve => { resolveTasks = resolve; }) },
        dataManager: { syncCalendarFromTasks: async () => [] }
    };
    const context = vm.createContext({ window, document: { getElementById: id => nodes[id] }, console });
    vm.runInContext(source, context);
    const loading = window.PanelToday.refreshTasks();
    assert.equal(nodes['today-overdue'].textContent, '…');
    assert.equal(nodes['today-appointments'].textContent, '…');
    resolveTasks([]);
    await loading;
    assert.equal(nodes['today-overdue'].textContent, '0');
    assert.equal(nodes['today-appointments'].textContent, '0');
    window.dataManager.syncCalendarFromTasks = async () => { throw new Error('test'); };
    window.TasksAPI.getAll = async () => [];
    context.console = { error() {} };
    await window.PanelToday.refreshTasks();
    assert.equal(nodes['today-overdue'].textContent, 'Non disponibile');
    assert.equal(nodes['today-appointments'].textContent, 'Non disponibile');
});
