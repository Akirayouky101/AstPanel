(function (root) {
    'use strict';

    const fields = ['id', 'modello', 'ubicazione', 'data_1', 'esito_1', 'autonomia_1', 'data_2', 'esito_2', 'autonomia_2'];
    const labels = ['ID', 'Modello lampade', 'Ubicazione', 'Data 1° semestre', 'Esito 1° semestre', 'Autonomia 1° semestre',
        'Data 2° semestre', 'Esito 2° semestre', 'Autonomia 2° semestre'];
    const emptyRow = () => Object.fromEntries(fields.map(field => [field, '']));
    const emptySection = () => ({ piano: '', righe: [emptyRow()] });
    const escape = value => String(value ?? '').replace(/[&<>"']/g, char =>
        ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]);
    const validDate = value => {
        if (value === '') return true;
        if (!/^(?!0000)\d{4}-\d{2}-\d{2}$/.test(value)) return false;
        const date = new Date(`${value}T00:00:00Z`);
        return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value;
    };
    const valid = value => value === null || (
        value && typeof value === 'object' && typeof value.frequenza === 'string' && Array.isArray(value.sezioni)
        && value.sezioni.every(section => section && typeof section.piano === 'string' && Array.isArray(section.righe)
            && section.righe.every(row => row && fields.every(field => typeof row[field] === 'string')
                && ['', 'OK', 'NON OK'].includes(row.esito_1) && ['', 'OK', 'NON OK'].includes(row.esito_2)
                && validDate(row.data_1) && validDate(row.data_2)))
    );

    function printHtml(value) {
        if (value === null) return '';
        if (!valid(value)) throw new Error('Dati del registro lampade non validi.');
        const formatDate = date => /^\d{4}-\d{2}-\d{2}$/.test(date)
            ? `${date.slice(8, 10)}/${date.slice(5, 7)}/${date.slice(0, 4)}` : date;
        return `<div class="lampade-print">
            <h2>REGISTRO LAMPADE DI EMERGENZA</h2>
            <p>Frequenza di intervento: ${escape(value.frequenza) || '—'}</p>
            ${value.sezioni.map(section => `
                <h3>Piano: ${escape(section.piano) || '—'}</h3>
                <table><thead><tr>${labels.map(label => `<th>${escape(label)}</th>`).join('')}</tr></thead>
                    <tbody>${section.righe.map(row => `<tr>${fields.map(field =>
                        `<td>${escape(field.startsWith('data_') ? formatDate(row[field]) : row[field]) || '&nbsp;'}</td>`).join('')}</tr>`).join('')}</tbody>
                </table>`).join('')}
        </div>`;
    }

    function create(container) {
        let value = null;
        let available = false;
        let readable = true;
        let unavailableMessage = 'Verifica disponibilità del registro…';
        let picker = null;
        let datePickers = [];
        const storageKeys = {
            id: 'verifiche_id_lampade_custom',
            modello: 'verifiche_modelli_lampade_custom',
            ubicazione: 'verifiche_ubicazioni_lampade_custom',
            autonomia_1: 'verifiche_autonomie_lampade_custom',
            autonomia_2: 'verifiche_autonomie_lampade_custom'
        };
        const choiceTitles = {
            id: 'ID lampada', modello: 'modello lampada', ubicazione: 'ubicazione',
            autonomia_1: 'autonomia', autonomia_2: 'autonomia'
        };

        function modelList(field) {
            const raw = root.localStorage.getItem(storageKeys[field]);
            if (raw === null) return [];
            const models = JSON.parse(raw);
            if (!Array.isArray(models) || !models.every(model => typeof model === 'string')) {
                throw new Error('La lista salvata non è valida.');
            }
            return models;
        }

        function modelOptions() {
            const query = picker.search.toLocaleUpperCase('it-IT').trim();
            const current = value.sezioni[picker.section].righe[picker.row][picker.field];
            const models = [...picker.models];
            if (current && !models.some(model => model.toLocaleUpperCase('it-IT') === current.toLocaleUpperCase('it-IT'))) models.push(current);
            return models.filter(model => model.toLocaleUpperCase('it-IT').includes(query))
                .sort((a, b) => a.localeCompare(b, 'it'))
                .map(model => `<div class="flex items-center gap-1">
                    <button type="button" data-action="choose-model" data-model="${escape(model)}" class="flex-1 text-left px-3 py-2 text-sm rounded-lg hover:bg-green-50 font-medium">${escape(model)}</button>
                    ${picker.models.includes(model) ? `<button type="button" data-action="delete-model" data-model="${escape(model)}" class="px-2 py-2 text-red-700 text-sm" aria-label="Rimuovi ${escape(model)} dalla lista">✕</button>` : ''}
                </div>`).join('') || '<p class="text-center text-gray-400 text-sm py-4">Nessun risultato</p>';
        }

        function pickerHtml() {
            if (!picker) return '';
            const title = choiceTitles[picker.field];
            return `<div class="fixed inset-0 bg-black/50 flex items-center justify-center z-[80] p-4 backdrop-blur-sm" role="dialog" aria-modal="true" aria-label="Seleziona ${title}">
                <div class="bg-white rounded-2xl shadow-2xl w-full max-w-sm overflow-hidden">
                    <div class="bg-gradient-to-r from-green-600 to-emerald-600 text-white px-5 py-4 flex items-center justify-between">
                        <h3 class="font-bold">Seleziona ${title}</h3>
                        <button type="button" data-action="close-model" aria-label="Chiudi">✕</button>
                    </div>
                    <div class="p-3 border-b border-gray-100"><input type="search" data-field="model-search" value="${escape(picker.search)}" placeholder="Cerca ${title}…" class="w-full px-3 py-2 border-2 border-gray-200 rounded-xl text-sm outline-none"></div>
                    <div data-model-list class="overflow-y-auto p-2" style="max-height:280px">${modelOptions()}</div>
                    <button type="button" data-action="clear-model" class="mx-3 text-sm text-red-700">Rimuovi selezione</button>
                    ${picker.error ? `<p role="alert" class="px-3 text-sm text-red-700">${escape(picker.error)}</p>` : ''}
                    <p class="px-3 pt-2 text-xs text-gray-500">La lista è salvata su questo dispositivo.</p>
                    <div class="p-3 border-t border-gray-100 flex gap-2">
                        <input type="text" data-field="model-new" value="${escape(picker.newModel)}" placeholder="Aggiungi ${title}…" class="flex-1 min-w-0 px-3 py-2 border-2 border-gray-200 rounded-xl text-sm outline-none" ${picker.readable ? '' : 'disabled'}>
                        <button type="button" data-action="add-model" class="px-4 py-2 bg-green-600 text-white rounded-xl text-sm font-bold" ${picker.readable ? '' : 'disabled'}>+</button>
                    </div>
                </div>
            </div>`;
        }

        function render() {
            datePickers.forEach(datePicker => datePicker.destroy());
            datePickers = [];
            const canEdit = available && readable;
            const status = !readable ? 'Registro lampade non leggibile: i dati esistenti non saranno modificati.'
                : !available ? unavailableMessage : '';
            const useFlatpickr = typeof root.flatpickr === 'function';
            container.innerHTML = `
                <div class="flex flex-wrap items-center justify-between gap-3">
                    <div><label class="form-label mb-1"><i class="fas fa-lightbulb mr-1 text-green-600"></i>Registro Lampade di Emergenza</label>
                        <p class="text-xs text-gray-500">Il registro viene salvato con questa verifica.</p></div>
                    ${value === null ? `<button type="button" data-action="add-module" ${canEdit ? '' : 'disabled'}
                        class="rounded-lg border border-green-300 bg-green-50 px-3 py-2 text-xs font-bold text-green-800 disabled:opacity-50">+ Aggiungi registro</button>` : ''}
                </div>
                ${status ? `<p role="status" class="mt-2 text-xs text-red-700">${escape(status)}</p>` : ''}
                ${value !== null && readable ? `
                    <div class="mt-3 space-y-3">
                        <div class="flex flex-wrap items-end gap-3">
                            <label class="form-label flex-1 min-w-[200px]">Frequenza di intervento
                                <input type="text" data-field="frequenza" class="form-input mt-1" value="${escape(value.frequenza)}" placeholder="ES. MARZO / NOVEMBRE" ${canEdit ? '' : 'disabled'}>
                            </label>
                            <button type="button" data-action="remove-module" ${canEdit ? '' : 'disabled'} class="rounded-lg border px-3 py-2 text-xs font-bold text-red-700">Rimuovi registro</button>
                        </div>
                        ${value.sezioni.map((section, index) => `
                            <div class="rounded-xl border border-green-200 p-3 space-y-3">
                                <div class="flex flex-wrap items-end gap-3">
                                    <label class="form-label flex-1 min-w-[200px]">Piano
                                        <input type="text" data-section="${index}" data-field="piano" class="form-input mt-1" value="${escape(section.piano)}" placeholder="ES. PIANO TERRA" ${canEdit ? '' : 'disabled'}>
                                    </label>
                                    <button type="button" data-action="remove-section" data-section="${index}" ${canEdit ? '' : 'disabled'} class="rounded-lg border px-3 py-2 text-xs text-red-700">Rimuovi piano</button>
                                </div>
                                <div class="rounded-xl border border-gray-200">
                                    <div class="lampade-head">${labels.map(label => `<span>${escape(label)}</span>`).join('')}<span></span></div>
                                    ${section.righe.map((row, rowIndex) => `
                                        <div class="lampade-row">
                                            ${fields.map((field, fieldIndex) => {
                                                const attrs = `data-section="${index}" data-row="${rowIndex}" data-field="${field}" aria-label="${escape(labels[fieldIndex])}, lampada ${rowIndex + 1}" ${canEdit ? '' : 'disabled'}`;
                                                const label = escape(labels[fieldIndex]);
                                                let control;
                                                if (Object.hasOwn(storageKeys, field)) control = `<button type="button" data-action="open-model" data-section="${index}" data-row="${rowIndex}" data-choice-field="${field}" aria-label="${label}, lampada ${rowIndex + 1}" ${canEdit ? '' : 'disabled'} class="lampade-choice">${escape(row[field]) || '<span class="text-gray-400">Scegli…</span>'}</button>`;
                                                else if (field.startsWith('esito_')) control = `<select ${attrs}>${['', 'OK', 'NON OK'].map(option => `<option value="${option}" ${row[field] === option ? 'selected' : ''}>${option || '—'}</option>`).join('')}</select>`;
                                                else if (field.startsWith('data_') && useFlatpickr) control = `<div class="lampade-date">
                                                    <input type="text" inputmode="numeric" class="lampade-date-input" placeholder="gg/mm/aaaa" ${attrs} value="${escape(row[field])}">
                                                    <i class="fas fa-calendar-alt" aria-hidden="true"></i>
                                                </div>`;
                                                else control = `<input type="${field.startsWith('data_') ? 'date' : 'text'}" ${attrs} value="${escape(row[field])}">`;
                                                return `<div ${field === 'ubicazione' ? 'class="lampade-wide"' : ''}><span class="lampade-mobile-label">${label}</span>${control}</div>`;
                                            }).join('')}
                                            <div class="lampade-remove">
                                                <button type="button" data-action="copy-row" data-section="${index}" data-row="${rowIndex}" ${canEdit ? '' : 'disabled'} class="px-1 text-green-700 text-xs" title="Copia lampada" aria-label="Copia lampada ${rowIndex + 1}"><i class="fas fa-copy" aria-hidden="true"></i></button>
                                                <button type="button" data-action="remove-row" data-section="${index}" data-row="${rowIndex}" ${canEdit ? '' : 'disabled'} class="px-1 text-red-700 text-xs" aria-label="Rimuovi lampada ${rowIndex + 1}">✕</button>
                                            </div>
                                        </div>`).join('')}
                                </div>
                                <button type="button" data-action="add-row" data-section="${index}" ${canEdit ? '' : 'disabled'} class="rounded-lg border border-green-300 bg-green-50 px-3 py-2 text-xs font-bold text-green-800">+ Aggiungi lampada</button>
                            </div>`).join('')}
                        <button type="button" data-action="add-section" ${canEdit ? '' : 'disabled'} class="rounded-lg border border-green-300 bg-green-50 px-3 py-2 text-xs font-bold text-green-800">+ Aggiungi piano</button>
                    </div>` : ''}${pickerHtml()}`;
            if (useFlatpickr && typeof container.querySelectorAll === 'function') {
                container.querySelectorAll('input.lampade-date-input').forEach(input => {
                    const sectionIndex = Number(input.dataset.section);
                    const rowIndex = Number(input.dataset.row);
                    const field = input.dataset.field;
                    const datePicker = root.flatpickr(input, {
                        locale: 'it',
                        dateFormat: 'Y-m-d',
                        altInput: true,
                        altFormat: 'd/m/Y',
                        disableMobile: true,
                        allowInput: true,
                        onReady(_, __, instance) {
                            instance.altInput.className = input.className;
                            instance.altInput.placeholder = 'gg/mm/aaaa';
                            instance.altInput.inputMode = 'numeric';
                            instance.altInput.setAttribute('aria-label', input.getAttribute('aria-label'));
                            const clearButton = root.document.createElement('button');
                            clearButton.type = 'button';
                            clearButton.className = 'lampade-date-clear';
                            clearButton.textContent = 'Cancella data';
                            clearButton.setAttribute('aria-label', `Cancella ${input.getAttribute('aria-label')}`);
                            clearButton.addEventListener('click', () => {
                                instance.clear();
                                instance.close();
                            });
                            instance.calendarContainer.appendChild(clearButton);
                        },
                        onChange(_, dateString) {
                            const row = value?.sezioni[sectionIndex]?.righe[rowIndex];
                            if (row && (field === 'data_1' || field === 'data_2')) row[field] = dateString;
                        }
                    });
                    datePickers.push(datePicker);
                });
            }
        }

        function update(event) {
            if (!available || !readable || value === null) return;
            const target = event.target;
            const field = target.dataset.field;
            if (picker && field === 'model-new') { picker.newModel = target.value; return; }
            if (picker && field === 'model-search') {
                if (picker.search === target.value) return;
                picker.search = target.value;
                container.querySelector('[data-model-list]').innerHTML = modelOptions();
                return;
            }
            if (field === 'frequenza') { value.frequenza = target.value; return; }
            const section = value.sezioni[Number(target.dataset.section)];
            if (!section) return;
            if (field === 'piano') { section.piano = target.value; return; }
            const row = section.righe[Number(target.dataset.row)];
            if (row && fields.includes(field)) row[field] = target.value;
        }

        container.addEventListener('input', update);
        container.addEventListener('change', update);
        container.addEventListener('keydown', event => {
            if (event.key === 'Enter' && event.target.dataset.field === 'model-new') {
                event.preventDefault();
                container.querySelector('[data-action="add-model"]').click();
            }
        });
        container.addEventListener('click', event => {
            const button = event.target.closest('button[data-action]');
            if (!button || !available || !readable) return;
            const action = button.dataset.action;
            if (action === 'open-model') {
                const section = Number(button.dataset.section), row = Number(button.dataset.row);
                const field = button.dataset.choiceField || 'modello';
                if (!value?.sezioni[section]?.righe[row] || !Object.hasOwn(storageKeys, field)) return;
                picker = { section, row, field, models: [], search: '', newModel: '', readable: true, error: '' };
                try { picker.models = modelList(field); }
                catch (error) { picker.readable = false; picker.error = `Impossibile leggere la lista su questo dispositivo: ${error.message}`; }
            } else if (action === 'close-model' && picker) {
                if (picker.newModel.trim() && !root.confirm('Chiudere senza aggiungere il valore digitato?')) return;
                picker = null;
            } else if ((action === 'choose-model' || action === 'clear-model') && picker) {
                if (picker.newModel.trim() && !root.confirm('Usare la selezione senza aggiungere il valore digitato?')) return;
                value.sezioni[picker.section].righe[picker.row][picker.field] = action === 'clear-model' ? '' : button.dataset.model;
                picker = null;
            } else if ((action === 'add-model' || action === 'delete-model') && picker?.readable) {
                const model = action === 'add-model' ? picker.newModel.trim().toLocaleUpperCase('it-IT') : button.dataset.model;
                if (!model) return;
                const models = action === 'add-model'
                    ? (picker.models.some(item => item.toLocaleUpperCase('it-IT') === model) ? picker.models : [...picker.models, model])
                    : picker.models.filter(item => item !== model);
                try {
                    root.localStorage.setItem(storageKeys[picker.field], JSON.stringify(models));
                    picker.models = models;
                    if (action === 'add-model') {
                        value.sezioni[picker.section].righe[picker.row][picker.field] = model;
                        picker = null;
                    }
                } catch (error) { picker.error = `Impossibile salvare la lista: ${error.message}`; }
            }
            else if (action === 'add-module' && value === null) value = { frequenza: '', sezioni: [emptySection()] };
            else if (action === 'remove-module' && value !== null) {
                if (!root.confirm('Rimuovere il registro lampade da questa verifica?')) return;
                value = null;
            } else if (action === 'add-section' && value !== null) value.sezioni.push(emptySection());
            else if (value !== null) {
                const index = Number(button.dataset.section);
                const section = value.sezioni[index];
                if (!section) return;
                if (action === 'add-row') section.righe.push(emptyRow());
                if (action === 'copy-row') {
                    const rowIndex = Number(button.dataset.row);
                    const row = section.righe[rowIndex];
                    if (!row) return;
                    const copy = structuredClone(row);
                    copy.id = copy.id.replace(/\d+$/, digits => (BigInt(digits) + 1n).toString().padStart(digits.length, '0'));
                    section.righe.splice(rowIndex + 1, 0, copy);
                }
                if (action === 'remove-row') {
                    const rowIndex = Number(button.dataset.row);
                    const row = section.righe[rowIndex];
                    if (!row || (Object.values(row).some(Boolean) && !root.confirm('Rimuovere questa lampada e le sue prove?'))) return;
                    section.righe.splice(rowIndex, 1);
                }
                if (action === 'remove-section') {
                    if ((section.piano || section.righe.some(row => Object.values(row).some(Boolean)))
                        && !root.confirm('Rimuovere il piano e tutte le sue lampade?')) return;
                    value.sezioni.splice(index, 1);
                }
            }
            render();
        });
        root.VerificationUppercase.bind(container, 'input[type="text"]');
        render();
        return {
            setAvailability(enabled, message) { available = enabled; unavailableMessage = message || unavailableMessage; render(); },
            load(data) {
                picker = null;
                readable = valid(data);
                value = readable ? structuredClone(data) : null;
                render();
            },
            isWritable() { return available && readable; },
            pendingModel() { return picker?.newModel || ''; },
            snapshot() { return readable ? value : null; },
            payload() { return structuredClone(value); }
        };
    }

    root.VerificheLampade = { create, valid, printHtml };
})(typeof window === 'undefined' ? globalThis : window);
