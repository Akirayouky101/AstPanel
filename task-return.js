(function (global) {
    'use strict';

    const closed = new Set(['completato', 'completata', 'annullato', 'annullata']);
    const isOpen = task => !closed.has(String(task.stato || 'da_fare').toLowerCase());
    const canMaintain = task => ['completato', 'completata'].includes(String(task.stato || '').toLowerCase());
    const kindFor = task => isOpen(task) ? 'return' : canMaintain(task) ? 'maintenance' : null;
    const check = result => { if (result.error) throw result.error; return result.data; };
    const isoToday = () => {
        const now = new Date();
        return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
    };

    async function resolveRoot(client, id) {
        const seen = new Set();
        while (id) {
            if (seen.has(id)) throw new Error('Collegamento circolare tra lavorazioni: correggi i collegamenti nella scheda.');
            seen.add(id);
            const task = check(await client.from('tasks').select('*').eq('id', id).single());
            if (!task) throw new Error('Lavorazione principale non trovata: verifica il collegamento nella scheda.');
            if (!task.parent_task_id) return task;
            id = task.parent_task_id;
        }
        throw new Error('Lavorazione principale non trovata: verifica il collegamento nella scheda.');
    }

    function payload(root, days, selected, note, title = '', kind = 'return') {
        if (!root?.id) throw new Error('Lavorazione principale non trovata: verifica il collegamento nella scheda.');
        if (!root.client_id) throw new Error('Cliente mancante nella lavorazione principale: associalo nella scheda e riprova.');
        if (!['return', 'maintenance'].includes(kind)) throw new Error('Tipo intervento non valido.');
        if (kindFor(root) !== kind) {
            throw new Error(kindFor(root) === 'maintenance'
                ? 'La principale è completata: usa Programma manutenzione.'
                : kindFor(root) === 'return' ? 'La principale è aperta: usa Programma rientro.'
                : 'La principale è annullata: non è possibile programmare interventi.');
        }
        if (!Array.isArray(days) || !days.length || days.length > 367) throw new Error('Seleziona da 1 a 367 giornate.');
        const seen = new Set();
        const time = /^([01]\d|2[0-3]):[0-5]\d$/;
        const schedules = days.map(day => {
            const date = String(day.data || '');
            const parsed = /^\d{4}-\d{2}-\d{2}$/.test(date) ? new Date(`${date}T00:00:00Z`) : null;
            if (!parsed || Number.isNaN(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== date) {
                throw new Error('Inserisci una data valida.');
            }
            if (seen.has(date)) throw new Error('La stessa giornata è stata selezionata più volte.');
            seen.add(date);
            const start = day.ora_inizio || '', end = day.ora_fine || '';
            if ((start || end) && (!time.test(start) || !time.test(end) || start >= end)) {
                throw new Error(`Inserisci un intervallo orario valido per il ${date.split('-').reverse().join('/')}.`);
            }
            return { data: date, ora_inizio: start, ora_fine: end, giornata_intera: false };
        }).sort((a, b) => a.data.localeCompare(b.data));
        if ((Date.parse(`${schedules.at(-1).data}T00:00:00Z`) - Date.parse(`${schedules[0].data}T00:00:00Z`)) / 86400000 > 366) {
            throw new Error('Le giornate devono essere comprese in un intervallo di massimo 366 giorni.');
        }
        if (!selected.length || selected.length > 50 || new Set(selected).size !== selected.length) {
            throw new Error('Seleziona da 1 a 50 assegnatari disponibili.');
        }
        if (note.length > 10000) throw new Error('Nota troppo lunga.');
        if (title.length > 255) throw new Error('Titolo troppo lungo.');
        return {
            titolo: title.trim() || `${kind === 'maintenance' ? 'Manutenzione' : 'Rientro'} - ${root.titolo || 'Lavorazione'}`.slice(0, 255),
            descrizione: note, categoria: '', cliente_id: root.client_id, priorita: 'media', visit_kind: kind,
            data_inizio: schedules[0].data, scadenza: schedules.at(-1).data, giornate: schedules,
            dipendenti: selected, materiali: [], preventivi: [], parent_task_id: root.id
        };
    }

    async function open({ taskId = null, date = '', onSaved = () => {}, kind = null, returnTo = null } = {}) {
        if (kind && !['return', 'maintenance'].includes(kind)) throw new Error('Tipo intervento non valido.');
        const client = global.supabaseClient;
        if (!client) throw new Error('Database non disponibile.');
        const modal = document.createElement('dialog');
        modal.className = 'task-schedule';
        modal.setAttribute('aria-label', 'Programma intervento');
        modal.innerHTML = `
          <style>
            .task-schedule{border:0;border-radius:20px;padding:0;width:min(94vw,760px);max-width:760px;max-height:92dvh;box-shadow:0 20px 60px #0f172a55;color:#1f2937}
            .task-schedule::backdrop{background:#0f172a99}.task-schedule *{box-sizing:border-box}
            .task-schedule form{font:14px system-ui;max-height:92dvh;overflow:auto;background:#fff}
            .schedule-head{padding:22px 24px;color:white;background:linear-gradient(120deg,#2563eb,#4f46e5)}
            .task-schedule[data-kind=maintenance] .schedule-head{background:linear-gradient(120deg,#7c3aed,#a21caf)}
            .schedule-head h2{font-size:21px;font-weight:700;margin:0 0 6px}.schedule-head p{margin:4px 0}
            .schedule-body{display:grid;gap:16px;padding:22px 24px}.schedule-body label,.schedule-body legend{font-weight:600;color:#374151}
            .schedule-body input:not([type=checkbox]),.schedule-body textarea,.schedule-body select{display:block;width:100%;margin-top:5px;border:1px solid #d1d5db;border-radius:10px;padding:9px;color:#111827;background:white;font:inherit}
            .schedule-calendar{border:1px solid #e5e7eb;border-radius:14px;padding:14px}.schedule-month{display:flex;align-items:center;justify-content:space-between;font-weight:700;text-transform:capitalize}
            .schedule-calendar button,.schedule-secondary{border:1px solid #d1d5db;background:white;border-radius:9px;padding:7px 10px;cursor:pointer}
            .schedule-grid{display:grid;grid-template-columns:repeat(7,minmax(0,1fr));gap:4px;text-align:center;margin-top:8px}.schedule-grid span{font-size:12px;color:#6b7280;padding:7px 0}
            .schedule-grid button{border:0;padding:8px 0}.schedule-grid button[aria-pressed=true]{background:#2563eb;color:#fff;font-weight:700}
            .schedule-days{display:grid;gap:8px}.schedule-day{display:grid;grid-template-columns:minmax(115px,1fr) minmax(0,2fr) auto;gap:8px;align-items:start;background:#f8fafc;padding:10px;border-radius:10px}
            .schedule-day>strong{padding-top:10px}.schedule-day label{font-size:12px}.schedule-users{display:flex;flex-wrap:wrap;gap:8px;max-height:160px;overflow:auto}.schedule-users label{background:#f3f4f6;border-radius:8px;padding:8px;font-weight:500}
            .schedule-footer{position:sticky;bottom:0;background:#fff;border-top:1px solid #e5e7eb;padding:14px 24px;display:flex;justify-content:flex-end;gap:10px}
            .schedule-primary{border:0;border-radius:10px;background:#2563eb;color:white;font-weight:700;padding:10px 16px;cursor:pointer}.task-schedule[data-kind=maintenance] .schedule-primary{background:#7c3aed}.schedule-primary:disabled{opacity:.5}
            .schedule-error{color:#b91c1c;margin:0}.schedule-common{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:10px;align-items:start}.schedule-common>button{margin-top:24px}
            .schedule-time-pair{min-width:0}.schedule-time-fields{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}.schedule-time-field{min-width:0}
            .schedule-time-field label{display:block}.schedule-time-input{position:relative}.schedule-body .schedule-time-input input{padding-right:38px;font-variant-numeric:tabular-nums}
            .schedule-time-toggle{position:absolute;right:3px;top:3px;bottom:3px;width:32px;display:grid;place-items:center;border:0;border-radius:7px;background:transparent;color:#475569;cursor:pointer}
            .schedule-time-toggle:hover,.schedule-time-toggle[aria-expanded=true]{background:#e8efff;color:#1d4ed8}.schedule-time-toggle svg{width:18px;height:18px}
            .schedule-time-panel{position:fixed;z-index:20;width:252px;max-width:calc(94vw - 16px);padding:10px;border:1px solid #d1d5db;border-radius:12px;background:#fff;box-shadow:0 12px 30px #0f172a33}
            .schedule-time-panel[hidden]{display:none}.schedule-time-columns{display:grid;grid-template-columns:1fr 1fr;gap:8px}.schedule-time-column>strong{display:block;margin-bottom:5px;font-size:12px;color:#475569}
            .schedule-time-options{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:3px;max-height:min(150px,calc(92dvh - 120px));overflow:auto;overscroll-behavior:contain}
            .schedule-time-option{border:0;border-radius:6px;padding:5px 2px;background:#f1f5f9;color:#334155;cursor:pointer;font:inherit;font-size:12px;font-variant-numeric:tabular-nums}
            .schedule-time-option:hover{background:#dbeafe}.schedule-time-option[aria-pressed=true]{background:#2563eb;color:#fff;font-weight:700}
            .schedule-time-quick{display:grid;grid-template-columns:repeat(4,1fr);gap:3px;margin-top:8px}
            .task-schedule[data-kind=maintenance] .schedule-time-option[aria-pressed=true]{background:#7c3aed}
            .schedule-time-toggle:focus-visible,.schedule-time-option:focus-visible{outline:2px solid #2563eb;outline-offset:2px}
            .schedule-time-status{font-size:12px;margin:6px 0 0;color:#475569}.schedule-time-status.is-error{color:#b91c1c}.schedule-time-field input[aria-invalid=true]{border-color:#b91c1c}
            @media(max-width:560px){
              .task-schedule{position:fixed;top:var(--schedule-top,0px);left:0;right:0;bottom:auto;margin:0 auto;width:100%;max-width:100%;max-height:min(100dvh,var(--schedule-height,100dvh));border-radius:0}
              .task-schedule form{max-height:min(100dvh,var(--schedule-height,100dvh))}
              .schedule-head,.schedule-body{padding:16px}.schedule-body>*{min-width:0}
              .schedule-day{grid-template-columns:minmax(0,1fr) auto}.schedule-day>strong{grid-column:1/-1;padding-top:0}
              .schedule-body input:not([type=checkbox]),.schedule-body textarea,.schedule-body select{font-size:16px}
              .schedule-footer{padding:10px 16px max(10px,env(safe-area-inset-bottom))}
            }
            @media(max-width:390px){.schedule-common{grid-template-columns:1fr}.schedule-common>button{justify-self:start;margin-top:0}}
          </style>
          <form>
            <div class="schedule-head"><h2 id="return-action">Programma intervento</h2><p id="return-root-summary">Caricamento lavorazione…</p><p id="return-client"></p></div>
            <div class="schedule-body">
              <label id="return-root-label">Lavorazione principale<select id="return-root"></select></label>
              <label>Titolo dell'intervento<input id="return-title" type="text" maxlength="255" placeholder="Es. Verifica finale"></label>
              <section class="schedule-calendar" aria-label="Seleziona giornate">
                <div class="schedule-month"><button type="button" id="return-prev" aria-label="Mese precedente">‹</button><span id="return-month"></span><button type="button" id="return-next" aria-label="Mese successivo">›</button></div>
                <div id="return-calendar" class="schedule-grid"></div>
              </section>
              <div><strong>Orario comune per tutte le giornate</strong><div class="schedule-common"><div id="return-common-time"></div><button type="button" id="return-apply-time" class="schedule-secondary">Applica a tutte</button></div></div>
              <section><strong>Giornate selezionate</strong><div id="return-days" class="schedule-days"></div></section>
              <fieldset style="border:1px solid #e5e7eb;border-radius:12px;padding:12px"><legend>Assegnatari</legend><div id="return-users" class="schedule-users"></div></fieldset>
              <label>Nota facoltativa<textarea id="return-note" maxlength="10000" rows="2"></textarea></label>
              <p id="return-error" class="schedule-error" role="alert"></p>
            </div>
            <footer class="schedule-footer"><button type="button" id="return-close" class="schedule-secondary">Annulla</button><button type="submit" id="return-save" class="schedule-primary" disabled>Programma</button></footer>
          </form>`;
        document.body.appendChild(modal);
        const find = id => modal.querySelector(`#${id}`);
        const form = modal.querySelector('form'), save = find('return-save'), errorBox = find('return-error');
        const rootSelect = find('return-root'), userBox = find('return-users');
        const selectedDays = new Map();
        const commonSchedule = { ora_inizio: '', ora_fine: '' };
        let dayTimePairs = [];
        const initialDate = /^\d{4}-\d{2}-\d{2}$/.test(date) ? date : isoToday();
        let month = new Date(`${initialDate}T12:00:00`);
        month = new Date(month.getFullYear(), month.getMonth(), 1);
        if (date) selectedDays.set(date, { ora_inizio: '', ora_fine: '' });
        let currentRoot = null, currentKind = kind, pending = null, saving = false;
        const viewport = global.visualViewport;
        const fitViewport = () => {
            if (!viewport) return;
            modal.style.setProperty('--schedule-top', `${viewport.offsetTop}px`);
            modal.style.setProperty('--schedule-height', `${viewport.height}px`);
        };
        if (viewport) {
            viewport.addEventListener('resize', fitViewport);
            viewport.addEventListener('scroll', fitViewport);
            global.addEventListener('resize', fitViewport);
            fitViewport();
        }
        const showError = error => { errorBox.textContent = error?.message || String(error); };
        const close = () => {
            if (saving) return;
            if (pending && !global.confirm('Esito non confermato. Verifica la lavorazione prima di creare un altro intervento. Chiudere?')) return;
            modal.close();
        };
        const previousDisplay = returnTo?.style.display;
        modal.addEventListener('close', () => {
            if (viewport) {
                viewport.removeEventListener('resize', fitViewport);
                viewport.removeEventListener('scroll', fitViewport);
                global.removeEventListener('resize', fitViewport);
            }
            modal.remove();
            if (returnTo?.isConnected) { returnTo.style.display = previousDisplay; returnTo.removeAttribute('aria-hidden'); }
        });
        modal.addEventListener('cancel', event => { event.preventDefault(); close(); });
        find('return-close').addEventListener('click', close);
        if (returnTo) { returnTo.style.display = 'none'; returnTo.setAttribute('aria-hidden', 'true'); }
        try { modal.showModal(); } catch (error) {
            if (viewport) {
                viewport.removeEventListener('resize', fitViewport);
                viewport.removeEventListener('scroll', fitViewport);
                global.removeEventListener('resize', fitViewport);
            }
            modal.remove();
            if (returnTo?.isConnected) { returnTo.style.display = previousDisplay; returnTo.removeAttribute('aria-hidden'); }
            throw error;
        }

        let pairSequence = 0, closePicker = null;
        form.addEventListener('scroll', () => { if (closePicker) closePicker(); });
        modal.addEventListener('click', event => { if (closePicker && !event.target.closest('.schedule-time-field')) closePicker(); });
        function createTimePair(schedule, context) {
            const pair = document.createElement('div'); pair.className = 'schedule-time-pair';
            const fields = document.createElement('div'); fields.className = 'schedule-time-fields';
            const status = document.createElement('p'); status.className = 'schedule-time-status';
            status.id = `schedule-time-status-${++pairSequence}`;
            status.setAttribute('aria-live', 'polite');
            const inputs = [];
            const timePattern = /^([01]\d|2[0-3]):[0-5]\d$/;
            function validate() {
                const start = schedule.ora_inizio, end = schedule.ora_fine;
                let message = '';
                if ((start || end) && (!timePattern.test(start) || !timePattern.test(end))) {
                    message = 'Inserisci entrambi gli orari nel formato 24 ore, ad esempio 08:30.';
                } else if (start && start >= end) {
                    message = 'La fine deve essere successiva all’inizio.';
                }
                status.className = `schedule-time-status${message ? ' is-error' : ''}`;
                if (!message && start && end) {
                    const minutes = value => Number(value.slice(0, 2)) * 60 + Number(value.slice(3));
                    const duration = minutes(end) - minutes(start);
                    status.textContent = `Durata: ${Math.floor(duration / 60)} h ${String(duration % 60).padStart(2, '0')} min`;
                } else status.textContent = message;
                inputs.forEach(input => input.setAttribute('aria-invalid', String(Boolean(message))));
                return !message;
            }
            for (const [key, caption] of [['ora_inizio', 'Inizio'], ['ora_fine', 'Fine']]) {
                const field = document.createElement('div'); field.className = 'schedule-time-field';
                const label = document.createElement('label'); label.textContent = caption;
                const input = document.createElement('input'); input.type = 'text'; input.autocomplete = 'off';
                input.placeholder = 'HH:MM'; input.maxLength = 5; input.value = schedule[key];
                input.setAttribute('aria-label', `${caption} ${context}`);
                input.setAttribute('aria-describedby', status.id);
                input.addEventListener('input', () => {
                    if (/^\d{4}$/.test(input.value)) input.value = `${input.value.slice(0, 2)}:${input.value.slice(2)}`;
                    schedule[key] = input.value; validate();
                });
                inputs.push(input); field.appendChild(label);
                const inputWrap = document.createElement('div'); inputWrap.className = 'schedule-time-input';
                const inputId = `${status.id}-${key}`;
                input.id = inputId; label.setAttribute('for', inputId);
                const toggle = document.createElement('button'); toggle.type = 'button'; toggle.className = 'schedule-time-toggle';
                toggle.setAttribute('aria-label', `Apri selettore ${caption.toLowerCase()} ${context}`);
                toggle.setAttribute('aria-expanded', 'false'); toggle.setAttribute('aria-haspopup', 'dialog');
                toggle.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><circle cx="12" cy="12" r="9"></circle><path d="M12 7v5l3 2"></path></svg>';
                inputWrap.append(input, toggle); field.appendChild(inputWrap);
                const panel = document.createElement('div'); panel.className = 'schedule-time-panel';
                panel.hidden = true; panel.setAttribute('role', 'dialog');
                panel.setAttribute('aria-label', `Selettore ${caption.toLowerCase()} ${context}`);
                const columns = document.createElement('div'); columns.className = 'schedule-time-columns';
                const buttons = [[], []], shortcuts = [];
                let selectedHour = 8, selectedMinute = 0;
                function refreshOptions() {
                    [selectedHour, selectedMinute].forEach((selected, column) => buttons[column].forEach((button, index) => {
                        button.setAttribute('aria-pressed', String(index === selected));
                        button.tabIndex = index === selected ? 0 : -1;
                    }));
                    shortcuts.forEach(({ button, value }) => button.setAttribute('aria-pressed', String(value === selectedMinute)));
                }
                const closePanel = () => {
                    panel.hidden = true; toggle.setAttribute('aria-expanded', 'false');
                    if (closePicker === closePanel) closePicker = null;
                };
                const chooseMinute = value => {
                    selectedMinute = value;
                    input.value = `${String(selectedHour).padStart(2, '0')}:${String(value).padStart(2, '0')}`;
                    schedule[key] = input.value; validate(); closePanel(); toggle.focus();
                };
                for (const [column, name, count] of [[0, 'Ore', 24], [1, 'Minuti', 60]]) {
                    const group = document.createElement('div'); group.className = 'schedule-time-column';
                    const heading = document.createElement('strong'); heading.textContent = name;
                    const options = document.createElement('div'); options.className = 'schedule-time-options';
                    options.setAttribute('role', 'group'); options.setAttribute('aria-label', `${name} ${caption.toLowerCase()} ${context}`);
                    for (let value = 0; value < count; value++) {
                        const button = document.createElement('button'); button.type = 'button'; button.className = 'schedule-time-option';
                        button.textContent = String(value).padStart(2, '0');
                        button.setAttribute('aria-label', `${button.textContent} ${name.toLowerCase()} ${caption.toLowerCase()} ${context}`);
                        button.addEventListener('click', () => {
                            if (column === 0) { selectedHour = value; refreshOptions(); }
                            else chooseMinute(value);
                        });
                        button.addEventListener('keydown', event => {
                            const offsets = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -3, ArrowDown: 3 };
                            let next = value;
                            if (event.key === 'Home') next = 0;
                            else if (event.key === 'End') next = count - 1;
                            else if (event.key in offsets) next = Math.max(0, Math.min(count - 1, value + offsets[event.key]));
                            else return;
                            event.preventDefault(); buttons[column].forEach((item, index) => { item.tabIndex = index === next ? 0 : -1; });
                            buttons[column][next].focus();
                        });
                        buttons[column].push(button); options.appendChild(button);
                    }
                    group.append(heading, options); columns.appendChild(group);
                }
                panel.addEventListener('keydown', event => {
                    if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); closePanel(); toggle.focus(); }
                });
                toggle.addEventListener('click', () => {
                    if (!panel.hidden) { closePanel(); return; }
                    if (closePicker) closePicker();
                    const value = timePattern.test(input.value) ? input.value : '08:00';
                    [selectedHour, selectedMinute] = value.split(':').map(Number);
                    refreshOptions(); panel.hidden = false; toggle.setAttribute('aria-expanded', 'true'); closePicker = closePanel;
                    const bounds = modal.getBoundingClientRect(), anchor = inputWrap.getBoundingClientRect(), rect = panel.getBoundingClientRect();
                    const left = Math.max(bounds.left + 8, Math.min(anchor.left, bounds.right - rect.width - 8));
                    const top = anchor.bottom + rect.height + 8 <= bounds.bottom ? anchor.bottom + 4 : Math.max(bounds.top + 8, anchor.top - rect.height - 4);
                    panel.style.left = `${left}px`; panel.style.top = `${top}px`;
                    buttons[0][selectedHour].focus({ preventScroll: true });
                    columns.children[0].children[1].scrollTop = buttons[0][selectedHour].offsetTop - columns.children[0].children[1].offsetTop;
                    columns.children[1].children[1].scrollTop = buttons[1][selectedMinute].offsetTop - columns.children[1].children[1].offsetTop;
                });
                const quick = document.createElement('div'); quick.className = 'schedule-time-quick';
                quick.setAttribute('role', 'group'); quick.setAttribute('aria-label', `Minuti frequenti ${caption.toLowerCase()} ${context}`);
                for (const value of [0, 15, 30, 45]) {
                    const button = document.createElement('button'); button.type = 'button'; button.className = 'schedule-time-option';
                    button.textContent = String(value).padStart(2, '0');
                    button.setAttribute('aria-label', `${button.textContent} minuti, scelta rapida ${caption.toLowerCase()} ${context}`);
                    button.addEventListener('click', () => chooseMinute(value));
                    shortcuts.push({ button, value }); quick.appendChild(button);
                }
                panel.append(columns, quick); field.appendChild(panel); fields.appendChild(field);
            }
            pair.append(fields, status);
            validate();
            return { element: pair, validate };
        }
        const commonTimePair = createTimePair(commonSchedule, 'orario comune');
        find('return-common-time').appendChild(commonTimePair.element);

        function renderDays() {
            const box = find('return-days');
            box.replaceChildren();
            dayTimePairs = [];
            if (!selectedDays.size) { box.textContent = 'Seleziona almeno una giornata nel calendario.'; return; }
            for (const [day, schedule] of [...selectedDays].sort(([a], [b]) => a.localeCompare(b))) {
                const row = document.createElement('div'); row.className = 'schedule-day';
                const text = document.createElement('strong');
                text.textContent = new Date(`${day}T12:00:00`).toLocaleDateString('it-IT', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' });
                row.appendChild(text);
                const timePair = createTimePair(schedule, day);
                dayTimePairs.push(timePair);
                row.appendChild(timePair.element);
                const remove = document.createElement('button'); remove.type = 'button'; remove.className = 'schedule-secondary';
                remove.textContent = 'Rimuovi'; remove.setAttribute('aria-label', `Rimuovi ${day}`);
                remove.addEventListener('click', () => { selectedDays.delete(day); renderCalendar(); renderDays(); });
                row.appendChild(remove); box.appendChild(row);
            }
        }
        function renderCalendar() {
            find('return-month').textContent = month.toLocaleDateString('it-IT', { month: 'long', year: 'numeric' });
            const grid = find('return-calendar'); grid.replaceChildren();
            for (const name of ['Lun', 'Mar', 'Mer', 'Gio', 'Ven', 'Sab', 'Dom']) {
                const span = document.createElement('span'); span.textContent = name; grid.appendChild(span);
            }
            for (let i = 0; i < (month.getDay() + 6) % 7; i++) grid.appendChild(document.createElement('span'));
            const total = new Date(month.getFullYear(), month.getMonth() + 1, 0).getDate();
            for (let day = 1; day <= total; day++) {
                const key = `${month.getFullYear()}-${String(month.getMonth() + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
                const button = document.createElement('button'); button.type = 'button'; button.textContent = day;
                button.setAttribute('aria-label', new Date(`${key}T12:00:00`).toLocaleDateString('it-IT', { day: 'numeric', month: 'long', year: 'numeric' }));
                button.setAttribute('aria-pressed', String(selectedDays.has(key)));
                button.addEventListener('click', () => {
                    if (selectedDays.has(key)) selectedDays.delete(key);
                    else selectedDays.set(key, { ...commonSchedule });
                    renderCalendar(); renderDays();
                });
                grid.appendChild(button);
            }
        }
        find('return-prev').addEventListener('click', () => { month = new Date(month.getFullYear(), month.getMonth() - 1, 1); renderCalendar(); });
        find('return-next').addEventListener('click', () => { month = new Date(month.getFullYear(), month.getMonth() + 1, 1); renderCalendar(); });
        find('return-apply-time').addEventListener('click', () => {
            if (!commonTimePair.validate()) return;
            for (const schedule of selectedDays.values()) {
                schedule.ora_inizio = commonSchedule.ora_inizio; schedule.ora_fine = commonSchedule.ora_fine;
            }
            renderDays();
        });
        renderCalendar(); renderDays();

        try {
            let users;
            try { users = check(await client.from('users').select('id,nome,cognome,ruolo,stato').order('nome')) || []; }
            catch (error) { throw new Error(`Impossibile caricare gli assegnatari: ${error.message || error}. Verifica accesso e connessione.`); }
            const eligible = users.filter(user => ['dipendente', 'tecnico', 'titolare', 'segreteria', 'esterno'].includes(String(user.ruolo).toLowerCase()));
            let roots = [];
            if (taskId) {
                roots = [await resolveRoot(client, taskId)];
                find('return-root-label').hidden = true;
            } else {
                for (let offset = 0; ; offset += 500) {
                    const page = check(await client.from('tasks').select('*').is('parent_task_id', null)
                        .order('titolo').order('id').range(offset, offset + 499)) || [];
                    roots.push(...page.filter(root => kindFor(root)));
                    if (page.length < 500) break;
                }
            }
            if (!roots.length) throw new Error('Nessuna lavorazione principale aperta o completata disponibile.');
            roots.forEach(root => {
                const option = document.createElement('option'); option.value = root.id;
                option.textContent = `${root.titolo || 'Lavorazione'}${root.codice_lavorazione ? ` · ${root.codice_lavorazione}` : ''} · ${kindFor(root) === 'maintenance' ? 'chiusa' : 'aperta'}`;
                rootSelect.appendChild(option);
            });
            let generation = 0;
            async function chooseRoot() {
                const currentGeneration = ++generation;
                save.disabled = true; currentRoot = null; errorBox.textContent = '';
                const root = roots.find(item => item.id === rootSelect.value);
                if (!root) throw new Error('Lavorazione principale non trovata: selezionala di nuovo.');
                find('return-root-summary').textContent = `${root.titolo || 'Lavorazione'}${root.codice_lavorazione ? ` · ${root.codice_lavorazione}` : ''}`;
                find('return-client').textContent = '';
                currentKind = kindFor(root);
                if (!currentKind) throw new Error('La principale è annullata: non è possibile programmare interventi.');
                if (!root.client_id) throw new Error('Cliente mancante nella lavorazione principale: associalo nella scheda e riprova.');
                const action = currentKind === 'maintenance' ? 'Programma manutenzione' : 'Programma rientro';
                modal.dataset.kind = currentKind; modal.setAttribute('aria-label', action);
                find('return-action').textContent = action; save.textContent = action;
                find('return-client').textContent = 'Caricamento cliente…';
                const previous = taskId && taskId !== root.id ? check(await client.from('tasks').select('*').eq('id', taskId).single()) :
                    (check(await client.from('tasks').select('*').eq('parent_task_id', root.id).lte('data_inizio', initialDate)
                        .order('data_inizio', { ascending: false }).limit(1)) || [])[0] || root;
                const [clientResult, assignmentResult] = await Promise.all([
                    client.from('clients').select('ragione_sociale,nome,cognome').eq('id', root.client_id).maybeSingle(),
                    client.from('task_assignments').select('user_id').eq('task_id', previous.id)
                ]);
                let customer, assignments;
                try { customer = check(clientResult); }
                catch (error) { throw new Error(`Impossibile caricare il cliente associato: ${error.message || error}. Verifica accesso e connessione.`); }
                try { assignments = check(assignmentResult) || []; }
                catch (error) { throw new Error(`Impossibile caricare gli assegnatari precedenti: ${error.message || error}. Verifica accesso e connessione.`); }
                if (currentGeneration !== generation) return;
                if (!customer) throw new Error('Cliente associato non trovato o non accessibile: verifica il cliente della principale.');
                currentRoot = root;
                find('return-client').textContent = `Cliente: ${customer.ragione_sociale || [customer.nome, customer.cognome].filter(Boolean).join(' ') || 'Senza nome'}`;
                const previousIds = new Set(assignments.map(item => item.user_id));
                if (!previousIds.size && previous.assigned_user_id) previousIds.add(previous.assigned_user_id);
                userBox.replaceChildren();
                eligible.forEach(user => {
                    const label = document.createElement('label'); const input = document.createElement('input');
                    input.type = 'checkbox'; input.value = user.id; input.checked = previousIds.has(user.id);
                    label.append(input, document.createTextNode(` ${user.nome || ''} ${user.cognome || ''}`)); userBox.appendChild(label);
                });
                if (!eligible.length) userBox.textContent = 'Nessun assegnatario disponibile: verifica gli utenti abilitati.';
                else if ([...previousIds].some(id => !eligible.some(user => user.id === id))) {
                    const warning = document.createElement('p'); warning.textContent = 'Alcuni assegnatari precedenti non sono disponibili: controlla la selezione.'; userBox.appendChild(warning);
                }
                save.disabled = !eligible.length;
            }
            rootSelect.addEventListener('change', () => chooseRoot().catch(showError));
            form.addEventListener('submit', async event => {
                event.preventDefault();
                if (saving) return;
                try {
                    if (!pending) {
                        if (!dayTimePairs.map(pair => pair.validate()).every(Boolean)) {
                            throw new Error('Correggi gli orari indicati nelle giornate selezionate.');
                        }
                        const days = [...selectedDays].map(([data, schedule]) => ({ data, ...schedule }));
                        const values = payload(currentRoot, days, [...userBox.querySelectorAll('input:checked')].map(input => input.value),
                            find('return-note').value.trim(), find('return-title').value, currentKind);
                        pending = { id: crypto.randomUUID(), values };
                        form.querySelectorAll('input,textarea,select,button:not(#return-save):not(#return-close)').forEach(element => { element.disabled = true; });
                    }
                    saving = true; save.disabled = true; errorBox.textContent = '';
                    check(await client.rpc('admin_create_task', { p_id: pending.id, p_data: pending.values }));
                    pending = null; modal.close();
                    try { await onSaved(); }
                    catch (refreshError) { global.alert(`Intervento salvato, ma aggiornamento non riuscito: ${refreshError.message || refreshError}`); }
                } catch (error) {
                    showError(error);
                    if (pending) save.textContent = 'Riprova lo stesso salvataggio';
                } finally { saving = false; save.disabled = false; }
            });
            await chooseRoot();
        } catch (error) { showError(error); }
    }

    global.TaskReturn = { open, isOpen, canMaintain, kindFor, resolveRoot, payload };
    if (typeof module !== 'undefined') module.exports = global.TaskReturn;
})(typeof window === 'undefined' ? globalThis : window);
