(function (global) {
    'use strict';

    function withTimeout(promise, milliseconds) {
        return new Promise((resolve, reject) => {
            const timeout = setTimeout(() => reject(new Error('Tempo di attesa del riepilogo scaduto.')), milliseconds);
            Promise.resolve(promise).then(
                value => { clearTimeout(timeout); resolve(value); },
                error => { clearTimeout(timeout); reject(error); }
            );
        });
    }

    async function load(taskId) {
        const client = global.supabaseAdmin || global.supabaseClient;
        if (!client || typeof client.rpc !== 'function') throw new Error('Backend non disponibile.');
        const { data, error } = await withTimeout(client.rpc('task_work_admin_summary', { p_task_id: taskId }), 15000);
        if (error) throw new Error(error.message || 'Impossibile caricare le ore effettive.');
        if (!data || !Array.isArray(data.sessions) || !data.root_task_id) {
            throw new Error('Risposta delle ore effettive non valida.');
        }
        return {
            visibilityUnverified: data.visibility_unverified !== false,
            rootTaskId: data.root_task_id,
            sessions: data.sessions.map(session => ({
                taskId: session.task_id,
                taskTitle: session.task_title,
                visitKind: session.visit_kind || null,
                userId: session.user_id,
                userName: session.user_name,
                startedAt: session.started_at,
                endedAt: session.ended_at,
                pauses: Array.isArray(session.pauses) ? session.pauses.map(pause => ({
                    startedAt: pause.started_at, endedAt: pause.ended_at
                })) : null
            }))
        };
    }

    function render(container, report, taskId) {
        const element = (tag, text, style) => {
            const node = document.createElement(tag);
            node.textContent = text;
            if (style) node.style.cssText = style;
            return node;
        };
        container.replaceChildren();
        if (report.visibilityUnverified) {
            container.append(element('p', 'Le autorizzazioni potrebbero nascondere alcuni rientri: verificare la completezza del riepilogo.', 'color:#92400e;background:#fffbeb;padding:10px;border-radius:8px;margin:0 0 10px'));
        }
        const sessions = taskId ? report.sessions.filter(session => session.taskId === taskId) : report.sessions;
        const work = sessions.filter(session => session.taskId === report.rootTaskId || session.visitKind === 'initial' || session.visitKind === 'return');
        const maintenance = sessions.filter(session => session.taskId !== report.rootTaskId && session.visitKind === 'maintenance');
        const historical = sessions.filter(session => !work.includes(session) && !maintenance.includes(session));
        const people = global.TaskWorkSummary.summarize(sessions);
        const open = people.flatMap(person => person.open.map(item => `${person.name}: ${item.taskTitle} (${item.paused ? 'in pausa' : 'aperta'})`));
        if (people.length) {
            const duration = global.TaskWorkSummary.duration;
            const total = people.reduce((sum, person) => sum + person.milliseconds, 0);
            container.append(element('p', `Totale ore-persona effettive${open.length ? ' (parziale)' : ''}: ${duration(total)}`, 'font-weight:700;color:#1f2937;margin:0 0 8px'));
            container.append(element('p', 'Durata effettiva: tempo con almeno un operatore al lavoro, senza sommare le sovrapposizioni. Le ore-persona sommano invece il lavoro di ogni operatore.', 'font-size:12px;color:#6b7280;margin:0 0 8px'));
            const grouped = new Map();
            for (const session of sessions) {
                if (!grouped.has(session.taskId)) grouped.set(session.taskId, []);
                grouped.get(session.taskId).push(session);
            }
            for (const [id, entries] of grouped) {
                const breakdown = global.TaskWorkSummary.summarize(entries);
                const personTime = breakdown.reduce((sum, person) => sum + person.milliseconds, 0);
                const intervals = breakdown.flatMap(person => person.days.flatMap(day => day.work)).sort((a, b) => a.start - b.start);
                let elapsed = 0, start = null, end = null;
                for (const interval of intervals) {
                    if (start === null) { start = interval.start; end = interval.end; }
                    else if (interval.start <= end) end = Math.max(end, interval.end);
                    else { elapsed += end - start; start = interval.start; end = interval.end; }
                }
                if (start !== null) elapsed += end - start;
                const kind = id === report.rootTaskId || entries[0].visitKind === 'initial' ? 'Intervento iniziale' :
                    entries[0].visitKind === 'return' ? 'Rientro' : entries[0].visitKind === 'maintenance' ? 'Manutenzione' : 'Intervento storico';
                const title = entries[0].taskTitle ? ` · ${entries[0].taskTitle}` : '';
                const partial = breakdown.some(person => person.partial) ? ' (parziale)' : '';
                container.append(element('p', `${kind}${title}${partial}: ${duration(personTime)} ore-persona · ${duration(elapsed)} durata effettiva`, 'font-size:13px;color:#374151;margin:4px 0;overflow-wrap:anywhere'));
            }
        }
        if (open.length) {
            container.append(element('p', `Ore parziali, sessioni ancora aperte: ${open.join('; ')}.`, 'color:#92400e;font-weight:700;margin:0 0 10px;overflow-wrap:anywhere'));
        }
        if (!people.length) container.append(element('p', 'Nessuna timbratura disponibile.', 'margin:8px 0;color:#6b7280'));
        for (const [group, groupSessions] of [['lavorazione', work], ['manutenzione', maintenance], ['storici', historical]]) {
        if (group === 'manutenzione' && groupSessions.length) {
            container.append(element('h4', 'Manutenzione · ore separate', 'margin:16px 0 8px;color:#374151'));
        }
        if (group === 'storici' && groupSessions.length) {
            container.append(element('h4', 'Interventi storici non classificati · ore separate', 'margin:16px 0 8px;color:#374151'));
        }
        for (const person of global.TaskWorkSummary.summarize(groupSessions)) {
            const details = element('details', '', 'border:1px solid #e5e7eb;border-radius:12px;margin:10px 0;overflow:hidden;min-width:0;background:#fff');
            const heading = element('summary', '', 'padding:14px;background:#f9fafb;cursor:pointer;display:flex;align-items:center;justify-content:space-between;gap:12px;min-width:0');
            const name = element('strong', person.name, 'min-width:0;overflow-wrap:anywhere;color:#1f2937');
            const total = element('span', '', 'text-align:right;flex-shrink:0');
            total.append(element('strong', global.TaskWorkSummary.duration(person.milliseconds), 'color:#1d4ed8;white-space:nowrap'));
            if (person.partial) total.append(element('span', 'Ore parziali', 'display:block;color:#92400e;font-size:12px;margin-top:3px'));
            heading.append(name, total);
            details.append(heading);
            const content = element('div', '', 'padding:4px 14px 14px;min-width:0');
            for (const item of person.open) {
                content.append(element('p', `${item.taskTitle}: ${item.paused ? 'in pausa' : 'sessione aperta'}`, 'color:#92400e;margin:10px 0;overflow-wrap:anywhere'));
            }
            const interventions = new Map();
            for (const session of groupSessions.filter(item => item.userId === person.userId)) {
                if (!interventions.has(session.taskId)) interventions.set(session.taskId, []);
                interventions.get(session.taskId).push(session);
            }
            const interventionDays = [...interventions].map(([id, entries]) => ({
                id,
                title: entries[0].taskTitle,
                visitKind: entries[0].visitKind || (id === report.rootTaskId ? 'initial' : null),
                days: global.TaskWorkSummary.summarize(entries)[0].days
            }));
            for (const day of person.days) {
                const section = element('section', '', 'border-top:1px solid #e5e7eb;padding:12px 0 0;margin-top:10px;min-width:0');
                const dayHeading = element('h4', '', 'display:flex;justify-content:space-between;align-items:baseline;gap:8px;flex-wrap:wrap;font-size:14px;margin:0 0 10px;color:#374151');
                dayHeading.append(
                    element('span', day.date.split('-').reverse().join('/')),
                    element('span', global.TaskWorkSummary.duration(day.milliseconds), 'color:#1f2937;white-space:nowrap')
                );
                section.append(dayHeading);
                for (const intervention of interventionDays) {
                    const current = intervention.days.find(item => item.date === day.date);
                    if (!current) continue;
                    const group = element('div', '', 'margin:10px 0;min-width:0');
                    const kind = intervention.visitKind === 'maintenance'
                        ? 'Manutenzione'
                        : intervention.visitKind === 'initial' || intervention.id === report.rootTaskId
                            ? 'Intervento iniziale'
                            : intervention.visitKind === 'return' ? 'Rientro' : 'Intervento storico';
                    group.append(element('div', kind, 'font-size:13px;font-weight:700;color:#374151;overflow-wrap:anywhere'));
                    if (intervention.title && intervention.title !== kind) {
                        group.append(element('div', intervention.title, 'font-size:12px;color:#6b7280;margin-top:2px;overflow-wrap:anywhere'));
                    }
                    const intervals = [
                        ...current.work.map(interval => ({ ...interval, label: 'Lavoro' })),
                        ...current.pauses.map(interval => ({ ...interval, label: 'Pausa' }))
                    ].sort((a, b) => a.start - b.start);
                    for (const interval of intervals) {
                        const row = element('div', '', `display:grid;grid-template-columns:minmax(0,1fr) max-content;gap:12px;align-items:baseline;padding:5px 0;font-size:13px;color:${interval.label === 'Pausa' ? '#6b7280' : '#1f2937'}`);
                        const end = interval.end === null ? 'in corso' : global.TaskWorkSummary.time(interval.end);
                        row.append(
                            element('span', interval.label),
                            element('span', `${global.TaskWorkSummary.time(interval.start)}–${end}`, 'font-variant-numeric:tabular-nums;white-space:nowrap;text-align:right')
                        );
                        group.append(row);
                    }
                    section.append(group);
                }
                content.append(section);
            }
            details.append(content);
            container.append(details);
        }
        }
    }

    const requests = new WeakMap();
    async function showIn(container, taskId, onlyTask) {
        const request = {};
        requests.set(container, request);
        container.textContent = 'Caricamento ore effettive...';
        try {
            const report = await load(taskId);
            if (requests.get(container) !== request) return false;
            render(container, report, onlyTask ? taskId : null);
            return true;
        } catch (error) {
            if (requests.get(container) !== request) return false;
            console.error('Errore caricamento ore effettive:', error);
            container.textContent = `Impossibile caricare le ore effettive: ${error.message}`;
            return false;
        }
    }

    let confirming = false;
    function confirm(taskId) {
        if (confirming) return Promise.resolve(false);
        confirming = true;
        return new Promise(resolve => {
            const previousFocus = document.activeElement;
            const overlay = document.createElement('div');
            overlay.style.cssText = 'position:fixed;inset:0;background:#0009;z-index:25000;display:flex;align-items:center;justify-content:center;padding:12px';
            const dialog = document.createElement('section');
            dialog.setAttribute('role', 'dialog');
            dialog.setAttribute('aria-modal', 'true');
            dialog.setAttribute('aria-label', 'Riepilogo ore effettive');
            dialog.style.cssText = 'background:white;color:#1f2937;border-radius:16px;width:min(100%,600px);max-height:90dvh;overflow:auto;padding:20px;box-shadow:0 20px 50px #0004';
            const title = document.createElement('h2');
            title.textContent = 'Riepilogo ore effettive';
            title.style.cssText = 'font-size:18px;font-weight:800;margin:0 0 8px';
            const explanation = document.createElement('p');
            explanation.textContent = 'Intervento iniziale, rientri e manutenzioni · ore nette per dipendente';
            explanation.style.cssText = 'font-size:13px;color:#6b7280;margin:0 0 12px';
            const content = document.createElement('div');
            content.setAttribute('aria-live', 'polite');
            const actions = document.createElement('div');
            actions.style.cssText = 'display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end;margin-top:16px';
            const cancel = document.createElement('button');
            cancel.type = 'button';
            cancel.textContent = 'Annulla';
            cancel.style.cssText = 'padding:10px 14px;border:1px solid #d1d5db;border-radius:8px;background:white';
            const accept = document.createElement('button');
            accept.type = 'button';
            accept.textContent = 'Caricamento...';
            accept.disabled = true;
            accept.style.cssText = 'padding:10px 14px;border:0;border-radius:8px;background:#15803d;color:white;font-weight:700';
            let settled = false;
            function close(value) {
                if (settled) return;
                settled = true;
                confirming = false;
                document.removeEventListener('keydown', onKey);
                overlay.remove();
                if (previousFocus?.isConnected) previousFocus.focus();
                resolve(value);
            }
            function onKey(event) {
                if (event.key === 'Escape') {
                    event.preventDefault();
                    event.stopPropagation();
                    close(false);
                }
            }
            cancel.addEventListener('click', () => close(false));
            accept.addEventListener('click', () => close(true));
            document.addEventListener('keydown', onKey);
            actions.append(cancel, accept);
            dialog.append(title, explanation, content, actions);
            overlay.append(dialog);
            document.body.append(overlay);
            cancel.focus();
            showIn(content, taskId, false).then(loaded => {
                if (settled) return;
                accept.disabled = false;
                accept.textContent = loaded ? 'Conferma 100%' : 'Continua senza riepilogo';
            });
        });
    }

    global.TaskWorkSummaryUI = { load, render, showIn, confirm, withTimeout };
    if (typeof module !== 'undefined') module.exports = global.TaskWorkSummaryUI;
})(typeof window === 'undefined' ? globalThis : window);
