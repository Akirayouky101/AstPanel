(function (global) {
    'use strict';

    function families(tasks) {
        const byId = new Map(tasks.map(task => [task.id, task]));
        const grouped = new Map();
        for (const task of tasks) {
            let root = task;
            const seen = new Set();
            while (root.parent_task_id) {
                if (seen.has(root.id)) throw new Error('Collegamento circolare tra lavorazioni.');
                seen.add(root.id);
                const parent = byId.get(root.parent_task_id);
                if (!parent) break;
                root = parent;
            }
            if (!grouped.has(root.id)) grouped.set(root.id, { root, returns: [] });
            if (task.id !== root.id) grouped.get(root.id).returns.push(task);
        }
        return [...grouped.values()];
    }

    function overdue(task, now = new Date()) {
        return Boolean(task.scadenza && new Date(task.scadenza) < now &&
            !['completato', 'completata', 'annullato', 'annullata'].includes(String(task.stato || '').toLowerCase()));
    }

    function pending(request) {
        return ['pending', 'pendente', 'in_attesa'].includes(request.status || request.stato);
    }

    function localDate(date) {
        return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
    }

    function eventOnDay(event, date) {
        if (!event.start || event.display === 'background' || event.extendedProps?.tipo === 'blocco') return false;
        const parse = value => new Date(typeof value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(value) ? value + 'T00:00:00' : value);
        const start = localDate(parse(event.start));
        const end = event.end ? localDate(new Date(parse(event.end).getTime() - 1)) : start;
        return date >= start && date <= end;
    }

    function show(id, value) {
        document.getElementById('today-' + id).textContent = String(value);
    }

    async function refreshTasks() {
        show('overdue', '…');
        show('appointments', '…');
        try {
            const tasks = await global.TasksAPI.getAll();
            const events = await global.dataManager.syncCalendarFromTasks({ tasks, throwOnError: true });
            const today = localDate(new Date());
            show('overdue', families(tasks).filter(family => overdue(family.root)).length);
            show('appointments', events.filter(event => eventOnDay(event, today)).length);
        } catch (error) {
            console.error('Errore caricamento lavorazioni e appuntamenti di oggi:', error);
            show('overdue', 'Non disponibile');
            show('appointments', 'Non disponibile');
        }
    }

    global.PanelToday = { families, overdue, pending, localDate, eventOnDay, refreshTasks, show };
    if (typeof module !== 'undefined') module.exports = global.PanelToday;
})(typeof window === 'undefined' ? globalThis : window);
