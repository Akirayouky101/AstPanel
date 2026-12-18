(function () {
    let active = null;
    let loading = false;
    let started = false;

    const fields = [
        ['data', 'Data ingresso'], ['data_uscita', 'Data uscita'],
        ['ora_ingresso', 'Ingresso'], ['pausa_inizio', 'Inizio pausa'],
        ['pausa_fine', 'Fine pausa'], ['ora_uscita', 'Uscita'],
        ['pausa_minuti', 'Pausa (minuti)'], ['tipo', 'Tipo'], ['stato', 'Stato'], ['note', 'Note']
    ];

    function element(tag, className, value) {
        const node = document.createElement(tag);
        node.className = className;
        if (value !== undefined) node.textContent = value;
        return node;
    }

    function displayValue(key, value) {
        if (value == null || value === '') return '—';
        const text = String(value);
        if (key === 'data' || key === 'data_uscita') {
            const date = /^(\d{4})-(\d{2})-(\d{2})$/.exec(text);
            return date ? `${date[3]}/${date[2]}/${date[1]}` : text;
        }
        if (['ora_ingresso', 'ora_uscita', 'pausa_inizio', 'pausa_fine'].includes(key)) {
            const time = /^(\d{2}:\d{2})(?::(\d{2})(?:\.\d+)?)?$/.exec(text);
            if (time) return time[2] && time[2] !== '00' ? `${time[1]}:${time[2]}` : time[1];
        }
        return text;
    }

    function schedule(title, value, proposed) {
        const section = element('section', `rounded-xl border p-3 ${
            proposed ? 'border-emerald-200 bg-emerald-50' : 'border-red-200 bg-red-50'}`);
        section.append(element('h3', `mb-2 text-xs font-bold uppercase tracking-wide ${
            proposed ? 'text-emerald-800' : 'text-red-800'}`, title));
        const rows = Array.isArray(value) ? value : value && typeof value === 'object' ? [value] : null;
        if (!rows) {
            section.append(element('p', 'text-sm text-slate-600', 'Dati non disponibili per questo evento.'));
        } else if (!rows.length) {
            section.append(element('p', 'text-sm text-slate-600', 'Nessuna timbratura'));
        } else {
            rows.forEach((row, index) => {
                const item = element('div', 'mb-2 last:mb-0 rounded-lg bg-white p-3');
                if (rows.length > 1) item.append(element('p', 'mb-2 text-xs font-bold text-slate-600', `Turno ${index + 1}`));
                if (!row || typeof row !== 'object' || Array.isArray(row)) {
                    item.append(element('p', 'text-sm text-slate-600', 'Dati del turno non disponibili'));
                } else if (row.missing === true) {
                    item.append(element('p', 'text-sm text-slate-700', `Nessuna timbratura${row.data ? ` · ${displayValue('data', row.data)}` : ''}`));
                } else {
                    const present = fields.filter(([key]) => Object.prototype.hasOwnProperty.call(row, key));
                    if (!present.length) item.append(element('p', 'text-sm text-slate-600', 'Dati del turno non disponibili'));
                    const grid = element('dl', 'grid grid-cols-2 gap-x-3 gap-y-2 text-sm');
                    present.forEach(([key, label]) => {
                        const field = element('div', 'min-w-0');
                        field.append(element('dt', 'text-xs text-slate-500', label));
                        const fieldValue = element('dd', 'font-semibold text-slate-800 break-words', displayValue(key, row[key]));
                        if (row[key] != null && ['ora_ingresso', 'ora_uscita', 'pausa_inizio', 'pausa_fine'].includes(key)) {
                            fieldValue.title = String(row[key]);
                        }
                        field.append(fieldValue);
                        grid.append(field);
                    });
                    item.append(grid);
                }
                section.append(item);
            });
        }
        return section;
    }

    function renderEvent(target, event, proposed) {
        const detail = event.detail || {};
        const proposalDetail = proposed?.detail || {};
        const isShift = detail.shift_index != null;
        const before = detail.before ?? (isShift ? null : proposalDetail.before);
        const after = detail.after ?? (isShift ? null : proposalDetail.after);
        const header = element('div', 'flex flex-wrap items-start justify-between gap-3');
        const info = element('div', 'min-w-0');
        info.append(element('h3', 'font-bold text-slate-900 break-words', event.employee_name || 'Dipendente non disponibile'));
        info.append(element('p', 'mt-1 text-sm text-slate-600', `Giornata: ${displayValue('data', event.day)}`));
        const accepted = event.action === 'accepted';
        header.append(info, element('span', `rounded-full px-3 py-1 text-xs font-bold ${
            accepted ? 'bg-emerald-100 text-emerald-800' : 'bg-red-100 text-red-800'}`,
        accepted ? 'Accettata' : 'Rifiutata'));
        const content = element('div', 'mt-4 rounded-xl border border-slate-200 bg-white p-4');
        content.append(header);
        if (proposalDetail.source) content.append(element('p', 'mt-3 text-sm text-slate-700 break-words', `Allineamento con: ${proposalDetail.source}`));
        if (proposalDetail.reason) content.append(element('p', 'mt-2 text-sm text-slate-700 whitespace-pre-wrap break-words', `Motivo della proposta: ${proposalDetail.reason}`));
        if (!accepted) content.append(element('p', 'mt-2 text-sm text-red-800 whitespace-pre-wrap break-words', `Motivo del rifiuto: ${detail.note || 'Non disponibile'}`));
        if (Number.isInteger(detail.shift_index) && detail.shift_index >= 0) {
            content.append(element('p', 'mt-2 text-xs font-bold text-slate-600', `Turno ${detail.shift_index + 1}`));
        }
        const comparison = element('div', 'mt-4 grid grid-cols-1 md:grid-cols-2 gap-3');
        comparison.append(schedule('Orario precedente', before, false));
        comparison.append(schedule(accepted ? 'Orario accettato' : 'Orario proposto', after, true));
        content.append(comparison);
        target.replaceChildren(content);
    }

    function setup(onAccepted) {
        const dialog = document.createElement('dialog');
        dialog.id = 'attendanceOfficeEventModal';
        dialog.className = 'rounded-2xl shadow-2xl p-6 w-[calc(100%_-_2rem)] max-w-3xl max-h-[90vh] overflow-y-auto bg-slate-50 text-slate-900';
        dialog.style.scrollbarWidth = 'none';
        dialog.setAttribute('aria-labelledby', 'attendanceOfficeEventTitle');
        dialog.addEventListener('cancel', event => event.preventDefault());
        const title = document.createElement('h2');
        title.id = 'attendanceOfficeEventTitle';
        title.className = 'text-xl font-bold text-slate-900';
        title.textContent = 'Risposta del dipendente';
        const text = document.createElement('div');
        const error = document.createElement('p');
        error.className = 'hidden mt-3 text-red-700';
        error.setAttribute('role', 'alert');
        const button = document.createElement('button');
        button.type = 'button';
        button.className = 'mt-5 bg-blue-700 hover:bg-blue-800 text-white font-bold rounded-lg px-5 py-3';
        button.textContent = 'Ho letto';
        dialog.append(title, text, error, button);
        document.body.appendChild(dialog);
        const banner = document.createElement('p');
        banner.setAttribute('role', 'alert');
        banner.className = 'hidden fixed bottom-4 right-4 z-50 bg-red-100 text-red-900 rounded p-3';
        document.body.appendChild(banner);
        const scrollbarStyle = document.createElement('style');
        scrollbarStyle.textContent = '#attendanceOfficeEventModal::-webkit-scrollbar { display: none; }';
        document.body.appendChild(scrollbarStyle);

        async function load() {
            if (loading || active || document.hidden) return;
            loading = true;
            try {
                const { data, error: failure } = await window.supabaseClient.rpc('unread_attendance_proposal_events', {
                    p_employee_only: false
                });
                if (failure) throw failure;
                if (!Array.isArray(data)) throw new Error('Risposta avvisi non valida.');
                banner.classList.add('hidden');
                if (data.length) {
                    const event = data[0];
                    const result = await window.supabaseClient.from('attendance_proposal_events')
                        .select('detail').eq('proposal_id', event.proposal_id).eq('action', 'proposed')
                        .lt('id', event.event_id).order('id', { ascending: false }).limit(1).maybeSingle();
                    if (result.error) throw result.error;
                    active = event;
                    renderEvent(text, event, result.data);
                    error.classList.add('hidden');
                    dialog.showModal();
                    if (active.action === 'accepted' && onAccepted) {
                        Promise.resolve().then(() => onAccepted()).catch(failure => {
                            console.error('Errore aggiornamento orari dopo accettazione:', failure);
                            banner.textContent = 'Impossibile aggiornare gli orari: ' + failure.message;
                            banner.classList.remove('hidden');
                        });
                    }
                }
            } catch (failure) {
                if (!dialog.open) active = null;
                console.error('Errore caricamento avvisi orari:', failure);
                banner.textContent = 'Impossibile caricare gli avvisi orari: ' + failure.message;
                banner.classList.remove('hidden');
            } finally { loading = false; }
        }
        button.addEventListener('click', async () => {
            if (!active) return;
            button.disabled = true;
            try {
                const { error: failure } = await window.supabaseClient.rpc('acknowledge_attendance_proposal_event', {
                    p_event_id: active.event_id
                });
                if (failure) throw failure;
                active = null;
                dialog.close();
                await load();
            } catch (failure) {
                error.textContent = 'Impossibile confermare l’avviso: ' + failure.message;
                error.classList.remove('hidden');
            } finally { button.disabled = false; }
        });
        document.addEventListener('visibilitychange', () => { if (!document.hidden) load(); });
        load();
        setInterval(load, 30000);
    }

    window.AttendanceOfficeAlerts = {
        start({ onAccepted } = {}) {
            if (started) return;
            started = true;
            setup(onAccepted);
        }
    };
})();
