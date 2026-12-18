(function (global) {
    'use strict';

    const zone = 'Europe/Rome';
    const dateFormatter = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' });
    const timeFormatter = new Intl.DateTimeFormat('it-IT', { timeZone: zone, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });

    function dateKey(ms) {
        const parts = Object.fromEntries(dateFormatter.formatToParts(new Date(ms)).map(part => [part.type, part.value]));
        return `${parts.year}-${parts.month}-${parts.day}`;
    }

    function instant(value) {
        const ms = Date.parse(value);
        if (!Number.isFinite(ms)) throw new Error('Orario della sessione non valido.');
        return ms;
    }

    function split(start, end, callback) {
        while (start < end) {
            const date = dateKey(start);
            let boundary = end;
            if (dateKey(end - 1) !== date) {
                let low = start, high = end;
                while (low + 1 < high) {
                    const mid = Math.floor((low + high) / 2);
                    if (dateKey(mid) === date) low = mid;
                    else high = mid;
                }
                boundary = high;
            }
            callback(date, start, boundary);
            start = boundary;
        }
    }

    function summarize(sessions) {
        const people = new Map();
        for (const session of sessions) {
            if (!session.userId || !session.taskId || !session.startedAt || !Array.isArray(session.pauses)) {
                throw new Error('Dati della sessione incompleti.');
            }
            const start = instant(session.startedAt);
            const end = session.endedAt ? instant(session.endedAt) : null;
            if (end !== null && end < start) throw new Error('Fine sessione precedente all’inizio.');
            let person = people.get(session.userId);
            if (!person) {
                person = { userId: session.userId, name: session.userName, milliseconds: 0, partial: false, open: [], days: new Map() };
                people.set(session.userId, person);
            }
            if (end === null) {
                person.partial = true;
                person.open.push({ taskTitle: session.taskTitle, paused: session.pauses.some(pause => !pause.endedAt) });
            }
            const day = date => {
                if (!person.days.has(date)) person.days.set(date, { date, milliseconds: 0, work: [], pauses: [] });
                return person.days.get(date);
            };
            const work = (from, to) => split(from, to, (date, a, b) => {
                const entry = day(date);
                entry.milliseconds += b - a;
                person.milliseconds += b - a;
                entry.work.push({ start: a, end: b, taskTitle: session.taskTitle });
            });
            let cursor = start;
            let previousPauseOpen = false;
            for (const pause of session.pauses) {
                const from = instant(pause.startedAt);
                const to = pause.endedAt ? instant(pause.endedAt) : null;
                if (previousPauseOpen || from < cursor || (end !== null && from > end) || (to !== null && (to < from || (end !== null && to > end)))) {
                    throw new Error('Pause della sessione non valide.');
                }
                work(cursor, from);
                if (to === null) {
                    if (end !== null) throw new Error('Una sessione chiusa non può avere una pausa aperta.');
                    day(dateKey(from)).pauses.push({ start: from, end: null, taskTitle: session.taskTitle });
                    previousPauseOpen = true;
                } else {
                    split(from, to, (date, a, b) => day(date).pauses.push({ start: a, end: b, taskTitle: session.taskTitle }));
                    cursor = to;
                }
            }
            if (end !== null) work(cursor, end);
        }
        return [...people.values()].map(person => ({
            ...person,
            days: [...person.days.values()].sort((a, b) => a.date.localeCompare(b.date))
        })).sort((a, b) => String(a.name).localeCompare(String(b.name), 'it'));
    }

    function duration(ms) {
        const minutes = Math.floor(ms / 60000);
        return `${Math.floor(minutes / 60)} h ${String(minutes % 60).padStart(2, '0')} min`;
    }

    global.TaskWorkSummary = { summarize, duration, time: ms => timeFormatter.format(new Date(ms)) };
    if (typeof module !== 'undefined') module.exports = global.TaskWorkSummary;
})(typeof window === 'undefined' ? globalThis : window);
