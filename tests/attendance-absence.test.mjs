import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const source = readFileSync(new URL('../attendance-utils.js', import.meta.url), 'utf8');
const window = {};
vm.runInNewContext(source, vm.createContext({ window, Date, Intl }));

test('calendar absence labels recognize supported Italian types only', () => {
    const { calendarAbsenceLabel } = window.AttendanceUtils;
    assert.equal(calendarAbsenceLabel('Mutua'), 'Mutua');
    assert.equal(calendarAbsenceLabel('Malattia'), 'Mutua');
    assert.equal(calendarAbsenceLabel('Permesso retribuito'), 'Permesso');
    assert.equal(calendarAbsenceLabel('Ferie estive'), 'Ferie');
    assert.equal(calendarAbsenceLabel('Aspettativa'), 'Aspettativa');
    assert.equal(calendarAbsenceLabel('Congedo maternità'), 'Maternità');
    assert.equal(calendarAbsenceLabel('Chiusura aziendale'), null);
});

test('current calendar absence applies date range and employee targeting', async () => {
    const rows = [
        { data_inizio: '2026-11-01', data_fine: '2026-11-08', user_ids: ['employee-1'], motivo: 'Mutua' },
        { data_inizio: '2026-11-02', data_fine: '2026-11-10', user_ids: ['employee-1'], motivo: 'Ferie' },
        { data_inizio: '2026-11-02', data_fine: '2026-11-12', user_ids: ['employee-2'], motivo: 'Aspettativa' },
        { data_inizio: '2026-11-02', data_fine: '2026-11-12', user_ids: [], motivo: 'Chiusura aziendale' }
    ];
    const filters = [];
    const query = {
        select() { return this; },
        lte(column, value) { filters.push([column, value]); return this; },
        gte(column, value) { filters.push([column, value]); return this; },
        then(resolve, reject) { return Promise.resolve({ data: rows, error: null }).then(resolve, reject); }
    };
    const result = await window.AttendanceUtils.getCurrentCalendarAbsence({
        from(table) {
            assert.equal(table, 'giorni_bloccati');
            return query;
        }
    }, 'employee-1', '2026-11-05');

    assert.deepEqual(filters, [
        ['data_inizio', '2026-11-05'],
        ['data_fine', '2026-11-05']
    ]);
    assert.equal(result.tipo, 'Ferie');
    assert.equal(result.data_fine, '2026-11-10');
});

test('calendar absence lookup reports database failures', async () => {
    const query = {
        select() { return this; },
        lte() { return this; },
        gte() { return this; },
        then(resolve, reject) {
            return Promise.resolve({ data: null, error: new Error('query failed') }).then(resolve, reject);
        }
    };

    await assert.rejects(
        window.AttendanceUtils.getCurrentCalendarAbsence({ from: () => query }, 'employee-1', '2026-11-05'),
        /query failed/
    );
});

test('admin calendar lets an absence target one employee and a selected date range', () => {
    const html = readFileSync(new URL('../calendario-admin.html', import.meta.url), 'utf8');
    assert.match(html, /_dayViewAction\('assenza'\)/);
    assert.match(html, /id="employeeAbsenceType"/);
    assert.match(html, /id="employeeAbsenceUser"/);
    assert.match(html, /id="employeeAbsenceStart" type="button"/);
    assert.match(html, /id="employeeAbsenceEnd" type="button"/);
    assert.match(html, /id="employeeAbsenceCalendarGrid"/);
    assert.doesNotMatch(html, /id="employeeAbsence(?:Start|End)" type="date"/);
    assert.match(html, /id="employeeAbsenceDuration"/);

    const script = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
        .find(match => match[2].includes('function saveEmployeeAbsence'))?.[2];
    assert.ok(script, 'The calendar absence handlers should be present');
    assert.doesNotThrow(() => new vm.Script(script, { filename: 'calendario-admin.html' }));
    assert.match(script, /user_ids:\s*\[userId\]/);
    assert.match(script, /motivo:\s*reason/);
    assert.match(script, /data_inizio:\s*startDate/);
    assert.match(script, /data_fine:\s*endDate/);
    assert.match(script, /Durata: \$\{days\}/);
});

