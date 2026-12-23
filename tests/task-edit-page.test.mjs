import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const html = await readFile(new URL('../gestione-lavorazioni.html', import.meta.url), 'utf8');
const start = html.indexOf('        let _wizardExcludedScheduleDates = new Set();');
const end = html.indexOf('        function _wizardScheduleChanged(date)', start);
assert.ok(start > 0 && end > start);
const scheduleCode = html.slice(start, end);

test('allargando l’intervallo restano orari, weekend scelti e giorni esclusi', () => {
    const fields = {
        'wizard-data-inizio': { value: '2026-07-03' },
        'wizard-scadenza': { value: '2026-07-07' }
    };
    const window = { taskWizard: { _editPageMode: true, wizardData: { giornate: [
        { data: '2026-07-03', ora_inizio: '08:00', ora_fine: '14:30' },
        { data: '2026-07-04', ora_inizio: '10:00', ora_fine: '12:00', nota: 'conserva' },
        { data: '2026-07-06', ora_inizio: '09:00', ora_fine: '17:00' }
    ] } } };
    const context = vm.createContext({ window, document: { getElementById: id => fields[id] }, Date, Set });
    vm.runInContext(scheduleCode, context);
    vm.runInContext("_wizardScheduleRangeKey = '2026-07-03|2026-07-06'; _wizardExcludedScheduleDates = new Set(['2026-07-05']);", context);
    context._resetWizardScheduleSelection();
    assert.deepEqual(Array.from(context._wizardDatesInRange()), ['2026-07-03', '2026-07-04', '2026-07-06', '2026-07-07']);
    assert.equal(window.taskWizard.wizardData.giornate[1].ora_inizio, '10:00');
    assert.equal(window.taskWizard.wizardData.giornate[1].nota, 'conserva');
});

test('la raccolta conserva i dati aggiuntivi e le pause delle giornate esistenti', () => {
    const fields = {
        'wizard-data-inizio': { value: '2026-07-03' },
        'wizard-scadenza': { value: '2026-07-03' },
        'wizard-full-day-2026-07-03': { checked: false },
        'wizard-start-2026-07-03': { value: '08:00' },
        'wizard-end-2026-07-03': { value: '15:00' }
    };
    const window = { taskWizard: { _editPageMode: true, wizardData: { giornate: [
        { data: '2026-07-03', ora_inizio: '08:00', ora_fine: '14:00', giornata_intera: false, pausa_minuti: 30, nota: 'nota' }
    ] } } };
    const context = vm.createContext({ window, document: { getElementById: id => fields[id] }, Date, Set });
    vm.runInContext(scheduleCode, context);
    const [day] = context._collectWizardDaySchedules();
    assert.equal(day.ora_fine, '15:00');
    assert.equal(day.pausa_minuti, 30);
    assert.equal(day.nota, 'nota');
});

test('una data singola nel weekend è pianificata anche se era esclusa dal vecchio intervallo', () => {
    const fields = {
        'wizard-data-inizio': { value: '2026-07-04' },
        'wizard-scadenza': { value: '2026-07-04' }
    };
    const window = { taskWizard: { _editPageMode: true, wizardData: { giornate: [] } } };
    const context = vm.createContext({ window, document: { getElementById: id => fields[id] }, Date, Set });
    vm.runInContext(scheduleCode, context);
    vm.runInContext("_wizardScheduleRangeKey = '2026-07-03|2026-07-06'; _wizardExcludedScheduleDates = new Set(['2026-07-04']);", context);
    context._resetWizardScheduleSelection();
    assert.deepEqual(Array.from(context._wizardDatesInRange()), ['2026-07-04']);
});
