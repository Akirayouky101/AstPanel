(function (root) {
    'use strict';
    const timeZone = 'Europe/Rome';
    function dateKey(value = new Date()) {
        const parts = new Intl.DateTimeFormat('en-CA', {
            timeZone, year: 'numeric', month: '2-digit', day: '2-digit'
        }).formatToParts(new Date(value));
        const part = name => parts.find(p => p.type === name).value;
        return `${part('year')}-${part('month')}-${part('day')}`;
    }
    function clock(value = new Date()) {
        return new Intl.DateTimeFormat('en-GB', {
            timeZone, hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23'
        }).format(new Date(value));
    }
    function formatHours(hours) {
        const minutes = Math.round(Number(hours || 0) * 60);
        return `${Math.floor(minutes / 60)}h ${minutes % 60}m`;
    }
    function hm(value) {
        return value ? String(value).slice(0, 5) : '';
    }
    function calendarAbsenceLabel(reason) {
        const words = String(reason || '').normalize('NFD')
            .replace(/[\u0300-\u036f]/g, '')
            .toLowerCase()
            .split(/[^a-z0-9]+/)
            .filter(Boolean);
        if (words.includes('mutua') || words.includes('malattia')) return 'Mutua';
        if (words.includes('permesso') || words.includes('permessi')) return 'Permesso';
        if (words.includes('ferie')) return 'Ferie';
        if (words.includes('aspettativa')) return 'Aspettativa';
        if (words.includes('maternita')) return 'Maternità';
        return null;
    }
    async function getCalendarAbsences(supabase, day = dateKey()) {
        if (!supabase || typeof supabase.from !== 'function') {
            throw new Error('Client calendario non disponibile');
        }
        const { data, error } = await supabase.from('giorni_bloccati')
            .select('data_inizio,data_fine,user_ids,motivo')
            .lte('data_inizio', day)
            .gte('data_fine', day);
        if (error) throw error;

        return (data || []).map(block => ({ ...block, tipo: calendarAbsenceLabel(block.motivo) }))
            .filter(block => block.tipo);
    }
    function currentCalendarAbsence(blocks, userId) {
        return blocks
            .filter(block => {
                if (!block.user_ids || block.user_ids.length === 0) return true;
                return Array.isArray(block.user_ids) &&
                    block.user_ids.some(id => String(id) === String(userId));
            })
            .slice()
            .sort((left, right) => right.data_fine.localeCompare(left.data_fine))[0] || null;
    }
    async function getCurrentCalendarAbsence(supabase, userId, day = dateKey()) {
        return currentCalendarAbsence(await getCalendarAbsences(supabase, day), userId);
    }
    function sameClock(left = '', right = '') {
        return hm(left) === hm(right);
    }
    function addDays(day, count) {
        const date = new Date(`${day}T12:00:00Z`);
        date.setUTCDate(date.getUTCDate() + count);
        return date.toISOString().slice(0, 10);
    }
    function instant(day, time = '00:00:00') {
        const fraction = time.match(/\.(\d+)$/);
        const wholeTime = fraction ? time.slice(0, -fraction[0].length) : time;
        const milliseconds = fraction ? Number(fraction[1].padEnd(3, '0').slice(0, 3)) : 0;
        const target = `${day}T${wholeTime.length === 5 ? wholeTime + ':00' : wholeTime}`;
        let value = new Date(`${target}Z`);
        for (let i = 0; i < 3; i++) {
            const local = new Date(`${dateKey(value)}T${clock(value)}Z`);
            const delta = new Date(`${target}Z`) - local;
            if (!delta) return new Date(value.getTime() + milliseconds);
            value = new Date(value.getTime() + delta);
        }
        throw new Error('Data o ora inesistente nel fuso Europe/Rome');
    }
    function manualInterval(day, entry, exit, exitDay = '') {
        if (exit && !entry) throw new Error('Inserisci l\'ora di ingresso prima dell\'uscita.');
        let endDay = exit ? (exitDay || day) : null;
        if (exit && endDay === day && exit < entry && !sameClock(exit, entry)) endDay = addDays(day, 1);
        const start = entry ? instant(day, entry) : null;
        const end = exit ? instant(endDay, exit) : null;
        if (end && end <= start) {
            throw new Error('La data e ora di uscita devono essere successive all\'ingresso.');
        }
        return {
            data: day,
            ora_ingresso: entry || null,
            ora_uscita: exit || null,
            data_uscita: endDay,
            ingresso_at: start ? start.toISOString() : null,
            uscita_at: end ? end.toISOString() : null
        };
    }
    function dailyRecord(row) {
        return { ...row, data_turno: row.data, data: row.giorno, ore_lavorate: Number(row.ore_giornaliere || 0) };
    }
    function breakStart(row) {
        if (row.pausa_inizio_at) return new Date(row.pausa_inizio_at);
        if (!row.pausa_inizio) return null;
        const day = row.data_turno || row.data;
        let start = instant(day, row.pausa_inizio);
        const entry = row.ingresso_at ? new Date(row.ingresso_at) : instant(day, row.ora_ingresso);
        if (start < entry) start = instant(addDays(day, 1), row.pausa_inizio);
        return start;
    }
    function manualBreak(row) {
        if ((row.pausa_inizio || row.pausa_inizio_at) && !row.ora_ingresso && !row.ingresso_at) {
            throw new Error('Inserisci l\'ingresso prima della pausa.');
        }
        const start = breakStart(row);
        let end = row.pausa_fine_at ? new Date(row.pausa_fine_at) : null;
        if (!start && (end || row.pausa_fine)) throw new Error('Inserisci prima l\'inizio pausa.');
        if (start && !end && row.pausa_fine) {
            end = instant(dateKey(start), row.pausa_fine);
            if (end < start) end = instant(addDays(dateKey(start), 1), row.pausa_fine);
        }
        const entry = row.ingresso_at ? new Date(row.ingresso_at) :
            row.ora_ingresso ? instant(row.data, row.ora_ingresso) : null;
        const exit = row.uscita_at ? new Date(row.uscita_at) :
            row.ora_uscita ? new Date(manualInterval(row.data, row.ora_ingresso, row.ora_uscita, row.data_uscita).uscita_at) : null;
        if (start && !entry) throw new Error('Inserisci l\'ingresso prima della pausa.');
        if (start && exit && !end) {
            throw new Error('Completa la fine pausa oppure usa Rimuovi pausa prima di salvare l\'uscita.');
        }
        if (start && (start < entry || (end && end < start) || (exit && (start > exit || end > exit)))) {
            throw new Error('La pausa deve essere compresa tra ingresso e uscita.');
        }
        return {
            pausa_inizio: start ? clock(start) : null,
            pausa_fine: end ? clock(end) : null,
            pausa_inizio_at: start ? start.toISOString() : null,
            pausa_fine_at: end ? end.toISOString() : null,
            pausa_minuti: end ? Math.round((end - start) / 60000) : 0
        };
    }
    function nightHours(row) {
        if (!row.ora_ingresso && !row.ingresso_at) return 0;
        if (!row.ora_uscita && !row.uscita_at) return null;
        const day = row.data_turno || row.data;
        const start = row.ingresso_at ? new Date(row.ingresso_at) : instant(day, row.ora_ingresso);
        const end = row.uscita_at ? new Date(row.uscita_at) :
            new Date(manualInterval(day, row.ora_ingresso, row.ora_uscita, row.data_uscita).uscita_at);
        if (!Number.isFinite(+start) || !Number.isFinite(+end) || end <= start) {
            throw new Error('Intervallo non valido per il calcolo notturno.');
        }
        let from = +start, to = +end;
        if (row.data_turno && row.calcolo_versione === 2) {
            from = Math.max(from, +instant(row.data));
            to = Math.min(to, +instant(addDays(row.data, 1)));
        }
        const overlap = (a, b, c, d) => Math.max(0, Math.min(b, d) - Math.max(a, c));
        let gross = 0;
        const windows = [];
        for (let date = addDays(dateKey(start), -1); date <= dateKey(end); date = addDays(date, 1)) {
            const a = +instant(date, '22:00'), b = +instant(addDays(date, 1), '06:00');
            gross += overlap(from, to, a, b);
            windows.push([a, b]);
        }
        if (!gross) return 0;
        const pauseStart = breakStart(row);
        if (pauseStart && !row.pausa_fine && !row.pausa_fine_at) return null;
        if (!pauseStart) return Number(row.pausa_minuti || 0) > 0 ? null : gross / 3600000;
        let pauseEnd = row.pausa_fine_at ? new Date(row.pausa_fine_at) : instant(dateKey(pauseStart), row.pausa_fine);
        if (!row.pausa_fine_at && pauseEnd < pauseStart) {
            pauseEnd = instant(addDays(dateKey(pauseStart), 1), row.pausa_fine);
        }
        if (!Number.isFinite(+pauseStart) || !Number.isFinite(+pauseEnd) || pauseEnd < pauseStart) {
            throw new Error('Pausa non valida per il calcolo notturno.');
        }
        const deduction = windows.reduce((sum, [a, b]) =>
            sum + overlap(Math.max(from, +pauseStart), Math.min(to, +pauseEnd), a, b), 0);
        return Math.max(0, gross - deduction) / 3600000;
    }
    function nightTotals(rows) {
        return rows.reduce((total, row) => {
            const hours = nightHours(row);
            if (hours === null) total.unverified++;
            else {
                total.hours += hours;
                if (row.tipo === 'straordinario') total.overtime += hours;
                else total.ordinary += hours;
            }
            return total;
        }, { hours: 0, ordinary: 0, overtime: 0, unverified: 0 });
    }
    function hoursBreakdown(rows) {
        const result = {
            total: 0,
            ordinary: 0,
            overtime: 0,
            holiday: 0,
            night: 0,
            holidayNight: 0,
            unverified: 0,
            unverifiedHours: 0
        };
        const days = new Map();

        rows.forEach(row => {
            if (row.stato === 'rejected' || row.stato === 'rifiutato' ||
                (!row.ora_ingresso && !row.ingresso_at)) return;

            const day = row.giorno || row.data;
            if (!day) return;
            const hours = Number(row.ore_giornaliere ?? row.ore_lavorate ?? 0);
            if (!Number.isFinite(hours) || hours < 0) {
                throw new Error('Durata giornaliera non valida per il riepilogo.');
            }
            result.total += hours;

            const key = `${row.user_id || ''}:${day}`;
            const current = days.get(key) || { day, daytime: 0, night: 0, total: 0, unverified: false };
            current.total += hours;
            const night = nightHours(row.giorno ? dailyRecord(row) : row);
            if (night === null) {
                result.unverified++;
                result.unverifiedHours += hours;
                current.unverified = true;
                days.set(key, current);
                return;
            }

            const nightHoursForDay = Math.min(hours, night);
            current.daytime += Math.max(0, hours - nightHoursForDay);
            current.night += nightHoursForDay;
            days.set(key, current);
        });

        days.forEach(({ day, daytime, night, total, unverified }) => {
            const weekday = new Date(`${day}T12:00:00Z`).getUTCDay();
            const isWeekend = weekday === 0 || weekday === 6;
            result.night += night;
            if (isWeekend) {
                result.holiday += total;
                result.holidayNight += night;
            } else if (!unverified) {
                result.ordinary += Math.min(daytime, 8);
                result.overtime += Math.max(0, daytime - 8);
            }
        });

        return result;
    }
    function nightLabel(rows) {
        const total = nightTotals(rows);
        return `${formatHours(total.hours)}${total.unverified ? ` + ${total.unverified} da verificare` : ''}`;
    }
    function breakMilliseconds(row, now = new Date(), since = null) {
        const start = breakStart(row);
        if (!start) return Number(row.pausa_minuti || 0) * 60000;
        let end = new Date(now);
        if (row.pausa_fine_at) end = new Date(row.pausa_fine_at);
        else if (row.pausa_fine) {
            end = instant(dateKey(start), row.pausa_fine);
            if (end < start) end = instant(addDays(dateKey(start), 1), row.pausa_fine);
        }
        if (!Number.isFinite(start.getTime()) || !Number.isFinite(end.getTime())) {
            throw new Error('Data della pausa non valida');
        }
        return Math.max(0, Math.min(end.getTime(), new Date(now).getTime()) -
            Math.max(start.getTime(), since ? new Date(since).getTime() : -Infinity));
    }
    function shiftHours(row) {
        if (row.calcolo_versione !== 2 || !row.ingresso_at || !row.uscita_at) {
            return Number(row.ore_lavorate || 0);
        }
        const start = new Date(row.ingresso_at), end = new Date(row.uscita_at);
        if (!Number.isFinite(+start) || !Number.isFinite(+end) || end <= start) {
            throw new Error('Intervallo non valido per il calcolo delle ore.');
        }
        return Math.max(0, end - start - breakMilliseconds(row, end)) / 3600000;
    }
    function liveAttendance(rows, now = new Date()) {
        const sorted = rows.filter(row => row.stato !== 'rejected').slice().sort((a, b) =>
            `${b.data}T${b.ora_ingresso || ''}`.localeCompare(`${a.data}T${a.ora_ingresso || ''}`));
        const open = sorted.filter(row => row.ora_ingresso && !row.ora_uscita);
        const row = open[0] || sorted[0] || null;
        const start = row?.ingresso_at ? new Date(row.ingresso_at) :
            row?.ora_ingresso ? instant(row.data, row.ora_ingresso) : null;
        const elapsed = start ? (new Date(now) - start) / 3600000 : null;
        const needsReview = open.length > 0 &&
            (!Number.isFinite(elapsed) || elapsed < 0 || elapsed >= 20);
        const netElapsed = elapsed == null ? null : Math.max(0, elapsed - breakMilliseconds(row, now) / 3600000);
        return { row, openCount: open.length, elapsed: netElapsed, needsReview };
    }
    function exitLabel(row) {
        if (!row.ora_uscita) return '--:--';
        return row.data_uscita && row.data_uscita !== (row.data_turno || row.data)
            ? `${hm(row.ora_uscita)} (${row.data_uscita})` : hm(row.ora_uscita);
    }
    function entryLabel(row) {
        if (!row.ora_ingresso) return '--:--';
        return row.data_turno && row.data_turno !== row.data
            ? `${hm(row.ora_ingresso)} (${row.data_turno})` : hm(row.ora_ingresso);
    }
    async function fetchAll(query) {
        const rows = [];
        for (let offset = 0; ; offset += 500) {
            const { data, error } = await query.range(offset, offset + 499);
            if (error) throw error;
            rows.push(...data);
            if (data.length < 500) return rows;
        }
    }
    root.AttendanceUtils = { dateKey, clock, hm, formatHours, calendarAbsenceLabel, getCalendarAbsences, currentCalendarAbsence, getCurrentCalendarAbsence, sameClock, addDays, instant, manualInterval, manualBreak, nightHours, nightTotals, hoursBreakdown, nightLabel, dailyRecord, breakStart, breakMilliseconds, shiftHours, liveAttendance, entryLabel, exitLabel, fetchAll };
})(typeof window === 'undefined' ? globalThis : window);
