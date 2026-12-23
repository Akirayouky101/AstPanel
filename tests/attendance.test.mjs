import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';

const root = new URL('../', import.meta.url);
function context() {
    const storage = new Map();
    const window = {};
    const ctx = vm.createContext({
        window, console, Date, Intl, setInterval, clearInterval,
        document: { addEventListener() {} },
        localStorage: {
            getItem: key => storage.get(key),
            setItem: (key, value) => storage.set(key, value),
            removeItem: key => storage.delete(key)
        }
    });
    vm.runInContext(readFileSync(new URL('attendance-utils.js', root), 'utf8'), ctx);
    vm.runInContext(readFileSync(new URL('timbrature-service.js', root), 'utf8'), ctx);
    return window;
}

test('Rome date does not use UTC day at local midnight', () => {
    const { AttendanceUtils: u } = context();
    assert.equal(u.dateKey('2026-10-27T23:30:00Z'), '2026-10-28');
    assert.equal(u.clock('2026-10-27T23:30:00Z'), '00:30:00');
    assert.equal(u.instant('2026-10-28').toISOString(), '2026-10-27T23:00:00.000Z');
});

test('elapsed hours include midnight and DST, without a fixed break', () => {
    const { AttendanceUtils: u } = context();
    const hours = (start, end) => (u.instant(...end) - u.instant(...start)) / 3600000;
    assert.equal(hours(['2026-10-27', '20:00'], ['2026-10-28', '02:00']), 6);
    assert.equal(hours(['2026-10-24', '20:00'], ['2026-10-25', '04:00']), 9);
    assert.equal(hours(['2026-03-28', '20:00'], ['2026-03-29', '04:00']), 7);
    assert.equal(u.formatHours(4 + 4.5), '8h 30m');
    assert.equal(u.formatHours(7.999), '8h 0m');
    assert.throws(() => u.instant('2026-03-29', '02:30'), /inesistente/);
});

test('manual intervals resolve night exits and retain explicit dates', () => {
    const { AttendanceUtils: u } = context();
    for (const exitDay of ['', '2026-10-31', '2026-11-01']) {
        const row = u.manualInterval('2026-10-31', '20:00', '01:00', exitDay);
        assert.equal(row.data_uscita, '2026-11-01');
        assert.equal((new Date(row.uscita_at) - new Date(row.ingresso_at)) / 3600000, 5);
    }
    assert.equal(u.manualInterval('2026-10-31', '08:00', '17:00').data_uscita, '2026-10-31');
    assert.equal(u.manualInterval('2026-10-31', '20:00', '01:00', '2026-11-02').data_uscita, '2026-11-02');
    assert.equal(u.manualInterval('2026-10-31', '20:00', '').uscita_at, null);
    assert.throws(() => u.manualInterval('2026-10-31', '20:00', '01:00', '2026-10-30'), /successive/);
    for (const [entry, exit] of [['20:00', '20:00'], ['20:00:00', '20:00']]) {
        assert.throws(() => u.manualInterval('2026-10-31', entry, exit), /successive/);
    }
});

test('historical fractional-second clocks can be used in overnight and night calculations', () => {
    const { AttendanceUtils: u } = context();
    assert.equal(u.instant('2026-10-28', '15:17:20.239').toISOString(), '2026-10-28T14:17:20.239Z');
    assert.equal(u.instant('2026-10-28', '21:20:59.464688').toISOString(), '2026-10-28T20:20:59.464Z');
    const row = { data: '2026-10-28', ora_ingresso: '21:20:59.464688',
        ora_uscita: '07:17:46.223185', calcolo_versione: 1 };
    assert.equal(u.nightHours(row), 8);
    assert.equal(u.entryLabel(row), '21:20');
    assert.equal(u.exitLabel(row), '07:17');
});

test('completed shift displays real elapsed minutes rather than double rounding decimal hours', () => {
    const { AttendanceUtils: u } = context();
    const row = { ...u.manualInterval('2026-10-28', '15:17:20.239', '07:17:46.223185'),
        calcolo_versione: 2, ore_lavorate: 16.01 };
    assert.equal(u.formatHours(u.shiftHours(row)), '16h 0m');
    assert.equal(u.shiftHours({ ...row, calcolo_versione: 1, ore_lavorate: 8 }), 8);
    assert.equal(u.formatHours(u.shiftHours({ ...row,
        pausa_inizio: '18:00', pausa_fine: '18:30' })), '15h 30m');
});

test('night work counts only actual hours in 22:00-06:00, including partial nights and exact boundaries', () => {
    const { AttendanceUtils: u } = context();
    for (const [entry, exit, expected] of [
        ['20:00', '08:00', 8], ['23:00', '03:00', 4], ['22:00', '06:00', 8],
        ['06:00', '22:00', 0], ['21:00', '22:00', 0], ['05:30', '06:30', 0.5],
        ['21:30', '22:30', 0.5], ['04:30', '10:00', 1.5], ['08:00', '17:00', 0],
        ['21:59:30', '22:00:30', 1 / 120], ['05:59:30', '06:00:30', 1 / 120]
    ]) {
        const row = { ...u.manualInterval('2026-11-06', entry, exit), pausa_minuti: 0 };
        assert.equal(u.nightHours(row), expected, `${entry}-${exit}`);
    }
});

test('night work deducts only pause overlap, including midnight and boundary-spanning pauses', () => {
    const { AttendanceUtils: u } = context();
    for (const [start, end, expected] of [
        ['23:00', '23:30', 7.5], ['21:00', '21:30', 8], ['21:30', '22:30', 7.5],
        ['05:30', '06:30', 7.5], ['23:45', '00:15', 7.5], ['21:00', '07:00', 0]
    ]) {
        const row = { ...u.manualInterval('2026-11-06', '20:00', '08:00'), pausa_inizio: start, pausa_fine: end };
        assert.equal(u.nightHours(row), expected, `${start}-${end}`);
    }
});

test('night work uses real elapsed time over both DST transitions', () => {
    const { AttendanceUtils: u } = context();
    assert.equal(u.nightHours(u.manualInterval('2026-03-28', '22:00', '06:00')), 7);
    assert.equal(u.nightHours(u.manualInterval('2026-10-24', '22:00', '06:00')), 9);
    assert.equal(u.nightHours({
        ...u.manualInterval('2026-10-24', '22:00', '06:00'),
        pausa_inizio_at: '2026-10-25T00:30Z', pausa_fine_at: '2026-10-25T01:30Z'
    }), 8);
});

test('night work splits new shifts and pauses by actual calendar day and month', () => {
    const { AttendanceUtils: u } = context();
    const interval = { ...u.manualInterval('2026-10-31', '20:00', '08:00'), calcolo_versione: 2,
        pausa_inizio: '23:45', pausa_fine: '00:15' };
    const october = u.dailyRecord({ ...interval, giorno: '2026-10-31', ore_giornaliere: 3.75 });
    const november = u.dailyRecord({ ...interval, giorno: '2026-11-01', ore_giornaliere: 7.75 });
    assert.equal(u.nightHours(october), 1.75);
    assert.equal(u.nightHours(november), 5.75);
    assert.equal(u.nightHours(october) + u.nightHours(november), u.nightHours(interval));
    const multiNight = u.manualInterval('2026-11-06', '20:00', '08:00', '2026-11-08');
    assert.equal(u.nightHours(multiNight), 16);
});

test('night work preserves historical allocation and never invents the timing of a duration-only pause', () => {
    const { AttendanceUtils: u } = context();
    const historical = { data: '2026-10-31', ora_ingresso: '20:00', ora_uscita: '08:00', calcolo_versione: 1 };
    assert.equal(u.nightHours(historical), 8);
    assert.equal(u.nightHours(u.dailyRecord({ ...historical, giorno: historical.data })), 8);
    assert.equal(u.nightHours({ ...historical, pausa_minuti: 60 }), null);
    assert.match(u.nightLabel([{ ...historical, pausa_minuti: 60 }]), /da verificare/);
    assert.equal(u.nightHours({ data: historical.data, ora_ingresso: '08:00', ora_uscita: '17:00', pausa_minuti: 60 }), 0);
    assert.equal(u.nightHours({ ...historical, pausa_inizio: '23:00' }), null);
    assert.equal(u.nightHours({ ...historical, ora_uscita: null }), null);
    assert.equal(u.nightHours({ data: historical.data, tipo: 'ferie' }), 0);
});

test('night ordinary and overtime are subsets, never extra hours or mutations of saved records', () => {
    const { AttendanceUtils: u } = context();
    const ordinary = { ...u.manualInterval('2026-11-06', '20:00', '08:00'), tipo: 'normale', ore_lavorate: 12 };
    const overtime = { ...u.manualInterval('2026-11-07', '23:00', '03:00'), tipo: 'straordinario', ore_lavorate: 4 };
    const rows = [ordinary, overtime];
    const before = JSON.stringify(rows);
    const total = u.nightTotals(rows);
    assert.equal(total.ordinary, 8);
    assert.equal(total.overtime, 4);
    assert.equal(total.hours, 12);
    assert.equal(total.unverified, 0);
    assert.equal(JSON.stringify(rows), before);
    assert.equal(rows.reduce((sum, row) => sum + row.ore_lavorate, 0), 16);
});

test('daily hours apply the eight-hour daytime threshold across multiple intervals', () => {
    const { AttendanceUtils: u } = context();
    const row = (entry, exit, hours) => u.dailyRecord({
        ...u.manualInterval('2026-11-06', entry, exit),
        giorno: '2026-11-06',
        user_id: 'employee',
        stato: 'approved',
        ore_giornaliere: hours
    });

    const shortDay = u.hoursBreakdown([
        row('17:00', '18:30', 1.5)
    ]);
    assert.equal(shortDay.ordinary, 1.5);
    assert.equal(shortDay.overtime, 0);

    const fullDay = u.hoursBreakdown([
        row('08:00', '12:00', 4),
        row('13:00', '17:00', 4),
        row('17:00', '18:30', 1.5)
    ]);
    assert.equal(fullDay.ordinary, 8);
    assert.equal(fullDay.overtime, 1.5);
    assert.equal(fullDay.total, 9.5);
});

test('weekend hours are festive and a shift crossing Sunday midnight splits night by calendar day', () => {
    const { AttendanceUtils: u } = context();
    const interval = {
        ...u.manualInterval('2026-11-01', '22:00', '06:00'),
        user_id: 'employee',
        calcolo_versione: 2,
        stato: 'approved'
    };
    const sunday = { ...interval, giorno: '2026-11-01', ore_giornaliere: 2 };
    const monday = { ...interval, giorno: '2026-11-02', ore_giornaliere: 6 };
    const breakdown = u.hoursBreakdown([sunday, monday]);

    assert.equal(breakdown.holiday, 2);
    assert.equal(breakdown.holidayNight, 2);
    assert.equal(breakdown.night, 8);
    assert.equal(breakdown.total, 8);
    assert.equal(breakdown.ordinary, 0);
    assert.equal(breakdown.overtime, 0);
});

test('monthly employee stats use computed daily bands instead of the saved attendance type', async () => {
    const w = context();
    const u = w.AttendanceUtils;
    const row = (day, entry, exit, hours) => ({
        ...u.manualInterval(day, entry, exit),
        giorno: day,
        user_id: 'employee',
        user: { costo_orario: 10 },
        calcolo_versione: 2,
        stato: 'approved',
        tipo: 'normale',
        ore_giornaliere: hours
    });
    const db = database([{
        data: [
            row('2026-11-06', '08:00', '17:00', 8),
            row('2026-11-06', '17:00', '18:30', 1.5),
            row('2026-11-01', '08:00', '12:00', 4)
        ],
        error: null
    }]);
    w.supabaseClient = db;

    const stats = await new w.TimbratureService().loadMonthlyStats('employee');
    assert.equal(stats.oreOrdinarie, 8);
    assert.equal(stats.oreStraordinarie, 1.5);
    assert.equal(stats.oreFestive, 4);
    assert.equal(stats.oreNotturneFestive, 0);
    assert.equal(stats.intervalliDaVerificare, 0);
    assert.equal(stats.totaleOre, 13.5);
    assert.equal(stats.costoTotale, 135);
});

test('a historical untimed break prevents guessed weekday band classification for that day', () => {
    const { AttendanceUtils: u } = context();
    const legacyNight = {
        ...u.manualInterval('2026-11-06', '20:00', '08:00'),
        user_id: 'employee',
        ore_lavorate: 11,
        pausa_minuti: 60,
        stato: 'approved'
    };
    const verifiedDaytime = u.dailyRecord({
        ...u.manualInterval('2026-11-06', '08:00', '16:00'),
        giorno: '2026-11-06',
        user_id: 'employee',
        ore_giornaliere: 8,
        stato: 'approved'
    });
    const breakdown = u.hoursBreakdown([legacyNight, verifiedDaytime]);

    assert.equal(breakdown.total, 19);
    assert.equal(breakdown.ordinary, 0);
    assert.equal(breakdown.overtime, 0);
    assert.equal(breakdown.unverified, 1);
});

test('night work rejects invalid timestamps instead of returning a plausible zero', () => {
    const { AttendanceUtils: u } = context();
    assert.throws(() => u.nightHours({ data: '2026-11-06', ingresso_at: 'invalid', uscita_at: '2026-11-07T07:00Z' }), /Intervallo non valido/);
});

