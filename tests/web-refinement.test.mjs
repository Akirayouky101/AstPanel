import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const { next } = require('../task-appointments.js');

test('Il prossimo appuntamento considera la principale e tutti i rientri attivi', () => {
  const tasks = [
    { id: 'root', scadenza: '2026-12-10', stato: 'in_corso' },
    { id: 'child', parent_task_id: 'root', scadenza: '2026-12-11', ora_inizio: '08:00' },
    { id: 'grandchild', parent_task_id: 'child', giornate_json: JSON.stringify([
      { data: '2026-12-14', ora_inizio: '14:00' },
      { data: '2026-12-11', ora_inizio: '16:00' }
    ]) },
    { id: 'closed', parent_task_id: 'root', scadenza: '2026-12-11', stato: 'annullata' },
    { id: 'standby', parent_task_id: 'root', scadenza: '2026-12-11', visibile: false }
  ];
  assert.deepEqual(next(tasks, 'child', new Date(2026, 11, 11, 12)), { date: '2026-12-11', time: '16:00' });
  assert.deepEqual(next(tasks, 'root', new Date(2026, 11, 12, 12)), { date: '2026-12-14', time: '14:00' });
  assert.equal(next(tasks, 'root', new Date(2026, 11, 15, 12)), null);
});

test('Gli intervalli continuano dal prossimo giorno utile e gli errori non sono scambiati per assenza di appuntamenti', () => {
  const tasks = [{ id: 'root', data_inizio: '2026-12-10', scadenza: '2026-12-15', ora_inizio: '08:00' }];
  assert.deepEqual(next(tasks, 'root', new Date(2026, 11, 11, 12)), { date: '2026-12-14', time: '08:00' });
  assert.throws(() => next([{ id: 'a', parent_task_id: 'missing' }], 'a'), /principale/);
  assert.throws(() => next([{ id: 'a', parent_task_id: 'b' }, { id: 'b', parent_task_id: 'a' }], 'a'), /circolare/);
  assert.throws(() => next([{ id: 'a', giornate_json: '{' }], 'a'), /giornate/i);
});

test('Le assegnazioni dirette, multiple e di squadra contano una volta per task', async () => {
  const html = await readFile(new URL('../admin-dashboard-v2.html', import.meta.url), 'utf8');
  const functionText = html.match(/function taskUids\(t\)\{[^\n]+\}/)?.[0];
  assert.ok(functionText);
  const context = vm.createContext({ teamMembers: { team: ['u1', 'u2', 'u1'] } });
  vm.runInContext(functionText, context);
  const task = { assigned_user_id: 'u1', assigned_team_id: 'team', task_assignments: [{ user_id: 'u1' }, { user_id: 'u1' }] };
  assert.deepEqual(Array.from(context.taskUids(task)), ['u1', 'u2']);
  assert.equal([task, { ...task }].flatMap(t => Array.from(context.taskUids(t))).filter(id => id === 'u1').length, 2);
});
