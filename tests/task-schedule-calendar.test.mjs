import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const source = await readFile(new URL('../data-migration.js', import.meta.url), 'utf8');
const start = source.indexOf('    async syncCalendarFromTasks(');
const end = source.indexOf('\n};\n\nconsole.log', start);
assert.ok(start > 0 && end > start);
const context = vm.createContext({ window: {}, console, Date });
const manager = vm.runInContext(`({ ${source.slice(start, end)} })`, context);

test('Gli script inline del calendario sono JavaScript valido', async () => {
  const html = await readFile(new URL('../calendario-admin.html', import.meta.url), 'utf8');
  const scripts = [...html.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi)];
  assert.ok(scripts.length > 0);
  for (const [, script] of scripts) new vm.Script(script);
});

test('Calendario interno: sole giornate scelte, orari distinti e stesso intervento', async () => {
  const days = [
    { data: '2026-12-20', ora_inizio: '08:00', ora_fine: '17:00' },
    { data: '2026-12-21', ora_inizio: '08:00', ora_fine: '17:00' },
    { data: '2027-01-03', ora_inizio: '10:00', ora_fine: '15:00' }
  ];
  manager.getLavorazioni = async () => ['return', 'maintenance'].map(kind => ({
    id: kind, parent_task_id: `${kind}-root`, titolo: kind, stato: 'da_fare',
    assigned_user_id: 'u', data_inizio: days[0].data, scadenza: days.at(-1).data,
    giornate_json: JSON.stringify(days)
  }));
  const events = await manager.syncCalendarFromTasks();
  for (const kind of ['return', 'maintenance']) {
    const own = events.filter(event => event.extendedProps.taskId === kind);
    assert.deepEqual(Array.from(own, event => event.start),
      ['2026-12-20T08:00', '2026-12-21T08:00', '2027-01-03T10:00']);
    assert.ok(own.every(event => event.extendedProps.parentTaskId === `${kind}-root`));
    assert.equal(new Set(own.map(event => event.id)).size, 3);
  }
});

test('Giornata senza orario termina il giorno successivo anche nel fuso italiano', async () => {
  manager.getLavorazioni = async () => [{
    id: 'day', titolo: 'Intervento', stato: 'da_fare', assigned_user_id: 'u',
    data_inizio: '2026-12-20', scadenza: '2026-12-20',
    giornate_json: JSON.stringify([{ data: '2026-12-20', ora_inizio: '', ora_fine: '' }])
  }];
  const [event] = await manager.syncCalendarFromTasks();
  assert.equal(event.start, '2026-12-20');
  assert.equal(event.end, '2026-12-21');
});