test('live status selects newest open interval and flags stale entries without changing them', () => {
    const { AttendanceUtils: u } = context();
    const rows = [
        { id: 'closed', data: '2026-10-27', ora_ingresso: '08:00', ora_uscita: '17:00' },
        { id: 'recent', data: '2026-10-21', ora_ingresso: '08:00', ingresso_at: '2026-10-21T06:00:00Z' },
        { id: 'old', data: '2026-08-31', ora_ingresso: '07:44', ingresso_at: '2026-08-31T05:44:00Z' }
    ];
    const before = JSON.stringify(rows);
    const result = u.liveAttendance(rows, new Date('2026-10-27T21:00:00Z'));
    assert.equal(result.row.id, 'recent');
    assert.equal(result.openCount, 2);
    assert.equal(result.needsReview, true);
    assert.equal(JSON.stringify(rows), before);
    const active = u.liveAttendance([
        ...rows, { id: 'night', data: '2026-10-27', ora_ingresso: '20:00' }
    ], new Date('2026-10-28T01:00:00Z'));
    assert.equal(active.row.id, 'night');
    assert.equal(active.elapsed, 6);
    assert.equal(active.needsReview, false);
    assert.equal(active.openCount, 3);
    assert.equal(u.liveAttendance([], new Date()).row, null);
    assert.equal(u.liveAttendance([rows[0]], new Date()).openCount, 0);
    assert.equal(u.liveAttendance([
        { ...rows[1], stato: 'rejected' }, rows[0]
    ], new Date()).row.id, 'closed');
});

test('daily report preserves shift dates and shows next-day exit', () => {
    const { AttendanceUtils: u } = context();
    const row = u.dailyRecord({
        data: '2026-10-31', giorno: '2026-11-01', ore_giornaliere: '2',
        ora_uscita: '02:00:00', data_uscita: '2026-11-01'
    });
    assert.equal(row.data, '2026-11-01');
    assert.equal(row.data_turno, '2026-10-31');
    assert.equal(row.ore_lavorate, 2);
    assert.equal(u.exitLabel(row), '02:00 (2026-11-01)');
    assert.equal(u.addDays('2026-10-31', 1), '2026-11-01');
});

test('time-only normalization preserves historical seconds on metadata edits', () => {
    const { AttendanceUtils: u } = context();
    assert.equal(u.sameClock('08:00', '08:00:00'), true);
    assert.equal(u.sameClock('08:00:34', '08:00:34'), true);
    assert.equal(u.sameClock('08:00', '08:00:34'), true);
    assert.equal(u.sameClock('', null), true);
});

test('period queries load all pages rather than silently truncating totals', async () => {
    const { AttendanceUtils: u } = context();
    const rows = Array.from({ length: 1203 }, (_, id) => ({ id }));
    const query = { range: async (start, end) => ({ data: rows.slice(start, end + 1), error: null }) };
    assert.equal((await u.fetchAll(query)).length, 1203);
    await assert.rejects(u.fetchAll({ range: async () => ({ error: new Error('unavailable') }) }), /unavailable/);
});

function database(responses) {
    const calls = [];
    return {
        calls,
        rpc(name, params) {
            calls.push({ rpc: name, params });
            const response = responses.shift();
            return Promise.resolve(response).then(value =>
                value?.error || ['propose_attendance_edit', 'propose_attendance_admin_operation'].includes(name)
                    ? value : { data: { id: params.p_id }, error: null });
        },
        from(table) {
            const call = { table, filters: [] };
            calls.push(call);
            const builder = {
                select() { return this; },
                eq(...args) { call.filters.push(['eq', ...args]); return this; },
                in(...args) { call.filters.push(['in', ...args]); return this; },
                or(...args) { call.filters.push(['or', ...args]); return this; },
                neq(...args) { call.filters.push(['neq', ...args]); return this; },
                not(...args) { call.filters.push(['not', ...args]); return this; },
                is(...args) { call.filters.push(['is', ...args]); return this; },
                lte(...args) { call.filters.push(['lte', ...args]); return this; },
                gte(...args) { call.filters.push(['gte', ...args]); return this; },
                insert(payload) { call.insert = payload; return this; },
                update(payload) { call.update = payload; return this; },
                delete() { call.delete = true; return this; },
                single() { return this; },
                maybeSingle() { return this; },
                order() { return this; },
                limit() { return this; },
                range() { return this; },
                then(resolve, reject) { return Promise.resolve(responses.shift()).then(resolve, reject); }
            };
            return builder;
        }
    };
}

test('active shift lookup has no day filter, even after midnight', async () => {
    const w = context();
    const db = database([
        { data: [{ id: 'night', data: '2026-10-26' }], error: null },
        { data: [{ ore_giornaliere: 2 }, { ore_giornaliere: 4.5 }], error: null }
    ]);
    w.supabaseClient = db;
    const service = new w.TimbratureService();
    assert.equal((await service.loadTodayTimbratura('employee')).id, 'night');
    assert.equal(service.todayHours, 6.5);
    assert.ok(!db.calls[0].filters.some(f => f[1] === 'data'));
    assert.ok(db.calls[0].filters.some(f => f[0] === 'is' && f[1] === 'ora_uscita'));
});

test('duplicate active shifts are surfaced rather than hidden', async () => {
    const w = context();
    w.supabaseClient = database([{ data: null, error: { code: 'PGRST116', message: 'multiple rows' } }]);
    await assert.rejects(new w.TimbratureService().loadTodayTimbratura('employee'), e => e.code === 'PGRST116');
});

test('legacy open shifts remain available and selected shift survives refresh', async () => {
    const w = context();
    const shifts = [{ id: 'latest', data: '2026-10-21' }, { id: 'earlier', data: '2026-09-23' }];
    w.supabaseClient = database([
        { data: shifts }, { data: [] }, { data: shifts }, { data: [] }
    ]);
    const service = new w.TimbratureService();
    assert.equal((await service.loadTodayTimbratura('employee')).id, 'latest');
    assert.equal(service.openShifts.length, 2);
    service.todayTimbratura = shifts[1];
    assert.equal((await service.loadTodayTimbratura('employee')).id, 'earlier');
});

test('new entries and exits use full timestamps and clear monthly cache', async () => {
    const w = context();
    w.AttendanceUtils.getCurrentCalendarAbsence = async () => null;
    const db = database([
        { data: { id: 'shift', ingresso_at: new Date().toISOString() }, error: null },
        { data: { id: 'shift', ora_uscita: '02:00:00' }, error: null }
    ]);
    w.supabaseClient = db;
    const service = new w.TimbratureService();
    service.setCache('monthly_employee', { totaleOre: 1 });
    await service.timbraIngresso('employee');
    assert.equal(db.calls[0].insert.calcolo_versione, 2);
    assert.equal(db.calls[0].insert.pausa_minuti, 0);
    assert.ok(db.calls[0].insert.ingresso_at.endsWith('Z'));
    assert.equal(service.getCache().monthly_employee, undefined);
    service.getGPS = async () => null;
    await service.timbraUscita('shift');
    assert.ok(db.calls[1].update.uscita_at.endsWith('Z'));
    assert.ok(db.calls[1].filters.some(f => f[0] === 'is' && f[1] === 'ora_uscita'));
});

test('live timer uses the entry date instead of today and retains seconds', () => {
    const w = context();
    const service = new w.TimbratureService();
    const result = service.calculateLiveHours(new Date(Date.now() - 6 * 3600000 - 30000).toISOString());
    assert.equal(result.hours, 6);
    assert.equal(result.minutes, 0);
    assert.ok(result.total >= 6 + 30 / 3600 && result.total < 6.01);
    assert.throws(() => service.calculateLiveHours('20:00'), /non valida/);
});

test('manual breaks update the same shift with timestamps and conditional transition guards', async () => {
    const w = context();
    const db = database([
        { data: { id: 'shift', pausa_inizio: '12:00' } },
        { data: { id: 'shift', pausa_inizio: '12:00', pausa_fine: '12:30', pausa_minuti: 30 } },
        { error: new Error('Already completed') }
    ]);
    w.supabaseClient = db;
    const service = new w.TimbratureService();
    service.setCache('monthly_employee', { totaleOre: 1 });
    await service.timbraPausa('shift');
    assert.ok(db.calls[0].update.pausa_inizio_at.endsWith('Z'));
    assert.equal(db.calls[0].update.uscita_at, undefined);
    assert.equal(db.calls[0].insert, undefined);
    assert.deepEqual(db.calls[0].filters, [
        ['eq', 'id', 'shift'], ['is', 'ora_uscita', null],
        ['is', 'pausa_fine', null], ['is', 'pausa_inizio', null]
    ]);
    assert.equal(service.getCache().monthly_employee, undefined);
    const completed = await service.timbraPausa('shift', true);
    assert.equal(completed.pausa_minuti, 30);
    assert.ok(db.calls[1].update.pausa_fine_at.endsWith('Z'));
    assert.ok(db.calls[1].filters.some(f => f[0] === 'not' && f[1] === 'pausa_inizio'));
    await assert.rejects(service.timbraPausa('shift'), /Already completed/);
});

test('net timer stops during a break and subtracts only its actual duration, including midnight and DST', () => {
    const w = context();
    const u = w.AttendanceUtils;
    const row = {
        data: '2026-10-31', ora_ingresso: '20:00', ingresso_at: '2026-10-31T19:00Z',
        pausa_inizio: '23:45', pausa_inizio_at: '2026-10-31T22:45Z'
    };
    assert.equal(u.breakMilliseconds(row, new Date('2026-11-01T00:15Z')), 90 * 60000);
    assert.equal(u.liveAttendance([row], new Date('2026-11-01T00:15Z')).elapsed, 3.75);
    assert.equal(u.liveAttendance([row], new Date('2026-11-01T00:45Z')).elapsed, 3.75);
    const closedBreak = { ...row, pausa_fine: '00:15', pausa_fine_at: '2026-10-31T23:15Z' };
    assert.equal(u.breakMilliseconds(closedBreak), 30 * 60000);
    assert.equal(u.breakMilliseconds(closedBreak, new Date('2026-11-01T01:00Z'),
        new Date('2026-10-31T23:00Z')), 15 * 60000);
    assert.equal(u.liveAttendance([closedBreak], new Date('2026-11-01T01:00Z')).elapsed, 5.5);
    assert.equal(u.breakMilliseconds({
        ...row, pausa_inizio_at: null, pausa_fine: '00:15'
    }), 30 * 60000);
    assert.equal(u.breakMilliseconds({
        ...row, pausa_inizio_at: '2026-10-25T00:30Z', pausa_fine_at: '2026-10-25T01:30Z'
    }), 60 * 60000);
    const now = Date.now();
    const service = new w.TimbratureService();
    service.todayTimbratura = {
        pausa_inizio_at: new Date(now - 3600000).toISOString(),
        pausa_fine_at: new Date(now - 1800000).toISOString()
    };
    const time = service.calculateLiveHours(new Date(now - 6 * 3600000).toISOString());
    assert.equal(time.hours, 5);
    assert.equal(time.minutes, 30);
});

function screen(file) {
    const elements = new Map();
    const viewButtons = ['summary', 'operations', 'register'].map(attendanceView => ({
        dataset: { attendanceView },
        attributes: {},
        setAttribute(name, value) { this.attributes[name] = value; }
    }));
    const element = id => {
        if (!elements.has(id)) elements.set(id, {
            value: '', textContent: '', innerHTML: '', disabled: false, hidden: false, style: {}, dataset: {},
            open: false, showModal() { this.open = true; }, close() { this.open = false; },
            children: [], appendChild(child) { this.children.push(child); },
            classList: {
                names: new Set(),
                add(name) { this.names.add(name); },
                remove(name) { this.names.delete(name); },
                contains(name) { return this.names.has(name); },
                toggle(name, force) {
                    if (force === undefined) force = !this.names.has(name);
                    if (force) this.names.add(name);
                    else this.names.delete(name);
                    return force;
                }
            },
            setAttribute() {}, addEventListener() {}, focus() {}, querySelector() { return null; }, querySelectorAll() { return []; }
        });
        return elements.get(id);
    };
    const w = context();
    w.lucide = { createIcons() {} };
    const ctx = vm.createContext({
        window: w, lucide: w.lucide, console, Date, Intl,
        setInterval() {}, clearInterval() {}, setTimeout() {}, confirm() { return true; },
        document: {
            body: { appendChild() {} },
            addEventListener() {}, getElementById: element,
            querySelectorAll(selector) { return selector === '[data-attendance-view]' ? viewButtons : []; },
            createElement() {
                return {
                    className: '', innerHTML: '', attributes: {},
                    setAttribute(name, value) { this.attributes[name] = value; }
                };
            },
            querySelector: element
        }
    });
    const html = readFileSync(new URL(file, root), 'utf8');
    for (const match of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
        if (!/\bsrc\s*=/.test(match[1])) vm.runInContext(match[2], ctx);
    }
    return { ctx, w, element, viewButtons, run: source => vm.runInContext(source, ctx) };
}

test('print report formats rounded durations without displaying 60 minutes', () => {
    const s = screen('gestione-orari.html');
    assert.equal(s.run('_fmtOre(7.999)'), '8h');
    assert.equal(s.run('_fmtOre(8.5)'), '8h 30m');
    assert.equal(s.run('_fmtOre(0)'), '—');
});

test('admin hours workspace tabs switch between summary, operations and register', () => {
    const s = screen('gestione-orari.html');
    s.run("setAttendanceView('operations')");
    assert.equal(s.element('attendanceOperationsPanel').classList.names.has('hidden'), false);
    assert.equal(s.element('attendanceSummaryPanel').classList.names.has('hidden'), true);
    assert.equal(s.element('attendanceRegisterPanel').classList.names.has('hidden'), true);
    assert.deepEqual(s.viewButtons.map(button => button.attributes['aria-pressed']), ['false', 'true', 'false']);

    s.run("setAttendanceView('register')");
    assert.equal(s.element('attendanceOperationsPanel').classList.names.has('hidden'), true);
    assert.equal(s.element('attendanceSummaryPanel').classList.names.has('hidden'), true);
    assert.equal(s.element('attendanceRegisterPanel').classList.names.has('hidden'), false);
    assert.deepEqual(s.viewButtons.map(button => button.attributes['aria-pressed']), ['false', 'false', 'true']);
});

