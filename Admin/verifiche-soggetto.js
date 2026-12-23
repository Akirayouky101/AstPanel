(() => {
    'use strict';
    const sector = new URLSearchParams(location.search).get('settore');
    const label = sector === 'azienda' ? 'azienda' : 'privato';
    const key = `verifiche-soggetto-${sector}`;
    const $ = id => document.getElementById(id);
    const db = window.supabase;
    let clients = [];
    let selectedClient = null;
    let historyVersion = 0;

    function error(message) {
        $('status').textContent = message;
        $('status').className = 'text-sm text-red-700';
    }

    function options(select, placeholder, items, selected = '', autoSelect = true) {
        select.replaceChildren(new Option(placeholder, ''));
        items.forEach(item => select.add(new Option(item.label, item.id)));
        select.disabled = items.length === 0;
        select.value = items.some(item => item.id === selected) ? selected : autoSelect && items.length === 1 ? items[0].id : '';
    }

    function fieldValues() {
        const result = {};
        $('clientFields').querySelectorAll('input').forEach(input => { result[input.dataset.field] = input.value.trim(); });
        return result;
    }

    function showFields(values) {
        const fields = sector === 'azienda'
            ? [['ragione_sociale', 'Ragione sociale'], ['partita_iva', 'Partita IVA'], ['referente', 'Referente'], ['sede_legale', 'Sede legale']]
            : [['nome', 'Nome'], ['cognome', 'Cognome']];
        $('clientFields').replaceChildren();
        fields.forEach(([key, text]) => {
            const label = document.createElement('label');
            label.className = 'text-sm font-bold text-gray-600';
            label.textContent = text;
            const input = document.createElement('input');
            input.className = 'mt-1 w-full px-3 py-2.5 border border-gray-200 rounded-xl text-sm font-normal';
            input.dataset.field = key;
            input.value = VerificationUppercase.text(values[key] || '');
            label.appendChild(input);
            $('clientFields').appendChild(label);
        });
    }

    function draft() {
        const site = $('site').selectedOptions[0];
        const place = $('place').selectedOptions[0];
        return {
            client_id: selectedClient.id,
            ...fieldValues(),
            sede_id: site?.value && !site.value.startsWith('__') ? site.value : null,
            sede_key: site?.value || '',
            sede_nome: site?.value ? VerificationUppercase.text(site.textContent) : '',
            luogo_id: place?.value || null,
            luogo_nome: place?.value ? VerificationUppercase.text(place.textContent) : '',
            indirizzo: $('address').value.trim()
        };
    }

    function saveDraft() {
        if (selectedClient) sessionStorage.setItem(key, JSON.stringify(draft()));
    }

    function closeClients() {
        $('clientOptions').hidden = true;
        $('clientSearch').setAttribute('aria-expanded', 'false');
    }

    function renderClients(query = '') {
        const list = $('clientOptions');
        list.replaceChildren();
        const matches = clients.filter(client => VerificheClienti.match(client, sector, query));
        matches.forEach(client => {
            const button = document.createElement('button');
            button.type = 'button';
            button.setAttribute('role', 'option');
            button.className = 'block w-full px-3 py-2 text-left text-sm hover:bg-green-50 focus:bg-green-50';
            button.textContent = [VerificheClienti.nameOf(client, sector), client.partita_iva || client.codice_fiscale].filter(Boolean).join(' · ');
            button.addEventListener('click', () => {
                $('clientSearch').value = VerificheClienti.nameOf(client, sector);
                closeClients();
                selectClient(client.id);
            });
            list.appendChild(button);
        });
        if (!matches.length) {
            const message = document.createElement('p');
            message.className = 'px-3 py-2 text-sm text-gray-500';
            message.textContent = 'Nessun cliente trovato.';
            list.appendChild(message);
        }
        list.hidden = false;
        $('clientSearch').setAttribute('aria-expanded', 'true');
    }

    function renderPlaces(selected = '') {
        const site = $('site').value;
        const places = site && selectedClient ? VerificheClienti.placesFor(clients, selectedClient.id, site)
            .map(place => ({ id: place.id, label: place.ragione_sociale || place.nome || VerificheClienti.addressOf(place) || 'Luogo senza nome' })) : [];
        options($('place'), '— Nessun luogo specifico —', places, selected, false);
        $('placeField').hidden = places.length === 0;
    }

    function setAddress() {
        const place = clients.find(c => c.id === $('place').value);
        const placeAddress = place && VerificheClienti.addressOf(place);
        if (placeAddress) {
            $('address').value = VerificationUppercase.text(placeAddress);
            return;
        }
        const site = clients.find(c => c.id === $('site').value);
        if ($('site').value === '__legal__') {
            $('address').value = VerificationUppercase.text(VerificheClienti.addressOf(selectedClient, 'sede_legale_'));
            return;
        }
        const entity = site || ($('site').value === '__main__' ? selectedClient : null);
        $('address').value = entity ? VerificationUppercase.text(VerificheClienti.addressOf(entity)) : '';
    }

    async function loadHistory(clientId) {
        const version = ++historyVersion;
        $('history').replaceChildren();
        $('historyStatus').textContent = 'Caricamento verifiche…';
        const data = [];
        for (let start = 0; ; start += 1000) {
            const result = await db.from('verifiche').select('*')
                .eq('settore', sector).eq('cliente_id', clientId)
                .order('data_verifica', { ascending: false }).order('id')
                .range(start, start + 999);
            if (version !== historyVersion) return;
            if (result.error) { $('historyStatus').textContent = `Impossibile caricare le verifiche: ${result.error.message}`; return; }
            data.push(...result.data);
            if (result.data.length < 1000) break;
        }
        $('historyStatus').textContent = data.length ? '' : 'Nessuna verifica registrata.';
        data.forEach(sheet => {
            const row = document.createElement('div');
            row.className = 'py-2 flex flex-wrap items-center justify-between gap-2 text-sm';
            const info = document.createElement('span');
            info.textContent = [sheet.data_verifica, sheet.cliente_snapshot?.sede_nome, sheet.cliente_snapshot?.luogo_nome, sheet.quadro_descrizione].filter(Boolean).join(' · ');
            const link = document.createElement('a');
            link.className = 'px-3 py-1.5 rounded-lg border border-green-200 text-sm font-bold text-green-700 hover:bg-green-50';
            link.textContent = 'Apri verifica';
            link.href = `verifiche-semestrali-comune.html?settore=${sector}&vista=scheda&id=${encodeURIComponent(sheet.id)}`;
            row.append(info, link);
            $('history').appendChild(row);
        });
    }

    function selectClient(id, saved = null) {
        selectedClient = clients.find(c => c.id === id && VerificheClienti.typeOf(c) === sector) || null;
        $('status').textContent = '';
        $('newSheet').disabled = !selectedClient;
        $('history').replaceChildren();
        if (!selectedClient) {
            historyVersion++;
            $('historyStatus').textContent = 'Seleziona un cliente.';
            options($('site'), '— Seleziona un cliente —', []);
            renderPlaces();
            $('siteStatus').textContent = '';
            $('address').value = '';
            showFields({});
            sessionStorage.removeItem(key);
            return;
        }
        showFields(saved || VerificheClienti.snapshot(selectedClient, sector));
        const sites = VerificheClienti.sitesFor(clients, id).map(c => ({
            id: c.id,
            label: VerificheClienti.addressOf(c) || `${c.ragione_sociale || c.nome || 'Sede'} — indirizzo non disponibile`
        }));
        const mainAddress = VerificheClienti.addressOf(selectedClient);
        if (mainAddress) sites.unshift({ id: '__main__', label: `Indirizzo principale — ${mainAddress}` });
        const legalAddress = VerificheClienti.addressOf(selectedClient, 'sede_legale_');
        if (legalAddress && legalAddress !== mainAddress) {
            sites.push({ id: '__legal__', label: `Sede legale — ${legalAddress}` });
        }
        const savedSite = saved?.sede_key || saved?.sede_id || (mainAddress ? '__main__' : '');
        options($('site'), '— Seleziona una sede —', sites, savedSite);
        $('siteStatus').textContent = sites.length ? 'Seleziona la sede della verifica.' : 'Nessuna sede o indirizzo principale registrati.';
        renderPlaces(savedSite === $('site').value ? saved?.luogo_id : '');
        setAddress();
        if (saved && savedSite === $('site').value && (!saved.luogo_id || saved.luogo_id === $('place').value)) {
            $('address').value = VerificationUppercase.text(saved.indirizzo || '');
        }
        saveDraft();
        loadHistory(id);
    }

    async function init() {
        if (!['azienda', 'privato'].includes(sector)) { error('Settore non valido.'); return; }
        if (!await AuthHelper.requireLogin()) return;
        try {
            if (!await VerificationAccess.allowed(db)) { error('Accesso alle Verifiche non abilitato.'); return; }
            const schema = await db.from('clients').select('id,soggetto_id,sede_id').limit(1);
            if (schema.error) throw new Error(`Migrazione add-clienti-sedi-luoghi.sql necessaria: ${schema.error.message}`);
            for (let start = 0; ; start += 1000) {
                const { data, error: loadError } = await db.from('clients').select('*').order('id').range(start, start + 999);
                if (loadError) throw loadError;
                clients.push(...data);
                if (data.length < 1000) break;
            }
            $('pageTitle').textContent = `Verifiche ${label}`;
            document.title = `Verifiche ${label} · AST Panel`;
            $('content').hidden = false;
            $('status').textContent = '';
            let saved = null;
            const savedText = sessionStorage.getItem(key);
            if (savedText) {
                try { saved = JSON.parse(savedText); }
                catch (parseError) { console.error('Dati di selezione non validi:', parseError); sessionStorage.removeItem(key); }
            }
            const savedClient = clients.find(client => client.id === saved?.client_id && VerificheClienti.typeOf(client) === sector);
            $('clientSearch').value = savedClient ? VerificheClienti.nameOf(savedClient, sector) : '';
            selectClient(saved?.client_id || '', saved);
        } catch (loadError) {
            console.error('Errore caricamento verifiche clienti:', loadError);
            error(`Impossibile caricare i dati: ${loadError.message}`);
        }
    }

    VerificationUppercase.bind(document, '#clientFields input, #address');
    $('clientSearch').addEventListener('focus', () => renderClients($('clientSearch').value));
    $('clientSearch').addEventListener('input', () => {
        if (selectedClient) selectClient('');
        renderClients($('clientSearch').value);
    });
    $('clientSearch').addEventListener('keydown', event => {
        if (event.key === 'Escape' || event.key === 'Tab') closeClients();
        if (event.key === 'ArrowDown') {
            event.preventDefault();
            if ($('clientOptions').hidden) renderClients($('clientSearch').value);
            $('clientOptions').querySelector('button')?.focus();
        }
    });
    $('clientOptions').addEventListener('keydown', event => {
        if (event.key === 'Escape') { closeClients(); $('clientSearch').focus(); }
    });
    document.addEventListener('click', event => {
        if (event.target !== $('clientSearch') && !$('clientOptions').contains(event.target)) closeClients();
    });
    $('site').addEventListener('change', () => { $('status').textContent = ''; renderPlaces(); setAddress(); saveDraft(); });
    $('place').addEventListener('change', () => { setAddress(); saveDraft(); });
    $('clientFields').addEventListener('input', saveDraft);
    $('address').addEventListener('input', saveDraft);
    $('newSheet').addEventListener('click', () => {
        if (!selectedClient) return;
        if (!$('site').value && $('site').options.length > 1) { error('Seleziona la sede della verifica.'); return; }
        saveDraft();
        location.href = `verifiche-semestrali-comune.html?settore=${sector}&vista=scheda&nuova=1`;
    });
    init();
})();
