import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const root = new URL('../', import.meta.url);
function calendar() {
    const elements = new Map();
    let loads = 0;
    const window = { loadData() { loads++; } };
    const ctx = vm.createContext({
        window, Date, Intl,
        document: { getElementById(id) {
            if (!elements.has(id)) elements.set(id, { value: '', textContent: '' });
            return elements.get(id);
        } }
    });
    for (const file of ['attendance-utils.js', 'attendance-calendar.js']) {
        vm.runInContext(readFileSync(new URL(file, root), 'utf8'), ctx);
    }
    return { api: window.AttendanceCalendar, elements, loads: () => loads };
}
test('calendar periods use Rome dates and exact calendar boundaries', () => {
    const { api } = calendar();
    for (const [kind, day, start, end] of [
        ['today', '2026-10-27', '2026-10-27', '2026-10-27'],
        ['month', '2026-10-27', '2026-10-01', '2026-10-31'],
        ['month', '2028-02-20', '2028-02-01', '2028-02-29'],
        ['month', '2026-02-20', '2026-02-01', '2026-02-28'],
        ['previous', '2026-01-04', '2025-12-01', '2025-12-31'],
        ['week', '2026-11-01', '2026-10-26', '2026-11-01'],
        ['week', '2026-03-29', '2026-03-23', '2026-03-29']
    ]) {
        const period = api.range(kind, day);
        assert.equal(period.start, start);
        assert.equal(period.end, end);
    }
    assert.throws(() => api.range('invalid'), /non riconosciuto/);
});
test('quick period updates both labels and reloads once without resetting other filters', () => {
    const c = calendar();
    c.api.sync();
    c.elements.set('filterEmployee', { value: 'employee' });
    c.elements.set('filterType', { value: 'normale' });
    c.api.preset('month');
    assert.equal(c.loads(), 1);
    const start = c.elements.get('filterStartDate').value;
    assert.match(start, /^\d{4}-\d{2}-01$/);
    assert.ok(c.elements.get('filterEndDate').value >= start);
    assert.ok(c.elements.get('filterStartButton').textContent.includes('01'));
    assert.ok(c.elements.get('attendancePeriodLabel').textContent.includes('—'));
    assert.equal(c.elements.get('filterEmployee').value, 'employee');
    assert.equal(c.elements.get('filterType').value, 'normale');
});
test('filter reset button is closed before summary table and dates initialize before data loads', () => {
    const html = readFileSync(new URL('gestione-orari.html', root), 'utf8');
    const reset = html.indexOf('onclick="resetOrariFilters()"');
    const table = html.indexOf('<tbody id="summaryBody"');
    assert.ok(html.indexOf('</button>', reset) < table);
    assert.ok(html.includes('Riepilogo del periodo selezionato'));
    assert.ok(html.includes('attendance-calendar.css'));
    assert.ok(html.includes('attendance-calendar.js'));
    const initialize = html.indexOf("const period = window.AttendanceCalendar.range('month')");
    assert.ok(initialize > 0);
    assert.ok(initialize < html.indexOf('await loadData();', initialize));
    assert.ok(!html.includes("firstDay.toISOString().split('T')[0]"));
});