test('attendance proposal modal switches accessibly between pending requests and history', () => {
    const s = screen('gestione-orari.html');
    const pendingTab = s.element('attendanceProposalsPendingTab');
    const historyTab = s.element('attendanceProposalsHistoryTab');
    for (const tab of [pendingTab, historyTab]) {
        tab.attributes = {};
        tab.setAttribute = function (name, value) { this.attributes[name] = value; };
    }

    s.run("switchAttendanceProposalTab('history', false)");
    assert.equal(s.element('attendanceProposalsPendingPanel').hidden, true);
    assert.equal(s.element('attendanceProposalsHistoryPanel').hidden, false);
    assert.equal(pendingTab.attributes['aria-selected'], 'false');
    assert.equal(historyTab.attributes['aria-selected'], 'true');
    assert.equal(historyTab.tabIndex, 0);

    s.run("switchAttendanceProposalTab('pending', false)");
    assert.equal(s.element('attendanceProposalsPendingPanel').hidden, false);
    assert.equal(s.element('attendanceProposalsHistoryPanel').hidden, true);
    assert.equal(pendingTab.attributes['aria-selected'], 'true');
    assert.equal(historyTab.attributes['aria-selected'], 'false');
});

test('employee hour cards open a visual daily punch timeline', () => {
    const s = screen('gestione-orari.html');
    const employee = { id: 'employee-1', nome: 'Ada', cognome: 'Rossi', ruolo: 'dipendente' };
    const day = '2026-11-03';
    const row = {
        ...s.w.AttendanceUtils.manualInterval(day, '08:00', '17:00'),
        user_id: employee.id,
        user: employee,
        data: day,
        giorno: day,
        ore_giornaliere: 8,
        ore_lavorate: 8,
        pausa_inizio: '12:00',
        pausa_fine: '12:30',
        stato: 'approved',
        tipo: 'normale'
    };
    s.run(`allEmployees = ${JSON.stringify([employee])}; summaryTimbrature = ${JSON.stringify([row])}; renderSummary();`);

    const card = s.element('summaryCards').children[0];
    assert.match(card.innerHTML, /Ada Rossi/);
    assert.match(card.innerHTML, /Totale approvato/);
    assert.equal(card.attributes['aria-label'], 'Apri timbrature di Ada Rossi');

    s.w.supabaseClient = database([{ data: [] }, { data: [] }]);
    card.onclick();
    const detail = s.element('modalContent').innerHTML;
    assert.match(detail, /Ingresso/);
    assert.match(detail, /08:00/);
    assert.match(detail, /Inizio pausa/);
    assert.match(detail, /12:30/);
    assert.match(detail, /Uscita/);
    assert.match(detail, /17:00/);
});

test('open employee detail refreshes after an accepted change without clearing the cache', async () => {
    const s = screen('gestione-orari.html');
    const employee = { id: 'employee-1', nome: 'Ada', cognome: 'Rossi', ruolo: 'dipendente' };
    const day = '2026-11-03';
    const old = { ...s.w.AttendanceUtils.manualInterval(day, '08:00', '17:00'), user_id: employee.id,
        giorno: day, data: day, ore_giornaliere: 8, ore_lavorate: 8, stato: 'approved', tipo: 'normale' };
    const changed = { ...old, ...s.w.AttendanceUtils.manualInterval(day, '09:00', '18:00') };
    s.run(`allEmployees = ${JSON.stringify([employee])}; summaryTimbrature = ${JSON.stringify([old])}; showEmployeeModal('${employee.id}');`);
    assert.match(s.element('modalContent').innerHTML, /08:00/);
    s.w.supabaseClient = database([{ data: [] }, { data: [changed] }]);
    assert.equal(await s.run('loadData()'), true);
    assert.match(s.element('modalContent').innerHTML, /09:00/);
    assert.doesNotMatch(s.element('modalContent').innerHTML, /08:00/);
    assert.equal(s.element('modalAttendanceFreshness').classList.contains('hidden'), true);
    s.w.supabaseClient = database([{ error: new Error('offline') }]);
    assert.equal(await s.run('loadData()'), false);
    assert.match(s.element('modalAttendanceFreshness').textContent, /potrebbero non essere aggiornati/);
});

test('a slower attendance refresh cannot overwrite newer results', async () => {
    const s = screen('gestione-orari.html');
    let finishOld;
    const slow = new Promise(resolve => { finishOld = resolve; });
    const employee = { id: 'employee-1', nome: 'Ada', cognome: 'Rossi', ruolo: 'dipendente' };
    const day = '2026-11-03';
    const row = { ...s.w.AttendanceUtils.manualInterval(day, '09:00', '18:00'), user_id: employee.id,
        giorno: day, ore_giornaliere: 8, stato: 'approved', tipo: 'normale' };
    s.run(`allEmployees = ${JSON.stringify([employee])};`);
    s.w.supabaseClient = database([slow, { data: [] }, { data: [row] }]);
    const old = s.run('loadData()');
    const latest = s.run('loadData()');
    assert.equal(await latest, true);
    finishOld({ data: [] });
    assert.equal(await old, false);
    assert.equal(s.run('summaryTimbrature[0].ora_ingresso'), '09:00');
});

test('overnight detail shows the full shift duration separately from the hours allocated to the day', () => {
    const s = screen('gestione-orari.html');
    const u = s.w.AttendanceUtils;
    const employee = { id: 'employee-1', nome: 'Ada', cognome: 'Rossi', ruolo: 'dipendente' };
    const overnightPause = u.manualInterval('2026-11-17', '12:29', '13:12');
    const sameDayPause = u.manualInterval('2026-11-18', '13:04', '13:47');
    const overnightShift = {
        ...u.manualInterval('2026-11-17', '07:51', '07:39', '2026-11-18'),
        user_id: employee.id, user: employee, calcolo_versione: 2,
        pausa_inizio: '12:29', pausa_fine: '13:12',
        pausa_inizio_at: overnightPause.ingresso_at, pausa_fine_at: overnightPause.uscita_at,
        stato: 'approved', tipo: 'normale'
    };
    const overnightFirstDay = u.dailyRecord({
        ...overnightShift, giorno: '2026-11-17', ore_giornaliere: 15 + 26 / 60
    });
    const overnightContinuation = u.dailyRecord({
        ...overnightShift, giorno: '2026-11-18', ore_giornaliere: 7 + 39 / 60
    });
    const secondShift = u.dailyRecord({
        ...u.manualInterval('2026-11-18', '07:40', '17:50'),
        user_id: employee.id, user: employee, giorno: '2026-11-18',
        ore_giornaliere: 9 + 27 / 60, calcolo_versione: 2,
        pausa_inizio: '13:04', pausa_fine: '13:47',
        pausa_inizio_at: sameDayPause.ingresso_at, pausa_fine_at: sameDayPause.uscita_at,
        stato: 'approved', tipo: 'normale'
    });
    s.run(`allEmployees = ${JSON.stringify([employee])};
        summaryTimbrature = ${JSON.stringify([overnightFirstDay, overnightContinuation, secondShift])};
        showEmployeeModal('${employee.id}');`);

    const detail = s.element('modalContent').innerHTML;
    assert.match(detail, /18\/11\/26/);
    assert.match(detail, /Totale netto del giorno[\s\S]*17h 6m/);
    assert.match(detail, /07:51 \(17\/11\/26\)/);
    assert.match(detail, /12:29 \(17\/11\/26\)/);
    assert.match(detail, /13:12 \(17\/11\/26\)/);
    assert.match(detail, /07:39 \(18\/11\/26\)/);
    assert.match(detail, /Netto intero turno[\s\S]*23h 5m/);
    assert.match(detail, /Quota del 18\/11\/26[\s\S]*7h 39m/);
    assert.match(detail, /17\/11\/26[\s\S]*Quota del 17\/11\/26[\s\S]*15h 26m/);
    assert.match(detail, /07:40/);
    assert.match(detail, /17:50/);
    assert.match(detail, /9h 27m/);
});

test('comparison loads an unfiltered month and highlights missing and different punches', async () => {
    const s = screen('gestione-orari.html');
    const u = s.w.AttendanceUtils;
    const employees = [
        { id: 'one', nome: 'Ada', cognome: 'Rossi', stato: 'attivo' },
        { id: 'two', nome: 'Luca', cognome: 'Verdi', stato: 'attivo' }
    ];
    const shift = (id, userId, entry, exit) => ({
        ...u.manualInterval('2026-11-18', entry, exit),
        id, user_id: userId, giorno: '2026-11-18', ore_giornaliere: 8,
        calcolo_versione: 2, stato: 'approved', tipo: 'normale', updated_at: '2026-11-18T18:00:00Z'
    });
    const db = database([{ data: [shift('a', 'one', '08:00', '17:00'), shift('b', 'one', '18:00', '19:00'),
        shift('c', 'two', '08:15', '17:00')], error: null },
        ...Array.from({ length: 8 }, () => ({ data: null, error: null }))]);
    s.w.supabaseClient = db;
    s.element('filterStartDate').value = '2026-11-01';
    s.element('filterEmployee').value = 'one';
    s.element('filterType').value = 'ferie';
    s.element('comparisonEmployee').value = 'two';
    s.run(`allEmployees = ${JSON.stringify(employees)}`);
    await s.run("openAttendanceComparison('one', '2026-11-18')");
    assert.equal(db.calls[0].table, 'timbrature_giornaliere');
    assert.ok(!db.calls[0].filters.some(filter => ['user_id', 'tipo'].includes(filter[1])));
    const html = s.element('comparisonContent').innerHTML;
    assert.match(html, /18\/11\/26/);
    assert.match(html, /08:15/);
    assert.match(html, /Turno 2: nessuna timbratura/);
    assert.match(html, /text-orange-700/);
    assert.match(html, /openAttendanceAlignment\('2026-11-18', 'one', 'two'\)[\s\S]*?Allinea Ada Rossi → Luca Verdi[\s\S]*?Modifica: Luca Verdi/);
    assert.match(html, /openAttendanceAlignment\('2026-11-18', 'two', 'one'\)[\s\S]*?Allinea Luca Verdi → Ada Rossi[\s\S]*?Modifica: Ada Rossi/);
    assert.equal(s.run("comparisonDiffers(['08:00','08:00','08:15'], 0)"), false);
    assert.equal(s.run("comparisonDiffers(['08:00','08:00','08:15'], 2)"), true);
    assert.equal(s.run("comparisonDiffers(['08:00','08:15'], 0)"), true);

    await s.run("openAttendanceAlignment('2026-11-18', 'one', 'two')");
    assert.match(s.element('alignmentPreview').innerHTML, /CAMPIONE[\s\S]*Ada Rossi[\s\S]*DA MODIFICARE[\s\S]*Luca Verdi/);
    assert.match(s.element('alignmentPreview').innerHTML, /Da eliminare \(1\)/);
    assert.match(s.element('alignmentPreview').innerHTML, /Da creare \(2\)/);
    await s.run("openAttendanceAlignment('2026-11-18', 'two', 'one')");
    assert.match(s.element('alignmentPreview').innerHTML, /CAMPIONE[\s\S]*Luca Verdi[\s\S]*DA MODIFICARE[\s\S]*Ada Rossi/);
    assert.match(s.element('alignmentPreview').innerHTML, /Da eliminare \(2\)/);
    await s.run("openAttendanceAlignment('2026-11-18', 'one', 'two')");
    let reasonFocused = false;
    s.element('alignmentReason').focus = () => { reasonFocused = true; };
    await s.run('confirmAttendanceAlignment()');
    assert.match(s.element('alignmentError').textContent, /motivo/i);
    assert.equal(reasonFocused, true);
    assert.equal(db.calls.length, 7);
    let payload;
    s.w.supabaseClient = { from: db.from, rpc: async (name, data) => {
        assert.equal(name, 'propose_attendance_day_alignment');
        payload = data;
        return { error: new Error('Dati cambiati') };
    } };
    s.element('alignmentReason').value = 'Correzione concordata';
    await s.run('confirmAttendanceAlignment()');
    assert.equal(payload.p_source, 'one');
    assert.equal(payload.p_target, 'two');
    assert.equal(payload.p_source_snapshot.length, 2);
    assert.equal(payload.p_target_snapshot.length, 1);
    assert.match(s.element('alignmentError').textContent, /Dati cambiati/);
    assert.equal(s.element('attendanceAlignmentModal').classList.names.has('hidden'), false);
    await s.run("openAttendanceAlignment('2026-11-18', 'two', 'one')");
    s.element('alignmentReason').value = 'Correzione concordata';
    await s.run('confirmAttendanceAlignment()');
    assert.equal(payload.p_source, 'two');
    assert.equal(payload.p_target, 'one');
    assert.equal(payload.p_source_snapshot.length, 1);
    assert.equal(payload.p_target_snapshot.length, 2);
    s.run('closeAttendanceAlignment()');
    s.run('showComparisonMonth()');
    assert.match(s.element('comparisonContent').innerHTML, /18\/11\/26/);
    assert.match(s.element('comparisonContent').innerHTML, /Totale approvato del mese/);
    assert.match(s.element('comparisonContent').innerHTML, /Notturne/);
    s.element('comparisonMonth').value = '';
    await s.run('changeComparisonMonth()');
    assert.equal(s.element('openMonthlyAlignmentButton').disabled, true);
    assert.match(s.element('comparisonContent').textContent, /mese valido/);
});

