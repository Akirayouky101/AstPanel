import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
require('../task-work-summary.js');
const ui = require('../task-work-summary-ui.js');

test('Il riepilogo converte la risposta server e segnala dati non verificabili', async t => {
  t.after(() => { delete globalThis.supabaseClient; });
  globalThis.supabaseClient = {
    async rpc(name, args) {
      assert.equal(name, 'task_work_admin_summary');
      assert.deepEqual(args, { p_task_id: 'return' });
      return { data: {
        root_task_id: 'root', visibility_unverified: true,
        sessions: [{
          task_id: 'return', task_title: 'Rientro', user_id: 'anna', user_name: 'Anna',
          started_at: '2026-12-10T12:00:00Z', ended_at: '2026-12-10T14:00:00Z', pauses: []
        }]
      }, error: null };
    }
  };
  const report = await ui.load('return');
  assert.equal(report.rootTaskId, 'root');
  assert.equal(report.visibilityUnverified, true);
  assert.equal(globalThis.TaskWorkSummary.summarize(report.sessions)[0].milliseconds, 7200000);
});

test('Errori server e risposte malformate non diventano riepiloghi vuoti', async t => {
  t.after(() => { delete globalThis.supabaseClient; });
  globalThis.supabaseClient = { rpc: async () => ({ error: { message: 'Accesso negato' } }) };
  await assert.rejects(ui.load('root'), /Accesso negato/);
  globalThis.supabaseClient = { rpc: async () => ({ data: { sessions: null } }) };
  await assert.rejects(ui.load('root'), /non valida/);
});

test('Una lettura che non risponde espone il timeout', async () => {
  await assert.rejects(ui.withTimeout(new Promise(() => {}), 5), /Tempo di attesa/);
});

test('Il dettaglio raggruppa per intervento e ordina lavoro e pause senza alterare i totali', t => {
  class Element {
    constructor(tag) { this.tag = tag; this.children = []; this.style = {}; this.textContent = ''; }
    append(...children) { this.children.push(...children); }
    replaceChildren(...children) { this.children = children; }
  }
  globalThis.document = { createElement: tag => new Element(tag) };
  t.after(() => { delete globalThis.document; });
  const sessions = [
    { userId: 'anna', userName: 'Anna', taskId: 'root', taskTitle: 'Impianto', visitKind: 'initial', startedAt: '2026-12-09T07:00:00Z', endedAt: '2026-12-09T11:00:00Z', pauses: [
      { startedAt: '2026-12-09T08:00:00Z', endedAt: '2026-12-09T08:15:00Z' },
      { startedAt: '2026-12-09T09:00:00Z', endedAt: '2026-12-09T09:15:00Z' }
    ] },
    { userId: 'anna', userName: 'Anna', taskId: 'return', taskTitle: 'Impianto', visitKind: 'return', startedAt: '2026-12-10T12:00:00Z', endedAt: '2026-12-10T14:00:00Z', pauses: [] }
  ];
  const container = new Element('div');
  ui.render(container, { rootTaskId: 'root', sessions });
  const card = container.children.find(child => child.tag === 'details');
  assert.equal(card.children[0].children[1].children[0].textContent, '5 h 30 min');
  const [first, second] = card.children[1].children;
  assert.deepEqual(first.children[0].children.map(child => child.textContent), ['09/12/2026', '3 h 30 min']);
  const initial = first.children[1];
  assert.equal(initial.children[0].textContent, 'Intervento iniziale');
  assert.deepEqual(initial.children.slice(2).map(row => row.children.map(cell => cell.textContent)), [
    ['Lavoro', '08:00–09:00'], ['Pausa', '09:00–09:15'],
    ['Lavoro', '09:15–10:00'], ['Pausa', '10:00–10:15'],
    ['Lavoro', '10:15–12:00']
  ]);
  assert.equal(second.children[1].children[0].textContent, 'Rientro');
});

test('Le ore storiche non classificate sono visibili ma separate dai totali classificati', t => {
  class Element {
    constructor(tag) { this.tag = tag; this.children = []; this.style = {}; this.textContent = ''; }
    append(...children) { this.children.push(...children); }
    replaceChildren(...children) { this.children = children; }
  }
  globalThis.document = { createElement: tag => new Element(tag) };
  t.after(() => { delete globalThis.document; });
  const common = { userId: 'anna', userName: 'Anna', startedAt: '2026-12-10T12:00:00Z', endedAt: '2026-12-10T14:00:00Z', pauses: [] };
  const container = new Element();
  ui.render(container, { rootTaskId: 'root', sessions: [
    { ...common, taskId: 'root', taskTitle: 'Principale', visitKind: null },
    { ...common, taskId: 'maintenance', taskTitle: 'Manutenzione', visitKind: 'maintenance' },
    { ...common, taskId: 'old', taskTitle: 'Visita pregressa', visitKind: null }
  ] });
  const cards = container.children.filter(child => child.tag === 'details');
  assert.equal(cards[0].children[0].children[1].children[0].textContent, '2 h 00 min');
  assert.ok(container.children.some(child => /Manutenzione · ore separate/.test(child.textContent)));
  assert.equal(cards[1].children[0].children[1].children[0].textContent, '2 h 00 min');
  assert.ok(container.children.some(child => /storici non classificati/.test(child.textContent)));
  assert.equal(cards[2].children[0].children[1].children[0].textContent, '2 h 00 min');
  const historical = cards[2].children[1].children[0].children[1];
  assert.equal(historical.children[0].textContent, 'Intervento storico');
  assert.equal(historical.children[1].textContent, 'Visita pregressa');
});

test('Totale include manutenzione, sottrae pausa e distingue ore-persona da durata sovrapposta', t => {
  class Element {
    constructor(tag) { this.tag = tag; this.children = []; this.style = {}; this.textContent = ''; }
    append(...children) { this.children.push(...children); }
    replaceChildren(...children) { this.children = children; }
  }
  globalThis.document = { createElement: tag => new Element(tag) };
  t.after(() => { delete globalThis.document; });
  const base = { userId: 'anna', userName: 'Anna', pauses: [] };
  const entries = [
    { ...base, taskId: 'root', taskTitle: 'Principale', visitKind: 'initial', startedAt: '2026-12-10T07:00:00Z', endedAt: '2026-12-10T09:00:00Z' },
    { ...base, taskId: 'return', taskTitle: 'Rientro', visitKind: 'return', startedAt: '2026-12-10T10:00:00Z', endedAt: '2026-12-10T11:30:00Z',
      pauses: [{ startedAt: '2026-12-10T10:30:00Z', endedAt: '2026-12-10T10:45:00Z' }] },
    { ...base, taskId: 'maintenance', taskTitle: 'Manutenzione', visitKind: 'maintenance', startedAt: '2026-12-10T12:00:00Z', endedAt: '2026-12-10T12:45:00Z' }
  ];
  const container = new Element('div');
  ui.render(container, { rootTaskId: 'root', sessions: entries });
  assert.match(container.children[0].textContent, /4 h 00 min/);
  assert.ok(container.children.some(child => /Rientro.*1 h 15 min ore-persona · 1 h 15 min durata/.test(child.textContent)));
  ui.render(container, { rootTaskId: 'root', sessions: [...entries,
    { ...entries[2], userId: 'marco', userName: 'Marco' }] });
  assert.match(container.children[0].textContent, /4 h 45 min/);
  assert.ok(container.children.some(child => /Manutenzione.*1 h 30 min ore-persona · 0 h 45 min durata/.test(child.textContent)));
});
