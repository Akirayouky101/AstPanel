import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { summarize } = require('../task-work-summary.js');
const session = (userId, taskId, startedAt, endedAt, pauses = []) =>
  ({ userId, userName: userId, taskId, taskTitle: taskId, startedAt, endedAt, pauses });

test('Due pause, rientro e secondo dipendente restano separati', () => {
  const people = summarize([
    session('Anna', 'iniziale', '2026-12-09T07:00:00Z', '2026-12-09T11:00:00Z', [
      { startedAt: '2026-12-09T08:00:00Z', endedAt: '2026-12-09T08:15:00Z' },
      { startedAt: '2026-12-09T09:00:00Z', endedAt: '2026-12-09T09:15:00Z' }
    ]),
    session('Anna', 'rientro', '2026-12-10T12:00:00Z', '2026-12-10T14:00:00Z'),
    session('Marco', 'iniziale', '2026-12-09T09:00:00Z', '2026-12-09T10:00:00Z')
  ]);
  assert.equal(people[0].milliseconds, 330 * 60000);
  assert.deepEqual(people[0].days.map(d => [d.date, d.milliseconds / 60000]), [['2026-12-09', 210], ['2026-12-10', 120]]);
  assert.equal(people[1].milliseconds, 60 * 60000);
});

test('Una sessione in pausa resta parziale senza inventare la fine', () => {
  const result = summarize([session('Anna', 'intervento', '2026-12-09T07:00:00Z', null,
    [{ startedAt: '2026-12-09T08:00:00Z', endedAt: null }])])[0];
  assert.equal(result.partial, true);
  assert.equal(result.milliseconds, 60 * 60000);
  assert.equal(result.days[0].pauses[0].end, null);
});

test('Mezzanotte e cambio ora rispettano la data locale di Roma', () => {
  const overnight = summarize([session('Anna', 'notte', '2026-12-09T22:00:00Z', '2026-12-10T01:00:00Z')])[0];
  assert.deepEqual(overnight.days.map(d => [d.date, d.milliseconds / 60000]), [['2026-12-09', 60], ['2026-12-10', 120]]);
  const daylight = summarize([session('Anna', 'cambio ora', '2026-03-29T00:00:00Z', '2026-03-29T02:00:00Z')])[0];
  assert.equal(daylight.milliseconds, 120 * 60000);
  assert.throws(() => summarize([session('Anna', 'invalid', '2026-12-09T08:00:00Z', '2026-12-09T07:00:00Z')]), /precedente/);
});
