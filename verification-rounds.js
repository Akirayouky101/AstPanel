let visibleVerificationFolders = new Set();
let activeVerificationRoundError = '';
const savingVerificationFolders = new Set();
async function loadActiveVerificationRound() {
    if (!gestoreTornate) return;
    const { data, error } = await sbClient.from('verifiche_visible_folders').select('group_id');
    activeVerificationRoundError = '';
    if (error) {
        console.error('Tornata attiva:', error);
        activeVerificationRoundError = 'Impossibile leggere le cartelle visibili. Applicare migrations/add-verifiche-visible-folders.sql. ' + error.message;
    } else visibleVerificationFolders = new Set((data || []).map(row => row.group_id));
}

function renderActiveVerificationRound() {
    const panel = document.getElementById('activeRoundPanel');
    if (!panel || !gestoreTornate) return;
    panel.hidden = false;
    panel.replaceChildren();
    const hint = document.createElement('p');
    hint.className = 'text-sm text-gray-600';
    hint.textContent = 'Usa l’occhio sulle cartelle per mostrarle su Android. Puoi attivarne piu di una. Le sottocartelle sono incluse, le altre tornate datate no.';
    const status = document.createElement('p');
    status.setAttribute('role', 'status');
    status.textContent = activeVerificationRoundError;
    panel.append(hint, status);
}

function verificationFolderVisibility(group) {
    const own = visibleVerificationFolders.has(group.id);
    const seen = new Set([group.id]);
    let node = group;
    while (node && !verificationGroupDate(node)) {
        node = listaGruppi.find(g => g.id === node.parent_id);
        if (!node || seen.has(node.id)) break;
        seen.add(node.id);
        if (visibleVerificationFolders.has(node.id)) return { own, inherited: true, parent: node.nome };
    }
    return { own, inherited: false };
}

function verificationVisibilityButton(group) {
    if (!gestoreTornate) return '';
    const state = verificationFolderVisibility(group);
    const visible = state.own || state.inherited;
    const label = state.inherited
        ? `Visibile tramite ${state.parent}. Spegni l'occhio della cartella superiore per scegliere solo alcune sottocartelle.`
        : visible ? 'Nascondi su Android' : 'Mostra su Android';
    return `<button type="button" onclick="event.stopPropagation(); toggleVerificationFolder('${group.id}')"
        aria-label="${esc(label)}" title="${esc(label)}" aria-pressed="${visible}"
        ${savingVerificationFolders.has(group.id) || activeVerificationRoundError || (state.inherited && !state.own) ? 'disabled' : ''}
        class="px-3 py-2 rounded-lg text-xs font-bold ${visible ? 'bg-green-100 text-green-800' : 'bg-gray-100 text-gray-600'}">
        <i class="fas fa-${visible ? 'eye' : 'eye-slash'}" aria-hidden="true"></i>
        ${visible ? 'Visibile' : 'Nascosta'}</button>`;
}

async function toggleVerificationFolder(id) {
    if (!gestoreTornate || savingVerificationFolders.has(id)) return;
    const visible = !visibleVerificationFolders.has(id);
    savingVerificationFolders.add(id);
    renderLista();
    try {
        const { error } = await sbClient.rpc('set_verifiche_folder_visible', { folder_id: id, visible });
        if (error) throw error;
        if (visible) visibleVerificationFolders.add(id); else visibleVerificationFolders.delete(id);
    } catch (error) {
        console.error('Visibilita cartella:', error);
        alert('Visibilita non modificata: ' + error.message);
    } finally {
        savingVerificationFolders.delete(id);
        renderLista();
    }
}

function verificationGroupDate(group) {
    if (group.round_date) return group.round_date;
    const match = /^(\d{1,2})\/(\d{1,2})\/(\d{4}|\d{2})$/.exec(group.nome.trim());
    if (!match) return null;
    const day = Number(match[1]), month = Number(match[2]), year = Number(match[3]) + (match[3].length === 2 ? 2000 : 0);
    const date = new Date(year, month - 1, day);
    return year >= 1000 && date.getFullYear() === year && date.getMonth() === month - 1 && date.getDate() === day ? roundDateValue(date) : null;
}

function roundDateValue(date) {
    return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
}