test('day alignment warns explicitly when an empty sample would remove the target shifts', async () => {
    const s = screen('gestione-orari.html');
    const row = {
        ...s.w.AttendanceUtils.manualInterval('2026-11-18', '08:00', '17:00'),
        id: 'target-shift', user_id: 'two', giorno: '2026-11-18', stato: 'approved', tipo: 'normale', calcolo_versione: 2
    };
    s.w.supabaseClient = database([{ data: [row], error: null }, { data: null, error: null }, { data: null, error: null }]);
    s.element('comparisonEmployee').value = 'two';
    s.run(`allEmployees = ${JSON.stringify([
        { id: 'one', nome: 'Ada', cognome: 'Rossi', stato: 'attivo' },
        { id: 'two', nome: 'Luca', cognome: 'Verdi', stato: 'attivo' }
    ])}`);
    await s.run("openAttendanceComparison('one', '2026-11-18')");
    await s.run("openAttendanceAlignment('2026-11-18', 'one', 'two')");
    const preview = s.element('alignmentPreview').innerHTML;
    assert.match(preview, /Luca Verdi[\s\S]*saranno eliminate senza sostituzione/);
    assert.match(preview, /Da eliminare \(1\)/);
    assert.match(preview, /Da creare \(0\)/);
});

test('day realignment requires confirmation and replaces a pending proposal with its revision', async () => {
    const s = screen('gestione-orari.html');
    const row = { ...s.w.AttendanceUtils.manualInterval('2026-11-18', '08:00', '17:00'),
        id: 'target-shift', user_id: 'two', giorno: '2026-11-18', stato: 'approved', tipo: 'normale', calcolo_versione: 2 };
    const db = database([{ data: [row], error: null }, { data: { id: 'audit' }, error: null },
        { data: { id: 'old', revision: 3, source_name: 'Altro dipendente' }, error: null }]);
    s.w.supabaseClient = db;
    s.element('comparisonEmployee').value = 'two';
    s.run(`allEmployees = ${JSON.stringify([
        { id: 'one', nome: 'Ada', cognome: 'Rossi', stato: 'attivo' },
        { id: 'two', nome: 'Luca', cognome: 'Verdi', stato: 'attivo' }
    ])}`);
    await s.run("openAttendanceComparison('one', '2026-11-18')");
    await s.run("openAttendanceAlignment('2026-11-18', 'one', 'two')");
    assert.match(s.element('alignmentContext').innerHTML, /già stato allineato[\s\S]*proposta di allineamento ancora aperta[\s\S]*annullata e sostituita/);
    s.element('alignmentReason').value = 'Nuova verifica';
    await s.run('confirmAttendanceAlignment()');
    assert.match(s.element('alignmentError').textContent, /Conferma esplicitamente/);
    let payload;
    s.w.supabaseClient.rpc = async (name, params) => {
        assert.equal(name, 'replace_attendance_day_alignment');
        payload = params;
        return { error: new Error('test arresto') };
    };
    s.element('alignmentRepeatConfirm').checked = true;
    await s.run('confirmAttendanceAlignment()');
    assert.equal(payload.p_existing, 'old');
    assert.equal(payload.p_existing_revision, 3);
    assert.equal(payload.p_target_snapshot[0].id, 'target-shift');
});

test('day alignment refuses submission when previous proposal verification fails', async () => {
    const s = screen('gestione-orari.html');
    s.w.supabaseClient = database([{ data: [], error: null }, { error: new Error('offline') }, { data: null, error: null }]);
    s.element('comparisonEmployee').value = 'two';
    s.run(`allEmployees = ${JSON.stringify([
        { id: 'one', nome: 'Ada', cognome: 'Rossi' }, { id: 'two', nome: 'Luca', cognome: 'Verdi' }
    ])}`);
    await s.run("openAttendanceComparison('one', '2026-11-18')");
    await s.run("openAttendanceAlignment('2026-11-18', 'one', 'two')");
    assert.equal(s.element('alignmentConfirm').disabled, true);
    assert.match(s.element('alignmentContext').textContent, /offline/);
    await s.run('confirmAttendanceAlignment()');
    assert.equal(s.w.supabaseClient.calls.some(call => call.rpc), false);
});

test('previously accepted day alignment requires confirmation even without a pending proposal', async () => {
    const s = screen('gestione-orari.html');
    s.w.supabaseClient = database([{ data: [], error: null }, { data: { id: 'audit' }, error: null }, { data: null, error: null }]);
    s.element('comparisonEmployee').value = 'two';
    s.run(`allEmployees = ${JSON.stringify([
        { id: 'one', nome: 'Ada', cognome: 'Rossi' }, { id: 'two', nome: 'Luca', cognome: 'Verdi' }
    ])}`);
    await s.run("openAttendanceComparison('one', '2026-11-18')");
    await s.run("openAttendanceAlignment('2026-11-18', 'one', 'two')");
    assert.match(s.element('alignmentContext').innerHTML, /già stato allineato/);
    s.element('alignmentReason').value = 'Verifica';
    await s.run('confirmAttendanceAlignment()');
    assert.match(s.element('alignmentError').textContent, /Conferma esplicitamente/);
    assert.equal(s.w.supabaseClient.calls.some(call => call.rpc), false);
});

test('automatic workspace refresh preserves an open comparison and its drafts', async () => {
    const s = screen('gestione-orari.html');
    s.run(`attendanceComparison = { employeeId: 'one', rows: [{ id: 'draft' }] };
        loadData = async () => true;
        loadLiveStatus = async () => {};
        loadAttendanceComparison = async () => { attendanceComparison.rows = []; };`);
    await s.run('refreshAttendanceWorkspace()');
    assert.equal(s.run('attendanceComparison.rows[0].id'), 'draft');
});

test('monthly alignment submits only selected employees and preserves other drafts', async () => {
    const s = screen('gestione-orari.html');
    vm.runInContext(readFileSync(new URL('attendance-month-alignment.js', root), 'utf8'), s.ctx);
    const u = s.w.AttendanceUtils;
    const employees = [
        { id: 'one', nome: 'Ada', cognome: 'Rossi', stato: 'attivo' },
        { id: 'two', nome: 'Luca', cognome: 'Verdi', stato: 'attivo' },
        { id: 'three', nome: 'Mia', cognome: 'Bianchi', stato: 'attivo' }
    ];
    const shift = (id, userId, day, entry, exit, updated = '2026-11-18T18:00:00Z') => u.dailyRecord({
        ...u.manualInterval(day, entry, exit), id, user_id: userId, giorno: day,
        ore_giornaliere: 1, calcolo_versione: 2, stato: 'approved', tipo: 'normale', updated_at: updated
    });
    const rows = [
        shift('source', 'one', '2026-11-18', '08:00', '17:00'),
        shift('luca', 'two', '2026-11-18', '08:15', '17:15'),
        shift('mia', 'three', '2026-11-18', '08:30', '17:30'),
        shift('source-next', 'one', '2026-11-19', '08:00', '17:00'),
        shift('luca-next', 'two', '2026-11-19', '08:15', '17:15')
    ];
    s.run(`allEmployees = ${JSON.stringify(employees)};
        attendanceComparison = { employeeId: 'one', month: '2026-11', rows: ${JSON.stringify(rows)} };`);
    s.w.openMonthlyAlignment();
    s.w.monthlyAlignmentTarget('two', true);
    s.w.monthlyAlignmentTarget('three', true);
    s.w.openMonthlyAlignmentDay('2026-11-18');
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /Chi vuoi controllare\?/);
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /Luca Verdi[\s\S]*Da verificare/);
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /Mia Bianchi[\s\S]*Da verificare/);
    s.w.monthlyAlignmentChooseTarget('two');
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /ATTUALE · Luca Verdi[\s\S]*08:15[\s\S]*DOPO · Luca Verdi[\s\S]*08:00/);
    assert.doesNotMatch(s.element('monthlyAlignmentDayContent').innerHTML, /Mia Bianchi/);
    s.w.monthlyAlignmentPrepare();
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /Luca Verdi[\s\S]*Proposta pronta · non salvata/);
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /Mia Bianchi[\s\S]*Da verificare/);
    s.w.monthlyAlignmentChooseTarget('three');
    s.w.monthlyAlignmentPrepare();
    s.w.closeMonthlyAlignmentDay();
    s.w.previewMonthlyAlignment();
    assert.match(s.element('monthlyAlignmentPreview').innerHTML, /Ada Rossi → Luca Verdi/);
    assert.match(s.element('monthlyAlignmentPreview').innerHTML, /Ada Rossi → Mia Bianchi/);
    assert.doesNotMatch(s.element('monthlyAlignmentPreview').innerHTML, /Attuale:<\/strong> 19\/11\/26 08:15/);
    s.w.monthlyAlignmentSaveTarget('three', false);
    let calls = 0, payload;
    s.w.supabaseClient = { rpc: async (method, body) => {
        assert.equal(method, 'propose_attendance_month_alignment');
        payload = body;
        calls++;
        return { data: { proposals: 1, source_proposal: null }, error: null };
    } };
    s.ctx.freshRows = rows;
    s.run(`loadDailyRecords = async () => freshRows; loadData = async () => {}; loadLiveStatus = async () => {};
        renderAttendanceComparison = () => {}; showNotification = () => {};`);
    s.element('monthlyAlignmentReason').value = 'Correzione concordata';
    await s.w.saveMonthlyAlignment();
    assert.equal(calls, 1);
    assert.deepEqual(Array.from(payload.p_targets), ['two']);
    assert.deepEqual(Array.from(payload.p_assignments, item => item.target_row_id), ['luca']);
    assert.ok(!payload.p_expected.some(item => item.user_id === 'three'));
    s.w.openMonthlyAlignmentDay('2026-11-18');
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /Luca Verdi[\s\S]*Da verificare/);
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /Mia Bianchi[\s\S]*Proposta pronta · non salvata/);
    s.w.closeMonthlyAlignmentDay();
    s.w.previewMonthlyAlignment();
    assert.match(s.element('monthlyAlignmentPreview').innerHTML, /Ada Rossi → Mia Bianchi/);
    assert.doesNotMatch(s.element('monthlyAlignmentPreview').innerHTML, /Ada Rossi → Luca Verdi/);
    s.w.discardMonthlyAlignment();
    assert.equal(s.element('monthlyAlignmentDiscardDialog').open, true);
    assert.equal(s.element('monthlyAlignmentModal').classList.names.has('hidden'), false);
    s.element('monthlyAlignmentDiscardDialog').close();
    s.w.confirmMonthlyAlignmentDiscard();
    assert.equal(s.element('monthlyAlignmentModal').classList.names.has('hidden'), false);
    s.w.previewMonthlyAlignment();
    assert.match(s.element('monthlyAlignmentPreview').innerHTML, /Ada Rossi → Mia Bianchi/);
    s.w.discardMonthlyAlignment();
    s.w.confirmMonthlyAlignmentDiscard();
    assert.equal(s.element('monthlyAlignmentDiscardDialog').open, false);
    assert.equal(s.element('monthlyAlignmentModal').classList.names.has('hidden'), true);
    assert.equal(calls, 1);
});

test('closing a monthly alignment without changes does not ask to discard', () => {
    const s = screen('gestione-orari.html');
    vm.runInContext(readFileSync(new URL('attendance-month-alignment.js', root), 'utf8'), s.ctx);
    s.run("allEmployees = []; attendanceComparison = { employeeId: '', month: '2026-11', rows: [] }");
    s.w.openMonthlyAlignment();
    s.w.closeMonthlyAlignment();
    assert.equal(s.element('monthlyAlignmentDiscardDialog').open, false);
    assert.equal(s.element('monthlyAlignmentModal').classList.names.has('hidden'), true);
});

test('monthly day card selection is sent to the proposal endpoint', async () => {
    const s = screen('gestione-orari.html');
    vm.runInContext(readFileSync(new URL('attendance-month-alignment.js', root), 'utf8'), s.ctx);
    const u = s.w.AttendanceUtils;
    const employees = [
        { id: 'one', nome: 'Ada', cognome: 'Rossi', stato: 'attivo' },
        { id: 'two', nome: 'Luca', cognome: 'Verdi', stato: 'attivo' }
    ];
    const shift = (id, userId, entry, exit) => u.dailyRecord({
        ...u.manualInterval('2026-11-18', entry, exit), id, user_id: userId, giorno: '2026-11-18',
        calcolo_versione: 2, stato: 'approved', tipo: 'normale', updated_at: '2026-11-18T18:00:00Z'
    });
    const rows = [shift('source', 'one', '08:00', '17:00'),
        shift('early', 'two', '06:00', '07:00'), shift('late', 'two', '20:00', '21:00')];
    s.run(`allEmployees = ${JSON.stringify(employees)};
        attendanceComparison = { employeeId: 'one', month: '2026-11', rows: ${JSON.stringify(rows)} };`);
    s.w.openMonthlyAlignment();
    s.w.monthlyAlignmentTarget('two', true);
    s.w.openMonthlyAlignmentDay('2026-11-18');
    s.w.monthlyAlignmentChooseTarget('two');
    s.w.monthlyAlignmentMap('source', 'two', 'late');
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /value="late" checked/);
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /ATTUALE · Luca Verdi[\s\S]*20:00/);
    s.w.monthlyAlignmentReview('2026-11-18', true);
    s.w.monthlyAlignmentPrepare();
    s.w.closeMonthlyAlignmentDay();
    s.w.previewMonthlyAlignment();
    assert.match(s.element('monthlyAlignmentPreview').innerHTML, /Attuale:<\/strong> 18\/11\/26 20:00/);
    assert.match(s.element('monthlyAlignmentPreview').innerHTML, /Luca Verdi · 18\/11\/26 06:00/);
    let payload;
    s.w.supabaseClient = { rpc: async (method, body) => {
        assert.equal(method, 'propose_attendance_month_alignment');
        payload = body;
        return { error: new Error('Dati cambiati') };
    } };
    s.element('monthlyAlignmentReason').value = 'Correzione concordata';
    await s.w.saveMonthlyAlignment();
    assert.equal(payload.p_assignments.length, 1);
    assert.equal(payload.p_assignments[0].target_row_id, 'late');
    assert.match(s.element('monthlyAlignmentConfirmError').textContent, /Dati cambiati/);
});