test('absence dates can be selected in the modal calendar and update the inclusive duration', () => {
    const html = readFileSync(new URL('../calendario-admin.html', import.meta.url), 'utf8');
    const script = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
        .find(match => match[2].includes('function saveEmployeeAbsence'))?.[2];
    const functionsStart = script.indexOf('let employeeAbsenceCalendarMonth');
    const functionsEnd = script.indexOf('function closeEmployeeAbsenceModal', functionsStart);
    assert.ok(functionsStart >= 0 && functionsEnd > functionsStart);

    const elements = {
        employeeAbsenceStart: { dataset: { date: '2026-06-03' }, setAttribute(name, value) { this[name] = value; } },
        employeeAbsenceEnd: { dataset: { date: '2026-06-03' }, setAttribute(name, value) { this[name] = value; } },
        employeeAbsenceCalendarTitle: {},
        employeeAbsenceCalendarGrid: {},
        employeeAbsenceDuration: {}
    };
    const context = vm.createContext({
        document: { getElementById(id) { return elements[id]; } },
        Date
    });
    vm.runInContext(script.slice(functionsStart, functionsEnd), context);

    context.setEmployeeAbsenceActiveField('end');
    context.selectEmployeeAbsenceDate('2026-06-08');
    assert.equal(elements.employeeAbsenceEnd.dataset.date, '2026-06-08');
    assert.equal(elements.employeeAbsenceDuration.textContent, 'Durata: 6 giorni');
    assert.match(elements.employeeAbsenceCalendarGrid.innerHTML, /onclick="selectEmployeeAbsenceDate\('/);

    context.setEmployeeAbsenceActiveField('start');
    context.selectEmployeeAbsenceDate('2026-06-10');
    assert.equal(elements.employeeAbsenceStart.dataset.date, '2026-06-10');
    assert.equal(elements.employeeAbsenceEnd.dataset.date, '2026-06-10');
    assert.equal(elements.employeeAbsenceDuration.textContent, 'Durata: 1 giorno');
});

test('calendar renders employee absences as labeled all-day bars without changing real blocked days', async () => {
    const html = readFileSync(new URL('../calendario-admin.html', import.meta.url), 'utf8');
    assert.match(html, /<script src="attendance-utils\.js"><\/script>/);
    const script = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
        .find(match => match[2].includes('async function caricaBlocksNelCalendario'))?.[2];
    const start = script.indexOf('async function caricaBlocksNelCalendario');
    const end = script.indexOf('async function aggiornaBlocksNelCalendario', start);
    assert.ok(start >= 0 && end > start);
    assert.match(script, /await caricaBlocksNelCalendario\(\)/);

    const entries = [
        {
            id: 'old-absence',
            extendedProps: { tipo: 'assenza' },
            remove() { events.splice(events.indexOf(this), 1); }
        },
        {
            id: 'absence-1',
            data_inizio: '2026-11-06',
            data_fine: '2026-11-08',
            user_ids: ['employee-1'],
            motivo: 'Mutua'
        },
        {
            id: 'block-1',
            data_inizio: '2026-11-09',
            data_fine: '2026-11-10',
            user_ids: [],
            motivo: 'Chiusura aziendale'
        }
    ];
    let events = [
        ...entries.slice(0, 1),
        {
            id: 'old-block',
            extendedProps: { tipo: 'blocco' },
            remove() { events.splice(events.indexOf(this), 1); }
        }
    ];
    const query = {
        select() { return this; },
        order() { return this; },
        then(resolve, reject) {
            return Promise.resolve({ data: entries.slice(1), error: null }).then(resolve, reject);
        }
    };
    const context = vm.createContext({
        window: { AttendanceUtils: window.AttendanceUtils },
        calendar: {
            getEvents() { return events; },
            addEvent(event) { events.push(event); }
        },
        allUsers: [{ id: 'employee-1', nome: 'Diego', cognome: 'Marruchi' }],
        console,
        Date
    });
    context.window.supabaseClient = { from: () => query };
    vm.runInContext(script.slice(start, end), context);
    await context.caricaBlocksNelCalendario();

    const absence = events.find(event => event.id === 'assenza-absence-1');
    assert.equal(absence.title, 'Diego Marruchi Mutua');
    assert.equal(absence.start, '2026-11-06');
    assert.equal(absence.end, '2026-11-09');
    assert.equal(absence.allDay, true);
    assert.equal(absence.display, 'auto');
    assert.notEqual(absence.backgroundColor, '#ef4444');
    assert.equal(absence.extendedProps.tipo, 'assenza');

    const block = events.find(event => event.id === 'blocco-block-1');
    assert.equal(block.display, 'background');
    assert.equal(block.backgroundColor, '#ef4444');
    assert.equal(events.some(event => event.id === 'old-absence' || event.id === 'old-block'), false);
});

test('timeclock service refuses a new entry during a calendar absence', async () => {
    const serviceSource = readFileSync(new URL('../timbrature-service.js', import.meta.url), 'utf8');
    let insertAttempted = false;
    const context = vm.createContext({
        window: {
            supabaseClient: {
                from() {
                    insertAttempted = true;
                    throw new Error('an entry must not be inserted');
                }
            },
            AttendanceUtils: {
                getCurrentCalendarAbsence: async () => ({
                    tipo: 'Mutua',
                    data_fine: '2026-11-08'
                })
            }
        },
        document: { addEventListener() {} },
        Date
    });
    vm.runInContext(serviceSource, context);

    await assert.rejects(
        new context.window.TimbratureService().timbraIngresso('employee-1'),
        /Timbratura non richiesta: Mutua/
    );
    assert.equal(insertAttempted, false);
});
