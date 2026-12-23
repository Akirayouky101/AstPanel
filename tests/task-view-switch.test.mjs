import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const html = await readFile(new URL('../gestione-lavorazioni.html', import.meta.url), 'utf8');

test('la Lista è unica e i filtri di stato iniziano da Da fare', () => {
  assert.match(html, /id="listView" class="bg-white /);
  assert.doesNotMatch(html, /id="kanbanView"|id="kanbanViewBtn"|id="listViewBtn"/);
  const tabs = [...html.matchAll(/data-list-filter="([^"]*)" aria-pressed="([^"]*)"[^>]*>([^<]+)<\/button>/g)]
    .map(([, status, pressed, label]) => ({ status, pressed, label }));
  assert.deepEqual(tabs, [
    { status: 'da_fare', pressed: 'true', label: 'Da fare' },
    { status: 'in_corso', pressed: 'false', label: 'In corso' },
    { status: 'completato', pressed: 'false', label: 'Completate' },
    { status: '', pressed: 'false', label: 'Tutte' }
  ]);
  assert.match(html, /<option value="da_fare" selected>Da fare<\/option>/);
});

test('la selezione dello stato aggiorna il filtro e ricarica la Lista', () => {
  const status = { value: 'da_fare' };
  const buttons = ['da_fare', 'in_corso', 'completato'].map(value => ({
    dataset: { listFilter: value }, setAttribute(_name, selected) { this.selected = selected; }
  }));
  const context = vm.createContext({
    document: {
      getElementById: () => status,
      querySelectorAll: () => buttons
    },
    applyFilterStyles: () => {},
    loadTasks: refresh => { context.loaded = refresh; }
  });
  const start = html.indexOf('        function setTaskListFilter(');
  const end = html.indexOf('        // ===== PRIORITY PILL BUTTONS', start);
  assert.ok(start > 0 && end > start);
  vm.runInContext(html.slice(start, end), context);
  context.setTaskListFilter('completato');
  assert.equal(status.value, 'completato');
  assert.deepEqual(buttons.map(button => button.selected), ['false', 'false', 'true']);
  assert.equal(context.loaded, false);
});