function roundCalendarDays(year, month) {
    const first = new Date(year, month, 1);
    const offset = (first.getDay() + 6) % 7;
    const count = new Date(year, month + 1, 0).getDate();
    return Array.from({ length: Math.ceil((offset + count) / 7) * 7 }, (_, index) =>
        index < offset || index >= offset + count ? null : roundDateValue(new Date(year, month, index - offset + 1)));
}

function setupRoundCalendar(container, input, title) {
    const toggle = container.querySelector('[data-date-toggle]');
    const panel = container.querySelector('[data-calendar]');
    let view = new Date();
    const today = roundDateValue(view);
    const months = Array.from({ length: 12 }, (_, month) => new Date(2026, month, 1).toLocaleDateString('it-IT', { month: 'long' }));
    function close() { panel.hidden = true; toggle.setAttribute('aria-expanded', 'false'); }
    function render(focusDate) {
        panel.replaceChildren();
        const nav = document.createElement('div');
        nav.className = 'round-calendar-nav';
        function button(text, label, action) {
            const control = document.createElement('button');
            control.type = 'button'; control.textContent = text;
            control.setAttribute('aria-label', label); control.addEventListener('click', action);
            return control;
        }
        function moveMonth(step) {
            const next = new Date(view.getFullYear(), view.getMonth() + step, 1);
            if (next.getFullYear() < 1900 || next.getFullYear() > 9999) return;
            view = next; render();
        }
        nav.append(button('‹', 'Mese precedente', () => moveMonth(-1)));
        const month = document.createElement('select');
        month.setAttribute('aria-label', 'Mese');
        months.forEach((name, index) => month.add(new Option(name, index)));
        month.value = view.getMonth();
        const year = document.createElement('input');
        year.type = 'number'; year.min = '1900'; year.max = '9999'; year.value = view.getFullYear();
        year.setAttribute('aria-label', 'Anno');
        month.addEventListener('change', () => { view = new Date(view.getFullYear(), Number(month.value), 1); render(); panel.querySelector('select').focus(); });
        year.addEventListener('change', () => {
            if (!year.checkValidity() || !year.value) { year.reportValidity(); return; }
            view = new Date(Number(year.value), view.getMonth(), 1); render(); panel.querySelector('input').focus();
        });
        nav.append(month, year, button('›', 'Mese successivo', () => moveMonth(1)));
        panel.append(nav);
        const weekdays = document.createElement('div');
        weekdays.className = 'round-calendar-week';
        weekdays.setAttribute('aria-hidden', 'true');
        ['L', 'M', 'M', 'G', 'V', 'S', 'D'].forEach(name => { const day = document.createElement('span'); day.textContent = name; weekdays.append(day); });
        panel.append(weekdays);
        const grid = document.createElement('div');
        grid.className = 'round-calendar-days';
        grid.setAttribute('role', 'group');
        grid.setAttribute('aria-label', `${months[view.getMonth()]} ${view.getFullYear()}`);
        function choose(value) {
            input.value = value; sync(); close(); toggle.focus();
            input.dispatchEvent(new Event('change', { bubbles: true }));
        }
        roundCalendarDays(view.getFullYear(), view.getMonth()).forEach(value => {
            if (!value) { grid.append(document.createElement('span')); return; }
            const date = new Date(`${value}T12:00:00`);
            const day = button(String(date.getDate()), date.toLocaleDateString('it-IT', { dateStyle: 'full' }), () => choose(value));
            day.dataset.day = value;
            day.setAttribute('aria-pressed', String(value === input.value));
            if (value === today) day.setAttribute('aria-current', 'date');
            day.addEventListener('keydown', event => {
                const steps = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 };
                if (!(event.key in steps)) return;
                event.preventDefault();
                const next = new Date(date); next.setDate(date.getDate() + steps[event.key]);
                if (next.getFullYear() < 1900 || next.getFullYear() > 9999) return;
                view = new Date(next.getFullYear(), next.getMonth(), 1); render(roundDateValue(next));
            });
            grid.append(day);
        });
        panel.append(grid);
        const actions = document.createElement('div');
        actions.className = 'round-calendar-actions';
        actions.append(button('Oggi', 'Scegli oggi', () => choose(today)), button('Svuota', 'Cancella data', () => choose('')));
        panel.append(actions);
        if (focusDate) panel.querySelector(`[data-day="${focusDate}"]`)?.focus();
    }
    function sync() {
        toggle.textContent = input.value ? input.value.split('-').reverse().join('/') : 'Scegli una data';
        toggle.setAttribute('aria-label', `${title}: ${toggle.textContent}`);
        toggle.disabled = input.disabled;
        if (input.disabled) close();
    }
    toggle.addEventListener('click', () => {
        if (!panel.hidden) { close(); return; }
        container.closest('form').querySelectorAll('[data-calendar]').forEach(other => {
            other.hidden = true;
            other.parentElement.querySelector('[data-date-toggle]').setAttribute('aria-expanded', 'false');
        });
        view = input.value ? new Date(`${input.value}T12:00:00`) : new Date();
        render(); panel.hidden = false; toggle.setAttribute('aria-expanded', 'true');
        panel.querySelector(`[data-day="${input.value || today}"]`)?.focus();
    });
    panel.addEventListener('keydown', event => {
        if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); close(); toggle.focus(); }
    });
    sync();
    return sync;
}