test('a missing sample shift is sent for approval with its selected recipient', async () => {
    const s = screen('gestione-orari.html');
    s.ctx.crypto = { randomUUID: () => 'draft-1' };
    vm.runInContext(readFileSync(new URL('attendance-month-alignment.js', root), 'utf8'), s.ctx);
    const u = s.w.AttendanceUtils;
    const employees = [
        { id: 'one', nome: 'Ada', cognome: 'Rossi', stato: 'attivo' },
        { id: 'two', nome: 'Luca', cognome: 'Verdi', stato: 'attivo' },
        { id: 'three', nome: 'Mia', cognome: 'Bianchi', stato: 'attivo' }
    ];
    const rows = ['two', 'three'].map(user => u.dailyRecord({
        ...u.manualInterval('2026-11-19', '08:15', '17:15'), id: `row-${user}`, user_id: user,
        giorno: '2026-11-19', calcolo_versione: 2, stato: 'approved', tipo: 'normale', updated_at: '2026-11-19T18:00:00Z'
    }));
    s.run(`allEmployees = ${JSON.stringify(employees)};
        attendanceComparison = { employeeId: 'one', month: '2026-11', rows: ${JSON.stringify(rows)} };`);
    s.w.openMonthlyAlignment();
    s.w.monthlyAlignmentTarget('two', true);
    s.w.monthlyAlignmentTarget('three', true);
    s.w.openMonthlyAlignmentDay('2026-11-19');
    s.w.monthlyAlignmentChooseTarget('two');
    s.w.monthlyAlignmentAddDraft('2026-11-19');
    assert.match(s.element('monthlyAlignmentDayError').textContent, /Inserisci ingresso e uscita/);
    s.element('monthlyEntry-2026-11-19').value = '08:00';
    s.element('monthlyExit-2026-11-19').value = '17:00';
    s.element('monthlyExitDay-2026-11-19').value = '2026-11-19';
    s.w.monthlyAlignmentAddDraft('2026-11-19');
    s.w.monthlyAlignmentPrepare();
    s.w.closeMonthlyAlignmentDay();
    s.w.previewMonthlyAlignment();
    let payload;
    s.w.supabaseClient = { rpc: async (method, body) => {
        assert.equal(method, 'propose_attendance_month_alignment');
        payload = body;
        return { data: { proposals: 2, source_proposal: 'source-proposal' }, error: null };
    } };
    s.run('showNotification = () => {}');
    s.element('monthlyAlignmentReason').value = 'Correzione concordata';
    await s.w.saveMonthlyAlignment();
    assert.deepEqual(Array.from(payload.p_targets), ['two']);
    assert.equal(payload.p_new_sources.length, 1);
    assert.equal(payload.p_new_sources[0].id, 'draft-1');
    assert.deepEqual(Array.from(payload.p_assignments, item => item.target_row_id), ['row-two']);
    assert.match(s.element('monthlyAlignmentError').textContent, /accettati dal campione/);
    s.w.previewMonthlyAlignment();
    assert.match(s.element('monthlyAlignmentError').textContent, /chiudi e riapri/i);
});

test('already aligned requires every shift to match, including subsecond timestamps', () => {
    const s = screen('gestione-orari.html');
    vm.runInContext(readFileSync(new URL('attendance-month-alignment.js', root), 'utf8'), s.ctx);
    const u = s.w.AttendanceUtils;
    const employees = [
        { id: 'one', nome: 'Ada', cognome: 'Rossi', stato: 'attivo' },
        { id: 'two', nome: 'Luca', cognome: 'Verdi', stato: 'attivo' },
        { id: 'three', nome: 'Mia', cognome: 'Bianchi', stato: 'attivo' }
    ];
    const shift = (id, userId, entry, exit) => u.dailyRecord({
        ...u.manualInterval('2026-11-18', entry, exit), id, user_id: userId, giorno: '2026-11-18',
        calcolo_versione: 2, stato: 'approved', tipo: 'normale'
    });
    const source = shift('source', 'one', '08:00', '17:00');
    const luca = shift('luca', 'two', '08:00', '17:00');
    luca.tipo = 'straordinario';
    const mia = shift('mia', 'three', '08:00', '17:00');
    mia.ingresso_at = mia.ingresso_at.replace('.000Z', '.000001Z');
    const rows = [source, luca, mia];
    s.run(`allEmployees = ${JSON.stringify(employees)};
        attendanceComparison = { employeeId: 'one', month: '2026-11', rows: ${JSON.stringify(rows)} };`);
    s.w.openMonthlyAlignment();
    s.w.monthlyAlignmentTarget('two', true);
    s.w.monthlyAlignmentTarget('three', true);
    s.w.openMonthlyAlignmentDay('2026-11-18');
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /Luca Verdi[\s\S]*Già allineato/);
    assert.match(s.element('monthlyAlignmentDayContent').innerHTML, /Mia Bianchi[\s\S]*Da verificare/);
    s.w.monthlyAlignmentChooseTarget('two');
    s.w.monthlyAlignmentPrepare();
    s.w.closeMonthlyAlignmentDay();
    s.w.previewMonthlyAlignment();
    assert.match(s.element('monthlyAlignmentError').textContent, /Non ci sono proposte confermate/);
});

test('monthly submission blocks remaining drafts when their data changed during refresh', async () => {
    const s = screen('gestione-orari.html');
    vm.runInContext(readFileSync(new URL('attendance-month-alignment.js', root), 'utf8'), s.ctx);
    const u = s.w.AttendanceUtils;
    const employees = ['one', 'two', 'three'].map(id => ({ id, nome: id, cognome: 'Test', stato: 'attivo' }));
    const rows = employees.map((employee, index) => u.dailyRecord({
        ...u.manualInterval('2026-11-18', index ? '08:15' : '08:00', '17:00'),
        id: `row-${employee.id}`, user_id: employee.id, giorno: '2026-11-18',
        calcolo_versione: 2, stato: 'approved', tipo: 'normale', updated_at: '2026-11-18T18:00:00Z'
    }));
    s.run(`allEmployees = ${JSON.stringify(employees)};
        attendanceComparison = { employeeId: 'one', month: '2026-11', rows: ${JSON.stringify(rows)} };`);
    s.w.openMonthlyAlignment();
    s.w.monthlyAlignmentTarget('two', true);
    s.w.monthlyAlignmentTarget('three', true);
    s.w.openMonthlyAlignmentDay('2026-11-18');
    s.w.monthlyAlignmentChooseTarget('two');
    s.w.monthlyAlignmentPrepare();
    s.w.monthlyAlignmentChooseTarget('three');
    s.w.monthlyAlignmentPrepare();
    s.w.closeMonthlyAlignmentDay();
    s.w.previewMonthlyAlignment();
    s.w.monthlyAlignmentSaveTarget('three', false);
    let calls = 0;
    s.w.supabaseClient = { rpc: async method => {
        assert.equal(method, 'propose_attendance_month_alignment');
        calls++;
        return { data: { proposals: 1, source_proposal: null } };
    } };
    s.ctx.freshRows = rows.map(row => row.user_id === 'three' ? { ...row, updated_at: '2026-11-19T10:00:00Z' } : row);
    s.run('loadDailyRecords = async () => freshRows; showNotification = () => {};');
    s.element('monthlyAlignmentReason').value = 'Correzione concordata';
    await s.w.saveMonthlyAlignment();
    assert.match(s.element('monthlyAlignmentError').textContent, /Proposte inviate[\s\S]*altri destinatari sono cambiate/);
    s.w.previewMonthlyAlignment();
    assert.match(s.element('monthlyAlignmentError').textContent, /chiudi e riapri/i);
    assert.equal(calls, 1);
});

test('monthly alignment proposes an overnight shift only once and rejects excluded continuations', () => {
    const s = screen('gestione-orari.html');
    vm.runInContext(readFileSync(new URL('attendance-month-alignment.js', root), 'utf8'), s.ctx);
    const u = s.w.AttendanceUtils;
    const employees = [
        { id: 'one', nome: 'Ada', cognome: 'Rossi', stato: 'attivo' },
        { id: 'two', nome: 'Luca', cognome: 'Verdi', stato: 'attivo' }
    ];
    const rows = ['one', 'two'].flatMap((userId, index) => {
        const row = { ...u.manualInterval('2026-11-18', index ? '22:15' : '22:00', index ? '06:15' : '06:00'),
            id: `shift-${index}`, user_id: userId, calcolo_versione: 2, stato: 'approved', tipo: 'normale' };
        return [
            u.dailyRecord({ ...row, giorno: '2026-11-18', ore_giornaliere: 2 }),
            u.dailyRecord({ ...row, giorno: '2026-11-19', ore_giornaliere: 6 })
        ];
    });
    s.run(`allEmployees = ${JSON.stringify(employees)};
        attendanceComparison = { employeeId: 'one', month: '2026-11', rows: ${JSON.stringify(rows)} };`);
    s.w.openMonthlyAlignment();
    s.w.monthlyAlignmentTarget('two', true);
    s.w.openMonthlyAlignmentDay('2026-11-19');
    s.w.monthlyAlignmentExclude('2026-11-19', true);
    s.w.openMonthlyAlignmentDay('2026-11-18');
    s.w.monthlyAlignmentChooseTarget('two');
    s.w.monthlyAlignmentPrepare();
    assert.match(s.element('monthlyAlignmentDayError').textContent, /attraversa una giornata esclusa/);
    s.w.openMonthlyAlignmentDay('2026-11-19');
    s.w.monthlyAlignmentExclude('2026-11-19', false);
    s.w.openMonthlyAlignmentDay('2026-11-18');
    s.w.monthlyAlignmentChooseTarget('two');
    s.w.monthlyAlignmentPrepare();
    s.w.closeMonthlyAlignmentDay();
    s.w.previewMonthlyAlignment();
    assert.equal((s.element('monthlyAlignmentPreview').innerHTML.match(/Attuale:<\/strong> 18\/11\/26/g) || []).length, 1);
});

test('monthly report allocates corrected overnight shifts by day without rejected duplicates', () => {
    const s = screen('gestione-orari.html');
    const u = s.w.AttendanceUtils;
    const user = { nome: 'Test', cognome: 'User', ruolo: 'dipendente' };
    const first = { ...u.manualInterval('2026-10-26', '07:46', '00:50'), calcolo_versione: 2,
        pausa_inizio: '12:43', pausa_fine: '13:16', user_id: 'employee',
        user, stato: 'approved', tipo: 'normale' };
    const second = { ...u.manualInterval('2026-10-28', '15:17:20.239', '07:17:46.223185'),
        calcolo_versione: 2, user_id: 'employee', user, stato: 'approved', tipo: 'normale' };
    const rows = [
        u.dailyRecord({ ...first, giorno: '2026-10-26', ore_giornaliere: 15 + 41 / 60 }),
        u.dailyRecord({ ...first, giorno: '2026-10-27', ore_giornaliere: 50 / 60 }),
        u.dailyRecord({ ...second, giorno: '2026-10-28', ore_giornaliere: 8.7110447222 }),
        u.dailyRecord({ ...second, giorno: '2026-10-29', ore_giornaliere: 7.2961731069 }),
        u.dailyRecord({ ...second, giorno: '2026-10-28', ore_giornaliere: 5, stato: 'rejected' })
    ];
    const html = s.run(`buildResocontoMensile(${JSON.stringify(rows)}, '2026-10-01', '2026-10-31')`);
    for (const value of ['15h 41m', '50m', '8h 43m', '7h 18m', '32h 31m']) {
        assert.ok(html.includes(value), `Missing ${value}`);
    }
    assert.doesNotMatch(html, /15:17:20/);
});

test('employee screen closes the previous-day shift and immediately offers re-entry', async () => {
    const s = screen('orari-dipendente.html');
    const start = new Date(Date.now() - 6 * 3600000).toISOString();
    let active = { id: 'night', data: '2026-10-27', ora_ingresso: '20:00:00', ingresso_at: start };
    let stops = 0;
    s.w.timbratureService = {
        todayHours: 2,
        loadTodayTimbratura: async () => active,
        startLiveTimer: value => assert.equal(value, start),
        stopLiveTimer() { stops++; }
    };
    s.run("currentUser = { id: 'employee' }");
    await s.run('loadTodayTimbratura()');
    assert.equal(s.element('timbraBtnText').textContent, 'Timbra Uscita');
    assert.equal(s.element('timbraBtn').disabled, false);
    active = null;
    await s.run('loadTodayTimbratura()');
    assert.equal(s.element('timbraBtnText').textContent, 'Timbra Ingresso');
    assert.equal(s.element('timbraBtn').disabled, false);
    assert.equal(s.element('todayOre').textContent, '2h 0m');
    assert.equal(stops, 1);
});

test('office screen allows another entry after a closed interval and finds night shift', () => {
    const s = screen('timbratura-ufficio.html');
    s.run("timbratureOggi = [{ora_ingresso:'20:00', ora_uscita:'02:00'}]; aggiornaBottoni()");
    assert.equal(s.element('btnIngresso').disabled, false);
    assert.equal(s.element('btnPausa').hidden, true);
    s.run("timbratureOggi.push({data:'2026-10-27', ora_ingresso:'20:00', ora_uscita:null}); aggiornaBottoni()");
    assert.equal(s.element('btnIngresso').disabled, true);
    assert.equal(s.element('btnUscita').disabled, false);
});

