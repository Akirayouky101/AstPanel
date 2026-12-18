(function (global) {
    'use strict';

    const closed = new Set(['completato', 'completata', 'annullato', 'annullata']);
    const dayKey = date => `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
    const dateOnly = value => typeof value === 'string' && /^\d{4}-\d{2}-\d{2}/.test(value) ? value.slice(0, 10) : null;

    function next(tasks, taskId, now = new Date()) {
        const byId = new Map(tasks.map(task => [task.id, task]));
        let root = byId.get(taskId);
        const ancestors = new Set();
        if (!root) throw new Error('Lavorazione non disponibile.');
        while (root.parent_task_id) {
            if (ancestors.has(root.id)) throw new Error('Collegamento circolare tra lavorazioni.');
            ancestors.add(root.id);
            root = byId.get(root.parent_task_id);
            if (!root) throw new Error('Lavorazione principale non disponibile.');
        }

        const family = new Set([root.id]);
        let changed = true;
        while (changed) {
            changed = false;
            for (const task of tasks) {
                if (task.parent_task_id && family.has(task.parent_task_id) && !family.has(task.id)) {
                    family.add(task.id);
                    changed = true;
                }
            }
        }

        const today = dayKey(now);
        const appointments = [];
        const upcoming = (date, time) => date > today || (date === today && (!time || `${date}T${time}` >= `${today}T${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}`));
        for (const task of tasks) {
            if (!family.has(task.id) || task.visibile === false || closed.has(String(task.stato || 'da_fare').toLowerCase())) continue;
            let days = task.giornate_json || [];
            if (typeof days === 'string') {
                try { days = JSON.parse(days); }
                catch { throw new Error('Giornate programmate non leggibili.'); }
            }
            if (!Array.isArray(days)) throw new Error('Giornate programmate non valide.');
            if (days.length) {
                for (const day of days) {
                    const date = dateOnly(day?.data);
                    if (date && upcoming(date, day.ora_inizio)) appointments.push({ date, time: day.ora_inizio || null });
                }
                continue;
            }
            const start = dateOnly(task.data_inizio) || dateOnly(task.scadenza);
            const end = dateOnly(task.scadenza) || start;
            if (!start || !end || end < today || end < start) continue;
            let date = start > today ? start : today;
            if (!upcoming(date, task.ora_inizio)) {
                const tomorrow = new Date(`${date}T12:00:00`);
                tomorrow.setDate(tomorrow.getDate() + 1);
                date = dayKey(tomorrow);
            }
            if (start !== end) {
                const firstWeekday = new Date(`${start}T12:00:00`);
                while (firstWeekday.getDay() === 0 || firstWeekday.getDay() === 6) firstWeekday.setDate(firstWeekday.getDate() + 1);
                const cursor = new Date(`${date}T12:00:00`);
                if (dayKey(firstWeekday) <= end) {
                    while (cursor.getDay() === 0 || cursor.getDay() === 6) cursor.setDate(cursor.getDate() + 1);
                }
                date = dayKey(cursor);
            }
            if (date <= end) appointments.push({ date, time: task.ora_inizio || null });
        }
        appointments.sort((a, b) => a.date.localeCompare(b.date) || String(a.time || '').localeCompare(String(b.time || '')));
        return appointments[0] || null;
    }

    global.TaskAppointments = { next };
    if (typeof module !== 'undefined') module.exports = global.TaskAppointments;
})(typeof window === 'undefined' ? globalThis : window);