function aggiornaSelezioneTornata() {
    const status = document.getElementById('selezioneTornataStatus');
    status.textContent = schedeSelezionateTornata.size
        ? `${schedeSelezionateTornata.size} schede selezionate per una nuova tornata.`
        : '';
}

function selezionaPerTornata(id, checked) {
    if (checked) schedeSelezionateTornata.add(id);
    else schedeSelezionateTornata.delete(id);
    aggiornaSelezioneTornata();
}

function apriNuovaTornata() {
    if (!gestoreTornate || !verificheAllowed) return;
    if (document.getElementById('modalNuovaTornata')) return;
    const dialog = document.createElement('dialog');
    dialog.id = 'modalNuovaTornata';
    dialog.className = 'verification-round-dialog';
    dialog.setAttribute('aria-labelledby', 'roundDialogTitle');
    dialog.setAttribute('aria-describedby', 'roundDialogDescription');
    dialog.innerHTML = `
        <form>
            <header class="round-header">
                <div class="round-heading-icon" aria-hidden="true">&#8635;</div>
                <div><p class="round-eyebrow">VERIFICHE PERIODICHE</p>
                    <h2 id="roundDialogTitle">Prepara una nuova tornata</h2>
                    <p id="roundDialogDescription">Riparti dalle schede esistenti, senza perdere lo storico.</p>
                </div>
                <button type="button" data-cancel class="round-close" aria-label="Chiudi finestra">&times;</button>
            </header>
            <div class="round-body">
                <div class="round-assurance"><span aria-hidden="true">&#10003;</span>
                    <p><strong>Le verifiche precedenti restano intatte.</strong>
                    Copiamo tutti i dati e lasciamo vuoti soltanto gli esiti OK / NON OK.</p>
                </div>
                <section class="round-step" aria-labelledby="roundSourceTitle">
                    <h3 id="roundSourceTitle"><span>1</span> Da quali verifiche vuoi ripartire?</h3>
                    <label class="round-field">Cosa copiare
                        <select name="mode">
                            <option value="group">Un gruppo completo, con i suoi sottogruppi</option>
                            <option value="sheets">Solo le schede selezionate</option>
                        </select>
                    </label>
                    <label class="round-field" data-source>Gruppo o tornata di origine
                        <select name="source"></select>
                    </label>
                    <p data-selection class="round-hint"></p>
                    <p data-count class="round-source-count"></p>
                </section>
                <section class="round-step" aria-labelledby="roundDestinationTitle">
                    <h3 id="roundDestinationTitle"><span>2</span> Dove salviamo la nuova tornata?</h3>
                    <div class="round-fields">
                        <label class="round-field">Gruppo di destinazione
                            <select name="destination" required></select>
                            <small>Ad esempio: Caluso 2026</small>
                        </label>
                        <div class="round-field" data-date-field>Data della nuova tornata
                            <input name="date" type="hidden">
                            <button type="button" data-date-toggle class="round-date-toggle" aria-expanded="false" aria-controls="roundNewCalendar"></button>
                            <div id="roundNewCalendar" data-calendar class="round-calendar" hidden></div>
                            <small>La data sara il nome della nuova cartella.</small>
                        </div>
                    </div>
                    <div data-archive class="round-archive">
                        <label class="round-check"><input name="archive" type="checkbox">
                            <span><strong>Organizza anche le verifiche precedenti per data</strong>
                            <small>Usalo solo se le schede originali non sono ancora in una cartella datata. Dati ed esiti non cambiano.</small></span></label>
                        <div class="round-field" data-previous data-date-field hidden>Data della tornata precedente
                            <input name="previous" type="hidden" disabled>
                            <button type="button" data-date-toggle class="round-date-toggle" aria-expanded="false" aria-controls="roundPreviousCalendar"></button>
                            <div id="roundPreviousCalendar" data-calendar class="round-calendar" hidden></div>
                        </div>
                    </div>
                </section>
                <div class="round-preview" aria-live="polite">
                    <p class="round-eyebrow">LA NUOVA CARTELLA</p>
                    <p data-preview></p>
                    <small data-preview-detail></small>
                </div>
                <p data-error role="alert" class="round-error" hidden></p>
            </div>
            <footer class="round-footer">
                <span>Nessuna verifica precedente verra azzerata.</span>
                <div><button type="button" data-cancel class="round-secondary">Annulla</button>
                <button type="submit" class="round-primary">Crea nuova tornata</button></div>
            </footer>
        </form>`;
    const form = dialog.querySelector('form');
    const field = name => form.elements.namedItem(name);
    const syncCalendars = [...dialog.querySelectorAll('[data-date-field]')].map(container =>
        setupRoundCalendar(container, container.querySelector('input[type="hidden"]'), container.firstChild.textContent.trim()));
    const error = dialog.querySelector('[data-error]');
    let saving = false;
    function path(group) {
        const parts = [];
        const seen = new Set();
        let node = group;
        while (node && !seen.has(node.id)) {
            seen.add(node.id); parts.unshift(node.nome);
            node = listaGruppi.find(g => g.id === node.parent_id);
        }
        return parts.join(' / ');
    }
    const groups = [...listaGruppi].sort((a, b) => path(a).localeCompare(path(b), 'it'));
    for (const group of groups) {
        const option = document.createElement('option');
        option.value = group.id; option.textContent = path(group);
        field('source').append(option);
        if (!verificationGroupDate(group)) field('destination').append(option.cloneNode(true));
    }
    const current = groups.find(g => g.id === currentGruppoId);
    const latest = groups.filter(g => g.parent_id === currentGruppoId && verificationGroupDate(g))
        .sort((a, b) => verificationGroupDate(b).localeCompare(verificationGroupDate(a)))[0];
    const source = current && verificationGroupDate(current) ? current : latest || current;
    if (source) field('source').value = source.id;
    const destination = current && verificationGroupDate(current) ? current.parent_id : currentGruppoId;
    if (destination) field('destination').value = destination;
    if (schedeSelezionateTornata.size) field('mode').value = 'sheets';
    const selectedCount = schedeSelezionateTornata.size;
    dialog.querySelector('[data-selection]').textContent = selectedCount
        ? `${selectedCount} schede selezionate dall'archivio.`
        : 'Non hai selezionato schede. Chiudi questa finestra e usa le caselle sulle schede, oppure scegli un gruppo completo.';
    function sourceCount() {
        if (field('mode').value === 'sheets') return selectedCount;
        const ids = new Set([field('source').value]);
        let changed;
        do {
            changed = false;
            for (const group of groups) {
                if (!verificationGroupDate(group) && ids.has(group.parent_id) && !ids.has(group.id)) {
                    ids.add(group.id); changed = true;
                }
            }
        } while (changed);
        return listaSchede.filter(sheet => ids.has(sheet.gruppo_id)).length;
    }
    function refresh() {
        const isGroup = field('mode').value === 'group';
        dialog.querySelector('[data-source]').hidden = !isGroup;
        field('source').disabled = !isGroup;
        dialog.querySelector('[data-selection]').hidden = isGroup;
        const canArchive = isGroup && field('source').value === field('destination').value;
        dialog.querySelector('[data-archive]').hidden = !canArchive;
        if (!canArchive) field('archive').checked = false;
        field('previous').disabled = !field('archive').checked;
        field('previous').required = field('archive').checked;
        dialog.querySelector('[data-previous]').hidden = !field('archive').checked;
        syncCalendars.forEach(sync => sync());
        const count = sourceCount();
        dialog.querySelector('[data-count]').textContent = `${count} ${count === 1 ? 'scheda da copiare' : 'schede da copiare'} · esiti vuoti nelle nuove copie`;
        const destinationGroup = groups.find(g => g.id === field('destination').value);
        const date = field('date').value;
        const displayDate = date ? date.split('-').reverse().join('/') : 'Scegli una data';
        dialog.querySelector('[data-preview]').textContent = `${destinationGroup ? path(destinationGroup) : 'Scegli un gruppo'} / ${displayDate}`;
        dialog.querySelector('[data-preview-detail]').textContent = `${count} ${count === 1 ? 'scheda identica' : 'schede identiche'} alle originali. Copiamo il contenuto, non la cartella di origine; gli esiti restano vuoti.`;
        form.querySelector('[type="submit"]').disabled = saving || !count || !field('destination').value || !date || (field('archive').checked && !field('previous').value);
    }
    field('source').addEventListener('change', () => {
        const selected = groups.find(group => group.id === field('source').value);
        if (selected && verificationGroupDate(selected)) field('destination').value = selected.parent_id || '';
    });
    form.addEventListener('change', refresh);
    form.addEventListener('input', refresh);
    dialog.querySelectorAll('[data-cancel]').forEach(button => button.addEventListener('click', () => { if (!saving) dialog.remove(); }));
    dialog.addEventListener('cancel', event => { if (saving) event.preventDefault(); else dialog.remove(); });
    form.addEventListener('submit', async event => {
        event.preventDefault();
        if (saving) return;
        error.textContent = '';
        error.hidden = true;
        const isGroup = field('mode').value === 'group';
        const parameters = {
            destination_id: field('destination').value,
            verification_date: field('date').value,
            source_group_id: isGroup ? field('source').value : null,
            source_sheet_ids: isGroup ? null : [...schedeSelezionateTornata],
            previous_date: field('archive').checked ? field('previous').value : null
        };
        if (!parameters.destination_id || !parameters.verification_date || (field('archive').checked && !parameters.previous_date) || (isGroup ? !parameters.source_group_id : !parameters.source_sheet_ids.length)) {
            error.textContent = 'Scegli destinazione, data e almeno una scheda o un gruppo di origine.';
            error.hidden = false;
            return;
        }
        if (parameters.previous_date && parameters.previous_date >= parameters.verification_date) {
            error.textContent = 'La data precedente deve essere prima della nuova tornata.';
            error.hidden = false;
            return;
        }
        saving = true;
        form.setAttribute('aria-busy', 'true');
        for (const control of form.elements) control.disabled = true;
        form.querySelector('[type="submit"]').textContent = 'Creazione in corso...';
        let created = false;
        try {
            const { data, error: rpcError } = await sbClient.rpc('create_verifiche_round', parameters);
            if (rpcError?.code === 'PGRST202') throw new Error('Applicare prima la nuova migrazione add-verifiche-rounds.sql in Supabase.');
            if (rpcError) throw rpcError;
            if (typeof data !== 'string' || !data) throw new Error('Il server non ha restituito il gruppo della nuova tornata.');
            created = true;
            schedeSelezionateTornata.clear();
            dialog.remove();
            // Non riprovare la creazione se il successivo aggiornamento della lista fallisce.
            await caricaLista();
            const group = listaGruppi.find(g => g.id === data);
            if (group) {
                currentGruppoId = group.id;
                const chain = [];
                const seen = new Set();
                let node = group;
                while (node && !seen.has(node.id)) {
                    seen.add(node.id); chain.unshift({ id: node.id, nome: node.nome });
                    node = listaGruppi.find(g => g.id === node.parent_id);
                }
                gruppoNavPath = chain;
                renderLista();
            } else alert('Tornata creata. Ricarica la pagina per visualizzarla.');
        } catch (exception) {
            console.error('Creazione tornata:', exception);
            if (created) alert('Tornata creata, ma non e stato possibile aggiornare la lista. Ricarica la pagina. ' + exception.message);
            else {
                error.textContent = 'Tornata non creata: ' + exception.message;
                error.hidden = false;
                error.scrollIntoView({ block: 'nearest' });
            }
        } finally {
            saving = false;
            form.setAttribute('aria-busy', 'false');
            for (const control of form.elements) control.disabled = false;
            form.querySelector('[type="submit"]').textContent = 'Crea nuova tornata';
            refresh();
        }
    });
    document.body.append(dialog);
    refresh();
    dialog.showModal();
}
