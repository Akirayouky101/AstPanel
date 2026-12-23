import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const summary = require('../task-work-summary.js');
const { payload } = require('../task-return.js');
const html = await readFile(new URL('../preview-visite-lavorazioni.html', import.meta.url), 'utf8');
const script = html.match(/<script>\s*([\s\S]*?)<\/script>/)[1];
const nodes = new Map();
const document = {
  getElementById(id) {
    if (!nodes.has(id)) nodes.set(id, { innerHTML: '', dataset: {}, addEventListener() {}, querySelectorAll: () => [], scrollIntoView() {} });
    return nodes.get(id);
  },
  querySelectorAll: () => []
};
const ctx = vm.createContext({ document, TaskWorkSummary: summary, console });
vm.runInContext(script.replace(/showPage\('list'\);\s*$/, ''), ctx);

test('Il prototipo separa ore e visite senza riclassificare i rientri', () => {
  const result = vm.runInContext(`({
    work: duration(visits.filter(v => v.kind !== 'maintenance')),
    maintenance: duration(visits.filter(v => v.kind === 'maintenance')),
    count: visits.length,
    roots: visits.filter(v => v.kind === 'initial').length,
    returns: visits.filter(v => v.kind === 'return').length,
    maintenanceState: visits.find(v => v.id === 'maintenance').status,
    rootState: root.status
  })`, ctx);
  assert.equal(result.work, '5 h 30 min');
  assert.equal(result.maintenance, '1 h 00 min');
  assert.equal(result.count, 5);
  assert.equal(result.roots, 1);
  assert.equal(result.returns, 2);
  assert.equal(result.maintenanceState, 'da_fare');
  assert.equal(result.rootState, 'completato');
});

test('La visita programmata non mostra ore di una manutenzione già svolta', () => {
  const result = vm.runInContext(`({
    done: duration(visits.filter(v => v.id === 'maintenance-done')),
    planned: duration(visits.filter(v => v.id === 'maintenance')),
    maintenance: duration(visits.filter(v => v.kind === 'maintenance'))
  })`, ctx);
  assert.equal(result.done, '1 h 00 min');
  assert.equal(result.planned, '0 h 00 min');
  assert.equal(result.maintenance, '1 h 00 min');
});

test('Un rientro può avere un titolo specifico mantenendo cliente, collegamento e magazzino', () => {
  const root = { id: 'root', titolo: 'Impianto', client_id: 'cliente', stato: 'in_corso' };
  const value = payload(root, '2026-12-20', '09:00', '10:00', ['anna'], 'Nota', 'Verifica finale');
  assert.equal(value.titolo, 'Verifica finale');
  assert.equal(value.parent_task_id, 'root');
  assert.equal(value.cliente_id, 'cliente');
  assert.deepEqual(value.materiali, []);
  assert.deepEqual(value.preventivi, []);
  assert.throws(() => payload(root, '2026-12-20', '', '', ['anna'], '', 'x'.repeat(256)), /Titolo/);
});

test('Ogni appuntamento del prototipo seleziona la visita corrispondente e la manutenzione compare nello storico cliente', () => {
  for (const id of ['root', 'return1', 'return2', 'maintenance-done', 'maintenance']) {
    ctx.showDetail(id);
    const markup = nodes.get('app').innerHTML;
    assert.match(markup, new RegExp(`id="visit-${id}" class="visit selected"`));
    assert.equal((markup.match(/class="visit selected"/g) || []).length, 1);
  }
  ctx.showPage('client');
  assert.match(nodes.get('app').innerHTML, /Origine: Installazione impianto dimostrativo/);
  assert.match(nodes.get('app').innerHTML, /Manutenzione programmata/);
});