test('office shows start/resume break, blocks exit during break, then hides a second start', async () => {
    const s = screen('timbratura-ufficio.html');
    s.run("currentUser = {id:'employee'}; timbratureOggi = [{id:'shift',ora_ingresso:'08:00'}]; aggiornaBottoni()");
    assert.equal(s.element('btnPausa').hidden, false);
    assert.equal(s.element('btnPausa').disabled, false);
    s.run("timbratureOggi[0].pausa_inizio = '12:00'; aggiornaBottoni()");
    assert.equal(s.element('btnPausa').hidden, false);
    assert.equal(s.element('btnUscita').disabled, true);
    const db = database([]);
    s.ctx.supabase = db;
    await s.run("eseguiTimbrata('uscita')");
    assert.equal(db.calls.length, 0);
    s.run("timbratureOggi[0].pausa_fine = '12:30'; aggiornaBottoni()");
    assert.equal(s.element('btnPausa').hidden, true);
    assert.equal(s.element('btnUscita').disabled, false);
});

test('employee starts and ends a break through the shared service, without clocking out', async () => {
    const s = screen('orari-dipendente.html');
    let active = {
        id: 'shift', data: '2026-11-03', ora_ingresso: '08:00',
        ingresso_at: new Date(Date.now() - 3 * 3600000).toISOString()
    };
    const calls = [];
    s.w.timbratureService = {
        openShifts: [active], todayHours: 0,
        startLiveTimer() {}, stopLiveTimer() {},
        async timbraPausa(id, fine = false) {
            calls.push([id, fine]);
            active = { ...active, pausa_inizio: '12:00', ...(fine ? { pausa_fine: '12:30', pausa_minuti: 30 } : {}) };
            return active;
        },
        loadTodayTimbratura: async () => active
    };
    s.run("currentUser = {id:'employee'}");
    await s.run('loadTodayTimbratura()');
    await s.run('handlePausaInizio()');
    assert.equal(s.element('pausaInizioTime').textContent, '12:00');
    await s.run('handlePausaFine()');
    assert.deepEqual(calls, [['shift', false], ['shift', true]]);
    assert.equal(s.element('todayPausa').textContent, '30 min');
    assert.equal(active.ora_uscita, undefined);
});

test('employee daily total deducts only the part of the break inside the current day', () => {
    const s = screen('orari-dipendente.html');
    const instant = Date.parse('2026-11-01T01:00:00Z');
    s.ctx.Date = class extends Date {
        constructor(value = instant) { super(value); }
        static now() { return instant; }
    };
    const dateKey = s.w.AttendanceUtils.dateKey;
    s.w.AttendanceUtils.dateKey = value => dateKey(value ?? new Date(instant));
    s.w.timbratureService = {
        todayHours: 1,
        startLiveTimer(start, callback) { callback({ hours: 5, minutes: 30, seconds: 0 }); },
        checkOvertimeAlert() {}
    };
    s.run(`todayTimbratura = {
        data:'2026-10-31', ora_ingresso:'20:00', ingresso_at:'2026-10-31T19:00:00Z',
        pausa_inizio:'23:45', pausa_fine:'00:15', pausa_minuti:30,
        pausa_inizio_at:'2026-10-31T22:45:00Z', pausa_fine_at:'2026-10-31T23:15:00Z'
    }; updateTodayUI()`);
    assert.equal(s.element('todayOre').textContent, '2h 45m');
    assert.equal(s.element('oreLavorate').textContent, '5:30:00');
    assert.equal(s.element('todayPausa').textContent, '30 min');
});

test('actual admin live cards flag stale multiple openings instead of thousands of working hours', async () => {
    const s = screen('gestione-orari.html');
    const employees = [
        { id: 'legacy', nome: 'Test', cognome: 'Legacy', ruolo: 'dipendente' },
        { id: 'active', nome: 'Test', cognome: 'Active', ruolo: 'tecnico' }
    ];
    const now = new Date();
    const start = new Date(now.getTime() - 2 * 3600000);
    const u = s.w.AttendanceUtils;
    s.w.supabaseClient = database([
        { data: employees },
        { data: [
            { user_id: 'legacy', id: 'latest', data: '2026-10-21', ora_ingresso: '08:00', ingresso_at: '2026-10-21T06:00:00Z' },
            { user_id: 'legacy', id: 'oldest', data: '2026-08-31', ora_ingresso: '07:44', ingresso_at: '2026-08-31T05:44:00Z' },
            { user_id: 'active', data: u.dateKey(start), ora_ingresso: u.clock(start), ingresso_at: start.toISOString() }
        ] },
        { data: [] }
    ]);
    await s.run('loadLiveStatus()');
    const [legacy, active] = s.element('liveStatusGrid').children;
    assert.ok(legacy.innerHTML.includes('Turno aperto da verificare'));
    assert.ok(legacy.innerHTML.includes('2026-10-21'));
    assert.ok(legacy.innerHTML.includes('2 turni aperti'));
    assert.ok(!legacy.innerHTML.includes('Al lavoro'));
    assert.ok(!legacy.innerHTML.includes('1383'));
    assert.ok(active.innerHTML.includes('Al lavoro'));
    assert.ok(active.innerHTML.includes('Da 2h 0m'));
});

test('admin live query failures clear stale cards and display an explicit error', async () => {
    const s = screen('gestione-orari.html');
    s.w.supabaseClient = database([{ error: new Error('network unavailable') }]);
    s.run("notifications = []; showNotification = (message) => notifications.push(message)");
    await s.run('loadLiveStatus()');
    assert.ok(s.element('liveStatusGrid').innerHTML.includes('Stato live non disponibile'));
    assert.ok(s.run("notifications[0].includes('network unavailable')"));
});

test('admin live cards and details prioritize calendar absence over missing or stale attendance', async () => {
    const s = screen('gestione-orari.html');
    const today = s.w.AttendanceUtils.dateKey();
    const employees = [
        { id: 'absent', nome: 'Test', cognome: 'Assente', ruolo: 'tecnico' },
        { id: 'other', nome: 'Test', cognome: 'Altro', ruolo: 'dipendente' }
    ];
    const absence = { data_inizio: today, data_fine: today, user_ids: ['absent'], motivo: 'Mutua' };
    for (const attendance of [[], [{
        user_id: 'absent', data: '2026-10-01', ora_ingresso: '08:00', ingresso_at: '2026-10-01T06:00:00Z'
    }]]) {
        s.element('liveStatusGrid').children.length = 0;
        const db = database([{ data: employees }, { data: attendance }, { data: [absence] }]);
        s.w.supabaseClient = db;
        await s.run('loadLiveStatus()');
        const [absent, other] = s.element('liveStatusGrid').children;
        assert.match(absent.innerHTML, /Mutua/);
        assert.match(absent.innerHTML, /Da calendario/);
        assert.doesNotMatch(absent.innerHTML, /Fuori sede|Al lavoro/);
        assert.match(other.innerHTML, /Fuori sede/);
        await absent.onclick();
        assert.match(s.element('dayModalContent').innerHTML, /Mutua/);
        assert.equal(db.calls.filter(call => call.table === 'giorni_bloccati').length, 1);
        assert.ok(!db.calls.some(call => call.update || call.insert));
    }
});

test('admin does not present absence lookup failure as outside the office', async () => {
    const s = screen('gestione-orari.html');
    s.w.supabaseClient = database([
        { data: [{ id: 'employee' }] }, { data: [] }, { error: new Error('Calendario non disponibile') }
    ]);
    await s.run('loadLiveStatus()');
    assert.match(s.element('liveStatusGrid').innerHTML, /Stato live non disponibile/);
});

test('office loads calendar absence and disables entry without creating a fake attendance', async () => {
    const s = screen('timbratura-ufficio.html');
    const day = s.w.AttendanceUtils.dateKey();
    const db = database([
        { data: [{ data_inizio: day, data_fine: day, user_ids: ['employee'], motivo: 'Malattia' }] },
        { data: [] }
    ]);
    s.ctx.supabase = db;
    s.run("currentUser = {id:'employee'}");
    await s.run('refreshOfficeAttendance()');
    assert.equal(s.element('statoLabel').textContent, 'Mutua');
    assert.equal(s.element('btnIngresso').disabled, true);
    assert.equal(s.element('calendarAbsenceNotice').hidden, false);
    assert.match(s.element('calendarAbsenceNotice').textContent, /Timbratura non richiesta/);
    assert.equal(db.calls.length, 2);
    assert.ok(!db.calls.some(call => call.insert || call.update));
});

test('office rechecks the calendar immediately before entry and refuses newly added absence', async () => {
    const s = screen('timbratura-ufficio.html');
    const day = s.w.AttendanceUtils.dateKey();
    const db = database([{ data: [{ data_inizio: day, data_fine: day, user_ids: [], motivo: 'Ferie' }] }]);
    s.ctx.supabase = db;
    s.run("currentUser = {id:'employee'}");
    await s.run("eseguiTimbrata('ingresso')");
    assert.equal(db.calls.length, 1);
    assert.equal(s.element('btnIngresso').disabled, true);
    assert.match(s.element('toast').textContent, /Ferie/);
});

test('office calendar failure disables actions and recovery clears the error', async () => {
    const s = screen('timbratura-ufficio.html');
    s.ctx.supabase = database([
        { error: new Error('Calendario non disponibile') }, { data: [] }, { data: [] }
    ]);
    s.run("currentUser = {id:'employee'}");
    await s.run('refreshOfficeAttendance()');
    assert.equal(s.element('btnIngresso').disabled, true);
    assert.match(s.element('calendarAbsenceNotice').textContent, /Calendario non disponibile/);
    await s.run('refreshOfficeAttendance()');
    assert.equal(s.element('btnIngresso').disabled, false);
    assert.equal(s.element('calendarAbsenceNotice').hidden, true);
});

test('office absence keeps closing an existing shift available but does not permit a new break', () => {
    const s = screen('timbratura-ufficio.html');
    s.run(`calendarAbsence = {tipo:'Mutua',data_fine:'2026-11-30'};
        timbratureOggi = [{id:'shift',ora_ingresso:'08:00'}]; aggiornaBottoni()`);
    assert.equal(s.element('btnIngresso').disabled, true);
    assert.equal(s.element('btnPausa').disabled, true);
    assert.equal(s.element('btnUscita').disabled, false);
    s.run("timbratureOggi[0].pausa_inizio = '12:00'; aggiornaBottoni()");
    assert.equal(s.element('btnPausa').disabled, false);
    assert.equal(s.element('btnUscita').disabled, true);
});

