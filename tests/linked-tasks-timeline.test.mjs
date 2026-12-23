import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

test('Lo storico mostra principale, rientri e corrente in ordine di data', async () => {
  const rows = [
    { id: 'root', titolo: 'Principale', stato: 'in_corso', data_inizio: '2026-12-10', parent_task_id: null },
    { id: 'later', titolo: 'Rientro futuro', stato: 'da_fare', data_inizio: '2026-12-20', parent_task_id: 'root', visit_kind: 'return', giornate_json: JSON.stringify([{ data: '2026-12-20', ora_inizio: '08:30', ora_fine: '12:00' }, { data: '2026-12-21', ora_inizio: '10:00', ora_fine: '15:00' }]) },
    { id: 'earlier', titolo: 'Rientro precedente', stato: 'da_fare', data_inizio: '2026-12-01', parent_task_id: 'root', visit_kind: 'maintenance', ora_inizio: '09:00', ora_fine: '11:00' },
    { id: 'undated', titolo: 'Senza data', stato: 'da_fare', parent_task_id: 'root' }
  ];
  const supabaseClient = {
    from() {
      let selected = rows;
      return {
        select() { return this; },
        eq(key, value) { selected = selected.filter(row => row[key] === value); return this; },
        neq(key, value) { selected = selected.filter(row => row[key] !== value); return this; },
        or() { return this; },
        order() { return Promise.resolve({ data: selected }); }
      };
    }
  };
  const context = { window: {}, supabaseClient, console };
  vm.runInNewContext(await readFile(new URL('../linked-tasks.js', import.meta.url), 'utf8'), context);
  for (const task of [rows[0], rows[1]]) {
    const html = await context.window.LinkedTasks.buildTimelineForTask(task);
    const titles = ['Rientro precedente', 'Principale', 'Rientro futuro', 'Senza data'];
    const positions = titles.map(title => html.indexOf(`>${title}</p>`));
    assert.ok(positions.every(position => position >= 0));
    assert.deepEqual([...positions].sort((a, b) => a - b), positions);
    assert.match(html, /Lavorazione corrente/);
    assert.match(html, /Lavorazione principale/);
    assert.match(html, /Intervento storico/);
    assert.match(html, />Rientro<\/span>/);
    assert.match(html, />Manutenzione<\/span>/);
    assert.match(html, /20\/12\/2026 · 08:30–12:00/);
    assert.match(html, /21\/12\/2026 · 10:00–15:00/);
    assert.match(html, /01\/12\/2026 · 09:00–11:00/);
  }
});

test('Lo storico segnala giornate non leggibili', async () => {
  const rows = [{ id: 'child', parent_task_id: 'root', titolo: 'Visita', giornate_json: '{' }];
  const context = { window: {}, console, supabaseClient: { from: () => ({
    select() { return this; }, eq() { return this; },
    order() { return Promise.resolve({ data: rows, error: null }); }
  }) } };
  vm.runInNewContext(await readFile(new URL('../linked-tasks.js', import.meta.url), 'utf8'), context);
  const html = await context.window.LinkedTasks.buildTimelineForTask({ id: 'root', titolo: 'Principale' });
  assert.match(html, /Impossibile leggere le giornate programmate/);
});
