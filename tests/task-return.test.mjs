import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { isOpen, kindFor, resolveRoot, payload } = require('../task-return.js');

test('Il rientro risale alla principale e rileva collegamenti circolari', async () => {
  const rows = { a: { id: 'a', parent_task_id: 'b' }, b: { id: 'b', parent_task_id: 'c' }, c: { id: 'c' } };
  const client = { from: () => ({ select: () => ({ eq: (_, id) => ({ single: async () => ({ data: rows[id] }) }) }) }) };
  assert.equal((await resolveRoot(client, 'a')).id, 'c');
  rows.c.parent_task_id = 'a';
  await assert.rejects(resolveRoot(client, 'a'), /circolare/);
});

test('Il payload non copia materiali o preventivi e valida stato e orari', () => {
  const root = { id: 'root', titolo: 'Impianto', client_id: 'customer', stato: 'in_corso' };
  const day = (data, ora_inizio = '', ora_fine = '') => ({ data, ora_inizio, ora_fine });
  const result = payload(root, [day('2026-12-20', '09:00', '11:30')], ['user'], 'Nota');
  assert.equal(result.parent_task_id, 'root');
  assert.equal(result.cliente_id, 'customer');
  assert.deepEqual(result.materiali, []);
  assert.deepEqual(result.preventivi, []);
  assert.deepEqual(result.giornate, [{ data: '2026-12-20', ora_inizio: '09:00', ora_fine: '11:30', giornata_intera: false }]);
  assert.throws(() => payload(root, [day('2026-12-20', '11:30', '09:00')], ['user'], ''), /orario/);
  assert.throws(() => payload(root, [day('2026-12-20')], [], ''), /assegnatari/);
  assert.throws(() => payload(root, [day('2026-02-30')], ['user'], ''), /data valida/);
  assert.throws(() => payload(root, [day('2026-12-20'), day('2026-12-20')], ['user'], ''), /più volte/);
  assert.throws(() => payload({ ...root, client_id: null }, [day('2026-12-20')], ['user'], ''), /Cliente mancante/);
  for (const stato of ['completato', 'completata', 'annullato', 'annullata']) {
    assert.equal(isOpen({ stato }), false);
    assert.throws(() => payload({ ...root, stato }, [day('2026-12-20')], ['user'], ''), /principale/);
  }
  assert.equal(kindFor({ stato: 'completato', progresso: 100 }), 'maintenance');
  assert.equal(kindFor({ stato: 'in_corso', progresso: 100 }), 'return');
  assert.equal(kindFor({ stato: 'annullato' }), null);
  const maintenance = payload({ ...root, stato: 'completato' }, [day('2026-12-20')], ['user'], '', '', 'maintenance');
  assert.equal(maintenance.visit_kind, 'maintenance');
  assert.deepEqual(maintenance.materiali, []);
  assert.deepEqual(maintenance.preventivi, []);
  assert.throws(() => payload({ ...root, stato: 'annullato' }, [day('2026-12-20')], ['user'], '', '', 'maintenance'), /principale/);
  const multi = payload(root, [day('2027-01-03', '11:00', '12:00'), day('2026-12-20', '08:00', '17:00'),
    day('2026-12-21', '08:00', '17:00')], ['user'], '');
  assert.deepEqual(multi.giornate.map(item => item.data), ['2026-12-20', '2026-12-21', '2027-01-03']);
  assert.equal(multi.data_inizio, '2026-12-20');
  assert.equal(multi.scadenza, '2027-01-03');
});