test('office notification launcher has an explicit toolbar host instead of a body flex sibling', () => {
    const html = readFileSync(new URL('timbratura-ufficio.html', root), 'utf8');
    assert.match(html, /class="office-toolbar-actions"[\s\S]*?data-zg-notifications-host="desktop"/);
    assert.doesNotMatch(html, /<body class="flex/);
    assert.match(html, /grid-template-columns: 1fr/);
});

test('admin live detail uses the actual entry date and never calls stale elapsed time worked hours', async () => {
    const s = screen('gestione-orari.html');
    await s.run(`showEmployeeDayDetails(
        {nome:'Test',cognome:'Legacy',ruolo:'dipendente'},
        {data:'2026-10-21',ora_ingresso:'08:00',ingresso_at:'2026-10-21T06:00:00Z',tipo:'normale'}
    )`);
    const html = s.element('dayModalContent').innerHTML;
    assert.ok(html.includes('21/10/2026'));
    assert.ok(html.includes('Turno aperto da verificare'));
    assert.ok(html.includes('Il tempo trascorso non conferma le ore lavorate'));
    assert.ok(!html.includes('In corso...'));
    assert.ok(!html.includes('Al lavoro'));
});

test('employee can select an existing open interval without modifying any shifts', () => {
    const s = screen('orari-dipendente.html');
    const shifts = [
        { id: 'latest', data: '2026-10-21', ora_ingresso: '08:00', ingresso_at: '2026-10-21T06:00:00Z' },
        { id: 'earlier', data: '2026-09-23', ora_ingresso: '07:51', ingresso_at: '2026-09-23T05:51:00Z' }
    ];
    const before = JSON.stringify(shifts);
    s.w.timbratureService = { openShifts: shifts, startLiveTimer() {}, stopLiveTimer() {} };
    s.run("selectOpenShift('earlier')");
    assert.equal(s.run('todayTimbratura.id'), 'earlier');
    assert.equal(s.w.timbratureService.todayTimbratura.id, 'earlier');
    assert.equal(s.element('todayIngresso').textContent, '07:51');
    assert.equal(JSON.stringify(shifts), before);
});

test('office uses the selected legacy open interval rather than closing the latest', () => {
    const s = screen('timbratura-ufficio.html');
    s.run(`timbratureOggi = [
        {id:'latest', data:'2026-10-21', ora_ingresso:'08:00', ora_uscita:null},
        {id:'earlier', data:'2026-09-23', ora_ingresso:'07:51', ora_uscita:null}
    ]; selectedOpenShiftId = 'earlier'; aggiornaBottoni();`);
    assert.equal(s.run('turnoAperto().id'), 'earlier');
    assert.equal(s.element('btnUscita').disabled, false);
    assert.equal(s.element('btnIngresso').disabled, true);
    assert.ok(s.element('statoLabel').innerHTML.includes('07:51'));
    assert.equal(s.run('timbratureOggi.filter(t => !t.ora_uscita).length'), 2);
});

test('admin metadata-only correction never rewrites historical times or saved hours', async () => {
    const s = screen('gestione-orari.html');
    const original = {
        id: 'old', data: '2026-09-01', tipo: 'normale', ora_ingresso: '08:00:34',
        ora_uscita: '17:00:42', pausa_inizio: null, pausa_fine: null, note: 'old',
        ore_lavorate: 8, calcolo_versione: 1
    };
    const fields = {
        editTimbratureId: 'old', editMotivo: 'correzione nota', editData: original.data,
        editTipo: original.tipo, editIngresso: original.ora_ingresso, editUscita: original.ora_uscita,
        editDataUscita: original.data, editNote: 'new'
    };
    for (const [id, value] of Object.entries(fields)) s.element(id).value = value;
    const db = database([{ data: 'd1b3c274-2b9f-45bf-bdd5-07e945ed31f4', error: null }]);
    s.w.supabaseClient = db;
    s.run(`allTimbrature = [${JSON.stringify(original)}]; currentUser = {id:'admin'};
        showNotification = () => {}; closeEditModal = () => {}; loadData = async () => {};`);
    await s.run('saveEdit()');
    const proposal = db.calls.find(call => call.rpc === 'propose_attendance_edit');
    assert.equal(proposal.params.p_attendance_id, original.id);
    assert.equal(proposal.params.p_existing_proposal, null);
    const payload = proposal.params.p_values;
    assert.ok(payload);
    assert.equal(payload.note, 'new');
    for (const key of ['ingresso_at', 'uscita_at', 'ora_ingresso', 'ora_uscita', 'ore_lavorate', 'pausa_minuti']) {
        assert.ok(!(key in payload), `Metadata-only edit unexpectedly rewrites ${key}`);
    }
});

test('office revises the selected proposal without writing the attendance directly', async () => {
    const s = adminBreakEdit();
    s.run("editingAttendanceProposal = { id: 'proposal', revision: 3 }");
    s.element('editPausaFine').value = '13:15';
    await s.run('saveEdit()');
    const call = s.db.calls.find(item => item.rpc === 'propose_attendance_edit');
    assert.equal(call.params.p_attendance_id, 'break-edit');
    assert.equal(call.params.p_existing_proposal, 'proposal');
    assert.equal(call.params.p_expected_revision, 3);
    assert.equal(call.params.p_values.pausa_fine, '13:15:00');
    assert.equal(s.db.calls.some(item => item.update || item.delete || item.insert), false);
});

test('office can resubmit a refused attendance decision as a new revision', async () => {
    const s = screen('gestione-orari.html');
    let request;
    s.ctx.prompt = () => 'Nuova valutazione';
    s.w.supabaseClient = {
        from() { return { select() { return { eq() { return {
            maybeSingle: async () => ({ data: { updated_at: 'version' }, error: null })
        }; } }; } }; },
        async rpc(name, params) { request = { name, params }; return { error: null }; }
    };
    s.run('loadAttendanceProposals = async () => {}');
    s.ctx.proposalForRetry = { id: 'proposal', attendance_id: 'shift', revision: 3 };
    s.ctx.retryError = s.element('retryError');
    s.ctx.retryButton = s.element('retryButton');
    await s.run("resubmitAttendanceOperation(proposalForRetry, 'decision', {stato:'approved'}, retryError, retryButton)");
    assert.equal(request.name, 'propose_attendance_admin_operation');
    assert.equal(request.params.p_existing_proposal, 'proposal');
    assert.equal(request.params.p_expected_revision, 3);
    assert.equal(request.params.p_expected_updated_at, 'version');
    assert.equal(request.params.p_values.stato, 'approved');
    assert.equal(s.element('retryButton').disabled, false);
});

test('admin manual insert sends next-day timestamps for a night shift', async () => {
    for (const exitDay of ['', '2026-10-31']) {
        const s = screen('gestione-orari.html');
        const fields = {
            newTimbrEmployee: 'employee', newTimbrData: '2026-10-31', newTimbrTipo: 'normale',
            newTimbrIngresso: '20:00', newTimbrUscita: '01:00', newTimbrDataUscita: exitDay,
            newTimbrMotivo: 'turno notturno'
        };
        for (const [id, value] of Object.entries(fields)) s.element(id).value = value;
        const db = database([{ error: null }]);
        s.w.supabaseClient = db;
        s.ctx.crypto = { randomUUID: () => 'new-id' };
        s.run(`currentUser = {id:'admin'}; showNotification = () => {};
            closeNewTimbrModal = () => {}; loadData = async () => {}; loadLiveStatus = async () => {};`);
        await s.run('saveNewTimbratura()');
        const call = db.calls.find(call => call.rpc === 'propose_attendance_admin_operation');
        const payload = call?.params.p_values;
        assert.ok(payload);
        assert.equal(call.params.p_kind, 'create');
        assert.equal(payload.data_uscita, '2026-11-01');
        assert.equal((new Date(payload.uscita_at) - new Date(payload.ingresso_at)) / 3600000, 5);
    }
});

test('office history exports filtered proposal events and protects spreadsheet cells', async () => {
    const s = screen('gestione-orari.html');
    s.element('attendanceHistoryMonth').value = '2026-11';
    s.element('attendanceHistoryEmployee').value = 'employee';
    const calls = [];
    const rows = [{ day: '2026-11-18', employee_name: '=TEST', action: 'revision_requested',
        revision: 2, created_at: '2026-11-19T10:00:00Z', actor_name: 'Raoul',
        detail: { note: 'Pausa errata', before: { data: '2026-11-18', ora_ingresso: '08:00' },
            after: { data: '2026-11-18', ora_ingresso: '09:00' } } }];
    s.w.supabaseClient = { rpc(name, params) {
        calls.push({ name, params });
        return { range: async () => ({ data: rows, error: null }) };
    } };
    let blob, downloaded = '', pdf, pdfNode;
    s.ctx.Blob = Blob;
    s.ctx.URL = { createObjectURL(value) { blob = value; return 'blob:test'; }, revokeObjectURL() {} };
    s.ctx.document.createElement = () => ({
        style: {}, children: [], appendChild(child) { this.children.push(child); },
        click() { downloaded = this.download; }
    });
    s.ctx.html2pdf = () => ({
        set(options) { pdf = options; return this; },
        from(node) { pdfNode = node; return this; },
        async save() {}
    });
    await s.run("exportAttendanceProposalHistory('csv')");
    assert.equal(downloaded, 'modifiche-orari-2026-11.csv');
    const csv = await blob.text();
    assert.match(csv, /"'=TEST"/);
    assert.match(csv, /Pausa errata/);
    assert.equal(calls[0].params.p_export, true);
    assert.equal(calls[0].params.p_from, '2026-11-01');
    assert.equal(calls[0].params.p_to, '2026-11-30');
    assert.equal(calls[0].params.p_employee, 'employee');
    await s.run("exportAttendanceProposalHistory('pdf')");
    assert.equal(calls[1].params.p_export, false);
    assert.equal(pdf.filename, 'modifiche-orari-2026-11.pdf');
    assert.match(pdfNode.children[1].textContent, /Pausa errata/);
});

test('office history displays separate shift snapshots and keeps event details readable', () => {
    const s = screen('gestione-orari.html');
    s.ctx.document.createElement = tag => ({
        tag, className: '', textContent: '', children: [],
        appendChild(child) { this.children.push(child); }
    });
    s.ctx.row = {
        day: '2026-12-01', employee_name: '<Ada>', actor_name: 'Ufficio',
        action: 'proposed', revision: 1, created_at: '2026-12-03T20:30:00Z',
        detail: { source: 'Mario', reason: 'Cambio pausa', before: [
            { data: '2026-12-01', ora_ingresso: '08:00:00', pausa_inizio: '12:00:12.123456',
                pausa_fine: '12:30:00', ora_uscita: '17:00:00', data_uscita: '2026-12-02' },
            { missing: true, data: '2026-12-02' }
        ], after: [{ data: '2026-12-01', ora_ingresso: '09:00:00', pausa_minuti: 30 }] }
    };
    const card = s.run('attendanceHistoryCard(row)');
    const nodes = node => [node, ...node.children.flatMap(nodes)];
    const all = nodes(card);
    const texts = all.map(node => node.textContent);
    assert.ok(texts.includes('<Ada>'));
    assert.ok(texts.includes('Giornata: 01/12/2026'));
    assert.ok(texts.includes('Proposta'));
    assert.ok(texts.includes('Motivo: Cambio pausa'));
    assert.ok(texts.includes('Allineamento con: Mario'));
    assert.ok(texts.includes('Orario precedente'));
    assert.ok(texts.includes('Orario proposto'));
    assert.ok(texts.includes('Turno 2'));
    assert.ok(texts.includes('Nessuna timbratura · 02/12/2026'));
    assert.ok(texts.includes('02/12/2026'));
    assert.ok(texts.includes('12:00:12'));
    assert.equal(all.find(node => node.textContent === '12:00:12').title, '12:00:12.123456');
    assert.ok(all.some(node => node.textContent.includes('03/12/26') && node.textContent.includes('21:30')));
});

test('office history does not invent a previous snapshot and shows requests and legacy changes', () => {
    const s = screen('gestione-orari.html');
    s.ctx.document.createElement = tag => ({
        tag, className: '', textContent: '', children: [],
        appendChild(child) { this.children.push(child); }
    });
    const texts = node => [node.textContent, ...node.children.flatMap(texts)];
    s.ctx.row = { action: 'accepted', day: '2026-11-18', detail: {
        after: [], values: { pausa_inizio: '13:00:00', note: '<script>test</script>' },
        history: [{ campo_modificato: 'ora_ingresso', valore_vecchio: '08:00:00',
            valore_nuovo: '09:00:00', motivo: 'Correzione' }]
    } };
    const content = texts(s.run('attendanceHistoryCard(row)'));
    assert.ok(content.includes('Orario accettato'));
    assert.ok(content.includes('Nessuna timbratura'));
    assert.ok(!content.includes('Orario precedente'));
    assert.ok(content.includes('Modifiche richieste'));
    assert.ok(content.includes('<script>test</script>'));
    assert.ok(content.includes('Ingresso: 08:00 → 09:00 · Correzione'));
});

function adminBreakEdit(overrides = {}) {
    const s = screen('gestione-orari.html');
    const original = {
        id: 'break-edit', data: '2026-11-06', data_uscita: '2026-11-06', tipo: 'normale',
        ora_ingresso: '07:39:00', ora_uscita: '18:47:00',
        ingresso_at: '2026-11-06T06:39:00Z', uscita_at: '2026-11-06T17:47:00Z',
        pausa_inizio: '12:45:00', pausa_fine: '18:40:00',
        pausa_inizio_at: '2026-11-06T11:45:00Z', pausa_fine_at: '2026-11-06T17:40:00Z',
        pausa_minuti: 355, calcolo_versione: 2, ...overrides
    };
    const db = database([{ data: 'd1b3c274-2b9f-45bf-bdd5-07e945ed31f4', error: null }]);
    s.w.supabaseClient = db;
    s.run(`allTimbrature = [${JSON.stringify(original)}]; currentUser = {id:'admin'};
        notifications = []; showNotification = message => notifications.push(message);
        loadData = async () => {}; openEditModal(allTimbrature[0]);`);
    s.element('editMotivo').value = 'correzione pausa dimenticata';
    return { ...s, db };
}

test('delete confirmation shows saved attendance details and cancel never writes', () => {
    const s = adminBreakEdit({ user: { nome: 'Test', cognome: 'Dipendente' } });
    s.run('deleteTimbratura()');
    assert.equal(s.element('deleteTimbraturaModal').open, true);
    assert.equal(s.element('deleteTimbraturaEmployee').textContent, 'Test Dipendente');
    assert.match(s.element('deleteTimbraturaDetails').textContent, /06\/11\/2026.*07:39.*18:47/);
    assert.equal(s.db.calls.length, 0);
    s.run('closeDeleteTimbraturaModal()');
    assert.equal(s.element('deleteTimbraturaModal').open, false);
    assert.equal(s.db.calls.length, 0);
});

test('delete confirmation prevents duplicate requests and refreshes totals and live state', async () => {
    const s = adminBreakEdit();
    let finish;
    const db = database([new Promise(resolve => { finish = resolve; })]);
    s.w.supabaseClient = db;
    s.run(`refreshes = []; loadData = async () => refreshes.push('data');
        loadLiveStatus = async () => refreshes.push('live'); deleteTimbratura();`);
    s.element('deleteTimbraturaReason').value = 'Turno errato';
    const deletion = s.run('confirmDeleteTimbratura()');
    await s.run('confirmDeleteTimbratura()');
    s.run('closeDeleteTimbraturaModal()');
    assert.equal(db.calls.length, 1);
    assert.equal(s.element('deleteTimbraturaModal').open, true);
    assert.equal(s.element('deleteTimbraturaConfirm').disabled, true);
    assert.equal(s.element('deleteTimbraturaCancel').disabled, true);
    finish({ data: 'proposal-id', error: null });
    await deletion;
    assert.equal(db.calls[0].rpc, 'propose_attendance_admin_operation');
    assert.equal(db.calls[0].params.p_attendance_id, 'break-edit');
    assert.equal(db.calls[0].params.p_kind, 'delete');
    assert.equal(s.element('deleteTimbraturaModal').open, false);
    assert.equal(s.element('deleteTimbraturaConfirm').disabled, false);
    assert.equal(s.run("refreshes.join(',')"), 'data,live');
});

test('failed or unauthorized deletion keeps confirmation open and reports the error', async () => {
    for (const response of [{ error: new Error('Accesso negato') }, { data: [], error: null }]) {
        const s = adminBreakEdit();
        s.w.supabaseClient = database([response]);
        s.run('deleteTimbratura()');
        s.element('deleteTimbraturaReason').value = 'Turno errato';
        await s.run('confirmDeleteTimbratura()');
        assert.equal(s.element('deleteTimbraturaModal').open, true);
        assert.match(s.element('deleteTimbraturaError').textContent, /Impossibile proporre/);
        assert.equal(s.element('deleteTimbraturaConfirm').disabled, false);
        assert.equal(s.run('notifications.length'), 0);
    }
});

test('admin break fields are available for every calculation version and removal resets on opening', () => {
    const html = readFileSync(new URL('gestione-orari.html', root), 'utf8');
    assert.match(html, /id="editBreakFields" class="[^"]*"/);
    assert.doesNotMatch(html, /id="editBreakFields" class="[^"]*\bhidden\b/);
    assert.doesNotMatch(html, /legacyBreakFields/);
    assert.match(html, /onclick="removeEditBreak\(\)"/);
    for (const calcolo_versione of [1, 2]) {
        const s = adminBreakEdit({ calcolo_versione });
        assert.equal(s.element('editPausaInizio').value, '12:45');
        s.run('removeEditBreak()');
        assert.equal(s.element('editPausaInizio').value, '');
        assert.equal(s.element('editPausaFine').value, '');
        s.run('openEditModal(allTimbrature[0])');
        assert.equal(s.element('editPausaRimossa').value, '');
    }
});

test('admin removes closed, unfinished and duration-only breaks without residual deductions', async () => {
    for (const overrides of [
        {},
        { pausa_fine: null, pausa_fine_at: null },
        { ora_uscita: null, uscita_at: null, pausa_fine: null, pausa_fine_at: null },
        { pausa_inizio: null, pausa_fine: null, pausa_inizio_at: null, pausa_fine_at: null, calcolo_versione: 1 }
    ]) {
        const s = adminBreakEdit(overrides);
        s.run('removeEditBreak()');
        s.element('editUscita').value = '18:47';
        await s.run('saveEdit()');
        const payload = s.db.calls.find(call => call.rpc === 'propose_attendance_edit')?.params.p_values;
        assert.ok(payload);
        for (const field of ['pausa_inizio', 'pausa_fine', 'pausa_inizio_at', 'pausa_fine_at']) {
            assert.equal(payload[field], null, field);
        }
        assert.equal(payload.pausa_minuti, 0);
        assert.equal(s.db.calls.length, 1);
    }
});

test('admin corrects an unfinished break and stores the actual duration and timestamps', async () => {
    const s = adminBreakEdit({ pausa_fine: null, pausa_fine_at: null });
    s.element('editPausaFine').value = '13:15';
    await s.run('saveEdit()');
    const payload = s.db.calls.find(call => call.rpc === 'propose_attendance_edit')?.params.p_values;
    assert.ok(payload);
    assert.equal(payload.pausa_minuti, 30);
    assert.equal(payload.pausa_fine_at, '2026-11-06T12:15:00.000Z');
    assert.equal(payload.pausa_inizio_at, '2026-11-06T11:45:00.000Z');
});

test('admin refuses unfinished or out-of-shift breaks before writing the audit or attendance', async () => {
    for (const overrides of [{}, { ingresso_at: null, uscita_at: null, calcolo_versione: 1 }]) {
        for (const [start, end] of [['12:45', ''], ['06:00', '07:00'], ['12:45', '19:00']]) {
            const s = adminBreakEdit(overrides);
            s.element('editPausaInizio').value = start;
            s.element('editPausaFine').value = end;
            await s.run('saveEdit()');
            assert.equal(s.db.calls.length, 0);
            assert.ok(s.run('notifications.length > 0'));
        }
    }
});

test('admin clearing both break fields manually also removes their timestamps', async () => {
    const s = adminBreakEdit();
    s.element('editPausaInizio').value = '';
    s.element('editPausaFine').value = '';
    await s.run('saveEdit()');
    const payload = s.db.calls.find(call => call.rpc === 'propose_attendance_edit')?.params.p_values;
    assert.equal(payload.pausa_inizio_at, null);
    assert.equal(payload.pausa_fine_at, null);
    assert.equal(payload.pausa_minuti, 0);
});

test('admin time-only corrections preserve a saved duration-only historical deduction', async () => {
    const s = adminBreakEdit({
        pausa_inizio: null, pausa_fine: null, pausa_inizio_at: null, pausa_fine_at: null,
        calcolo_versione: 1
    });
    s.element('editUscita').value = '18:50';
    await s.run('saveEdit()');
    const payload = s.db.calls.find(call => call.rpc === 'propose_attendance_edit')?.params.p_values;
    assert.ok(payload);
    assert.ok(!('pausa_minuti' in payload));
});

test('manual break corrections support midnight and retain DST timestamps when unchanged', () => {
    const { AttendanceUtils: u } = context();
    const night = u.manualInterval('2026-11-06', '20:00', '02:00');
    const pause = u.manualBreak({ ...night, pausa_inizio: '23:45', pausa_fine: '00:15' });
    assert.equal(pause.pausa_minuti, 30);
    assert.equal(pause.pausa_fine_at, '2026-11-06T23:15:00.000Z');
    const dst = u.manualBreak({
        ...u.manualInterval('2026-10-24', '20:00', '04:00'),
        pausa_inizio: '02:30', pausa_fine: '02:30',
        pausa_inizio_at: '2026-10-25T00:30Z', pausa_fine_at: '2026-10-25T01:30Z'
    });
    assert.equal(dst.pausa_minuti, 60);
    assert.throws(() => u.manualBreak({ data: night.data, pausa_inizio: '12:00' }), /ingresso/);
});

test('admin editing a same-day record to 01:00 rolls exit and audit date forward', async () => {
    const s = screen('gestione-orari.html');
    const original = {
        id: 'night', data: '2026-10-31', data_uscita: '2026-10-31', tipo: 'normale',
        ora_ingresso: '20:00:00', ora_uscita: '23:00:00', calcolo_versione: 2
    };
    const db = database([{ data: 'd1b3c274-2b9f-45bf-bdd5-07e945ed31f4', error: null }]);
    s.w.supabaseClient = db;
    s.run(`allTimbrature = [${JSON.stringify(original)}]; currentUser = {id:'admin'};
        showNotification = () => {}; closeEditModal = () => {}; loadData = async () => {};
        openEditModal(allTimbrature[0]);`);
    s.element('editUscita').value = '01:00';
    s.element('editMotivo').value = 'uscita del giorno dopo';
    await s.run('saveEdit()');
    const payload = db.calls.find(call => call.rpc === 'propose_attendance_edit')?.params.p_values;
    assert.ok(payload);
    assert.equal(payload.data_uscita, '2026-11-01');
    assert.equal((new Date(payload.uscita_at) - new Date(payload.ingresso_at)) / 3600000, 5);
    assert.equal(db.calls.length, 1);
});

test('admin invalid manual dates show an error without sending a write', async () => {
    const s = screen('gestione-orari.html');
    const fields = {
        newTimbrEmployee: 'employee', newTimbrData: '2026-10-31', newTimbrTipo: 'normale',
        newTimbrIngresso: '20:00', newTimbrUscita: '01:00', newTimbrDataUscita: '2026-10-30',
        newTimbrMotivo: 'turno notturno'
    };
    for (const [id, value] of Object.entries(fields)) s.element(id).value = value;
    const db = database([]);
    s.w.supabaseClient = db;
    s.run("notifications = []; showNotification = (message) => notifications.push(message)");
    await s.run('saveNewTimbratura()');
    assert.equal(db.calls.length, 0);
    assert.ok(s.run("notifications[0].includes('successive')"));
});

test('weekly report lists every interval and sums the right calendar day', () => {
    const s = screen('gestione-orari.html');
    const common = { user_id: 'employee', user: { nome: 'Test', cognome: 'User', ruolo: 'dipendente' },
        data: '2026-10-27', tipo: 'normale', stato: 'approved' };
    const rows = [
        { ...common, ora_ingresso: '08:00', ora_uscita: '12:00', ore_lavorate: 4 },
        { ...common, ora_ingresso: '12:30', ora_uscita: '17:00', ore_lavorate: 4.5 }
    ];
    const html = s.run(`buildResocontoSettimanale(${JSON.stringify(rows)}, '2026-10-26', '2026-11-01')`);
    assert.ok(html.includes('08:00 - 12:00'));
    assert.ok(html.includes('12:30 - 17:00'));
    assert.ok(html.includes('8h 30m'));
});

test('admin summary, details and all printable reports expose night subsets without altering totals', () => {
    const s = screen('gestione-orari.html');
    const u = s.w.AttendanceUtils;
    const row = {
        ...u.manualInterval('2026-11-06', '20:00', '08:00'), id: 'night',
        user_id: 'employee', user: { nome: 'Test', cognome: 'User', ruolo: 'dipendente' },
        tipo: 'normale', stato: 'approved', ore_lavorate: 12, pausa_minuti: 0
    };
    s.run(`allTimbrature = [${JSON.stringify(row)}]; summaryTimbrature = allTimbrature;
        allEmployees = [{id:'employee',nome:'Test',cognome:'User'}]; renderSummary(); renderDetail();`);
    const summary = s.element('summaryCards').children[0].innerHTML;
    assert.match(summary, /Notturne[\s\S]*8h 0m/);
    assert.match(summary, /Ordinarie[\s\S]*4h 0m/);
    assert.match(summary, /12h 0m/);
    assert.match(s.element('detailBody').children[0].innerHTML, /notturno: 8h 0m/);
    s.run("showEmployeeModal('employee')");
    assert.match(s.element('modalContent').innerHTML, /Notturne.*8h 0m/);
    for (const command of [
        `buildResocontoMensile([${JSON.stringify(row)}], '2026-11-01', '2026-11-30')`,
        `buildResocontoSettimanale([${JSON.stringify(row)}], '2026-11-02', '2026-11-08')`,
        `buildResocontoGiornaliero([${JSON.stringify(row)}], '2026-11-06')`
    ]) {
        const html = s.run(command);
        assert.match(html, /notturne.*8h 0m/is);
        assert.match(html, /12h/);
    }
});

test('CSV exports night totals and classification as separate non-additive fields', async () => {
    const s = screen('gestione-orari.html');
    const u = s.w.AttendanceUtils;
    const row = { ...u.manualInterval('2026-11-06', '23:00', '03:00'), tipo: 'straordinario',
        giorno: '2026-11-06', ore_giornaliere: 4, stato: 'approved',
        user: { nome: 'Test', cognome: 'User', ruolo: 'dipendente' } };
    let csv;
    s.ctx.Blob = Blob;
    s.w.URL = { createObjectURL(blob) { csv = blob; return 'blob:test'; }, revokeObjectURL() {} };
    s.ctx.document.createElement = () => ({ click() {} });
    const rejected = { ...row, stato: 'rejected', note: 'duplicato rifiutato' };
    const calls = [];
    s.w.supabaseClient = { rpc(name, params) {
        calls.push({ name, params });
        return { range: async () => ({ data: [row, rejected], error: null }) };
    } };
    s.run('showNotification = () => {}');
    await s.run('exportToCSV()');
    assert.equal(calls[0].name, 'attendance_hours_export');
    const content = await csv.text();
    assert.match(content, /Ore ordinarie giorno,Ore straordinarie giorno,Ore festive giorno,Ore notturne 22-06,Notturne festive/);
    assert.match(content, /"4.00","0.0000","0.0000","0.0000","4.0000","0.0000","Calcolato"/);
    assert.doesNotMatch(content, /duplicato rifiutato/);
});

test('CSV export stops and reports server authorization failures', async () => {
    const s = screen('gestione-orari.html');
    s.w.supabaseClient = { rpc() { return { range: async () => ({ error: new Error('Accesso negato') }) }; } };
    s.run('notifications = []; showNotification = message => notifications.push(message)');
    await s.run('exportToCSV()');
    assert.match(s.run('notifications[0]'), /Accesso negato/);
});

test('CSV export sends selected filters and neutralizes spreadsheet formulas', async () => {
    const s = screen('gestione-orari.html');
    s.element('filterStartDate').value = '2026-11-01';
    s.element('filterEndDate').value = '2026-11-30';
    s.element('filterEmployee').value = 'employee';
    s.element('filterType').value = 'normale';
    const row = { ...s.w.AttendanceUtils.manualInterval('2026-11-06', '08:00', '17:00'),
        user_id: 'employee', giorno: '2026-11-06', tipo: 'normale', stato: 'approved',
        note: '  =HYPERLINK("https://example.invalid")',
        user: { nome: '+Test', cognome: 'User', ruolo: 'dipendente' } };
    let csv;
    let params;
    s.ctx.Blob = Blob;
    s.w.URL = { createObjectURL(blob) { csv = blob; return 'blob:test'; }, revokeObjectURL() {} };
    s.ctx.document.createElement = () => ({ click() {} });
    s.w.supabaseClient = { rpc(name, args) {
        assert.equal(name, 'attendance_hours_export');
        params = args;
        return { range: async () => ({ data: [row], error: null }) };
    } };
    s.run('showNotification = () => {}');
    await s.run('exportToCSV()');
    assert.deepEqual({ ...params }, {
        p_from: '2026-11-01', p_to: '2026-11-30', p_employee: 'employee', p_type: 'normale'
    });
    const content = await csv.text();
    assert.match(content, /"'\+Test User"/);
    assert.match(content, /"'  =HYPERLINK\(""https:\/\/example\.invalid""\)"/);
});

test('accountant PDF fetches calendar-day records for the selected month and shows night breakdown', async () => {
    const w = context();
    const u = w.AttendanceUtils;
    const shift = { ...u.manualInterval('2026-10-31', '20:00', '08:00'), user_id: 'employee',
        giorno: '2026-11-01', calcolo_versione: 2, ore_giornaliere: 8, tipo: 'normale',
        user: { nome: 'Test', cognome: 'User', ruolo: 'dipendente' } };
    const db = database([{ data: [shift], error: null }]);
    db.rpc = async () => ({ data: [{
        dipendente_nome: 'Test', dipendente_cognome: 'User', totale_ore: 8, totale_costo: 80
    }], error: null });
    w.supabaseClient = db;
    vm.runInNewContext(readFileSync(new URL('pdf-email-service.js', root), 'utf8'), { window: w, console });
    const service = w.pdfEmailService;
    service.convertHTMLToPDF = async html => html;
    const html = await service.generateMonthlyPDF(2026, 11);
    assert.match(html, /Ore notturne/);
    assert.match(html, /6h 0m/);
    assert.match(html, /8.00 h/);
    assert.ok(db.calls[0].filters.some(f => f[0] === 'gte' && f[2] === '2026-11-01'));
    assert.ok(db.calls[0].filters.some(f => f[0] === 'lte' && f[2] === '2026-11-30'));
});
