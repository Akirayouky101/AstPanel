(function () {
    'use strict';
    let plan = null;
    let saving = false;
    let discardPlan = null;
    const el = id => document.getElementById(id);
    const esc = value => String(value ?? '').replace(/[&<>"']/g, char =>
        ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]);
    const date = value => `${value.slice(8, 10)}/${value.slice(5, 7)}/${value.slice(2, 4)}`;
    const name = id => {
        const employee = allEmployees.find(item => item.id === id);
        return employee ? `${employee.nome} ${employee.cognome}` : id;
    };
    const shiftLabel = row => {
        const start = row.data_turno || row.data;
        const end = row.data_uscita || start;
        const clock = value => value ? String(value).slice(0, 8) : '—';
        const pause = row.pausa_inizio
            ? ` · pausa ${row.pausa_inizio_at ? date(window.AttendanceUtils.dateKey(row.pausa_inizio_at)) + ' ' : ''}${clock(row.pausa_inizio)}–${row.pausa_fine_at ? date(window.AttendanceUtils.dateKey(row.pausa_fine_at)) + ' ' : ''}${clock(row.pausa_fine)}`
            : '';
        return `${date(start)} ${clock(row.ora_ingresso)} → ${date(end)} ${clock(row.ora_uscita)}${pause}`;
    };
    function monthDays(month) {
        const start = `${month}-01`;
        const end = new Date(Date.UTC(Number(month.slice(0, 4)), Number(month.slice(5, 7)), 1)).toISOString().slice(0, 10);
        const result = [];
        for (let day = start; day < end; day = window.AttendanceUtils.addDays(day, 1)) result.push(day);
        return result;
    }
    function rowsFor(day, user) {
        const rows = plan.rows.filter(row => row.data === day && row.user_id === user);
        if (user === plan.source) {
            rows.push(...plan.drafts.filter(row => row.data <= day && row.lastDay >= day)
                .map(row => ({ ...row, data_turno: row.data, data: day })));
        }
        return rows.sort((a, b) => String(a.ingresso_at || `${a.data_turno}T${a.ora_ingresso || ''}`)
            .localeCompare(String(b.ingresso_at || `${b.data_turno}T${b.ora_ingresso || ''}`)) || String(a.id).localeCompare(String(b.id)));
    }
    function validShift(row) {
        return row.stato === 'approved' && ['normale', 'straordinario', 'trasferta'].includes(row.tipo) &&
            row.calcolo_versione === 2 && !!row.ingresso_at &&
            !!row.uscita_at && !!row.data_uscita &&
            (row.pausa_inizio_at ? !!row.pausa_fine_at :
                !row.pausa_inizio && !row.pausa_fine && !row.pausa_fine_at && !Number(row.pausa_minuti || 0));
    }
    function sourceShifts() {
        const seen = new Set();
        return monthDays(plan.month).flatMap(day => rowsFor(day, plan.source).filter(row => {
            if (seen.has(row.id)) return false;
            seen.add(row.id);
            return true;
        }).map(row => ({ ...row, firstDay: day })));
    }
    const pairKey = (day, target) => `${day}|${target}`;
    function sameInstant(a, b) {
        if (!a || !b) return !a && !b;
        const remainder = value => (String(value).match(/\.(\d+)/)?.[1] || '').padEnd(6, '0').slice(3);
        return Date.parse(a) === Date.parse(b) && remainder(a) === remainder(b);
    }
    function sameShift(a, b) {
        return validShift(a) && validShift(b) &&
            ['ingresso_at', 'uscita_at', 'pausa_inizio_at', 'pausa_fine_at'].every(field => sameInstant(a[field], b[field])) &&
            Number(a.pausa_minuti || 0) === Number(b.pausa_minuti || 0);
    }
    function alreadyAligned(day, target) {
        const source = rowsFor(day, plan.source);
        const other = rowsFor(day, target);
        return source.length > 0 && source.length === other.length &&
            !source.some(row => plan.drafts.some(draft => draft.id === row.id)) &&
            source.every((row, index) => sameShift(row, other[index]));
    }
    function invalidateDay(day) {
        const affected = new Set(rowsFor(day, plan.source).map(row => row.id));
        for (const source of sourceShifts()) {
            if (affected.has(source.id) || source.firstDay === day) {
                for (const target of plan.targets) {
                    plan.prepared.delete(pairKey(source.firstDay, target));
                    plan.reviewed.delete(pairKey(source.firstDay, target));
                }
            }
        }
        for (const target of plan.targets) {
            plan.prepared.delete(pairKey(day, target));
            plan.reviewed.delete(pairKey(day, target));
        }
    }
    function error(message) {
        el('monthlyAlignmentError').textContent = message;
        el('monthlyAlignmentError').classList.remove('hidden');
        if (!plan) return;
        const day = monthDays(plan.month).find(value => message.includes(date(value)));
        if (day) {
            plan.dayFilter = 'all';
            renderDays();
            window.openMonthlyAlignmentDay(day);
        }
        if (plan.activeDay) {
            el('monthlyAlignmentDayError').textContent = message;
            el('monthlyAlignmentDayError').classList.remove('hidden');
            el('monthlyAlignmentDayBody').scrollTop = 0;
        }
    }
    window.openMonthlyAlignment = function () {
        if (!attendanceComparison || attendanceComparison.loading) return;
        plan = {
            month: attendanceComparison.month, rows: attendanceComparison.rows.slice(),
            source: attendanceComparison.employeeId || '', targets: [], drafts: [], excluded: new Set(),
            reviewed: new Set(), mapping: new Map(), prepared: new Map(), dayFilter: 'all',
            activeDay: null, activeTarget: null, blocked: false
        };
        el('monthlyAlignmentError').classList.add('hidden');
        el('monthlyAlignmentModal').classList.remove('hidden');
        renderSetup();
        el('monthlyAlignmentDays').innerHTML = '';
        renderDays();
    };
    function closeAlignment() {
        el('monthlyAlignmentConfirmModal').classList.add('hidden');
        window.closeMonthlyAlignmentDay();
        plan = null;
        el('monthlyAlignmentModal').classList.add('hidden');
    }
    window.closeMonthlyAlignment = function () {
        if (saving) return;
        if (plan && (plan.targets.length || plan.drafts.length || plan.prepared.size)) {
            const dialog = el('monthlyAlignmentDiscardDialog');
            if (!dialog.open) {
                discardPlan = plan;
                dialog.showModal();
            }
            return;
        }
        closeAlignment();
    };
    window.confirmMonthlyAlignmentDiscard = function () {
        const dialog = el('monthlyAlignmentDiscardDialog');
        if (!dialog.open || saving || !plan || plan !== discardPlan) return;
        dialog.close();
        discardPlan = null;
        closeAlignment();
    };
    window.discardMonthlyAlignment = window.closeMonthlyAlignment;
    function renderSetup() {
        const people = allEmployees.filter(employee => String(employee.stato || '').toLowerCase() === 'attivo' ||
            plan.rows.some(row => row.user_id === employee.id));
        el('monthlyAlignmentSetup').innerHTML = `
            <div class="mb-4 flex flex-wrap items-center gap-2 text-xs font-semibold text-slate-500">
                <span class="rounded-full bg-white px-3 py-1.5 ring-1 ring-slate-200">MESE ${esc(plan.month)}</span>
                <span>Il campione è il riferimento → i destinatari sono modificati</span>
            </div>
            <div class="grid gap-4 lg:grid-cols-5">
                <div class="rounded-2xl border border-indigo-200 bg-white p-4 shadow-sm lg:col-span-2">
                    <div class="flex items-start gap-3"><span class="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-indigo-100 font-bold text-indigo-700">1</span>
                        <div><h4 class="font-bold text-slate-900">Scegli il campione</h4>
                        <p class="mt-1 text-xs text-slate-500">Le sue timbrature sono il riferimento.</p></div></div>
                    <fieldset class="mt-4"><legend class="text-sm font-semibold text-slate-700">Dipendente campione</legend>
                        <div class="mt-2 grid gap-2 sm:grid-cols-2 lg:grid-cols-1 xl:grid-cols-2">${people.map(employee =>
                            `<label class="flex cursor-pointer items-center gap-2 rounded-xl border px-3 py-2.5 text-sm font-semibold ${employee.id === plan.source ? 'border-indigo-400 bg-indigo-50 text-indigo-900' : 'border-slate-200 text-slate-700 hover:bg-slate-50'}"><input type="radio" name="monthlyAlignmentSource" value="${esc(employee.id)}" ${employee.id === plan.source ? 'checked' : ''} onchange="monthlyAlignmentSource(this.value)" class="accent-indigo-600"> ${esc(name(employee.id))}</label>`
                        ).join('')}</div>
                    </fieldset>
                    <p class="mt-3 text-xs text-slate-500">Il campione cambia solo se aggiungi un turno mancante.</p>
                </div>
                <div class="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm lg:col-span-3">
                    <div class="flex items-start gap-3"><span class="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-blue-100 font-bold text-blue-700">2</span>
                        <div class="flex-1"><h4 class="font-bold text-slate-900">Scegli chi modificare</h4>
                        <p class="mt-1 text-xs text-slate-500">Solo i dipendenti selezionati saranno allineati al campione.</p></div></div>
                    <div class="mt-3 flex flex-wrap items-center justify-between gap-2 text-xs">
                        <span class="font-bold text-slate-500">${plan.targets.length} selezionati</span>
                        <div class="flex gap-3"><button type="button" onclick="monthlyAlignmentSelectAll(true)" class="font-bold text-indigo-700">Seleziona tutti</button><button type="button" onclick="monthlyAlignmentSelectAll(false)" class="font-bold text-slate-500">Deseleziona</button></div>
                    </div>
                    <div class="mt-2 grid gap-2 sm:grid-cols-2">${people.filter(employee => employee.id !== plan.source).map(employee =>
                        `<label class="flex cursor-pointer items-center gap-2 rounded-xl border ${plan.targets.includes(employee.id) ? 'border-blue-300 bg-blue-50 text-blue-900' : 'border-slate-200 bg-white text-slate-700'} px-3 py-2.5 text-sm font-semibold"><input type="checkbox" value="${esc(employee.id)}" ${plan.targets.includes(employee.id) ? 'checked' : ''} onchange="monthlyAlignmentTarget('${esc(employee.id)}', this.checked)" class="accent-blue-600"> ${esc(name(employee.id))}</label>`
                    ).join('')}</div>
                </div>
            </div>`;
    }
    window.monthlyAlignmentSource = function (id) {
        if (id === plan.source) return;
        if ((plan.prepared.size || plan.drafts.length) &&
            !confirm('Cambiare il campione annulla le proposte e i turni aggiunti non ancora salvati. Continuare?')) {
            renderSetup();
            return;
        }
        plan.source = id;
        plan.targets = plan.targets.filter(target => target !== id);
        plan.drafts = [];
        plan.excluded.clear();
        plan.reviewed.clear();
        plan.mapping.clear();
        plan.prepared.clear();
        renderSetup();
        renderDays();
        [...el('monthlyAlignmentSetup').querySelectorAll('input[name="monthlyAlignmentSource"]')]
            .find(input => input.value === id)?.focus();
    };
    window.monthlyAlignmentTarget = function (id, checked) {
        if (!checked && [...plan.prepared.keys()].some(key => key.endsWith(`|${id}`)) &&
            !confirm(`Rimuovere ${name(id)} annulla le sue proposte non ancora salvate. Continuare?`)) {
            renderSetup();
            return;
        }
        if (checked && !plan.targets.includes(id)) plan.targets.push(id);
        if (!checked) plan.targets = plan.targets.filter(target => target !== id);
        if (!checked) {
            for (const key of plan.mapping.keys()) if (key.endsWith(`|${id}`)) plan.mapping.delete(key);
            for (const key of plan.prepared.keys()) if (key.endsWith(`|${id}`)) plan.prepared.delete(key);
            for (const key of plan.reviewed) if (key.endsWith(`|${id}`)) plan.reviewed.delete(key);
        }
        renderSetup();
        renderDays();
        [...el('monthlyAlignmentSetup').querySelectorAll('input[type="checkbox"]')]
            .find(input => input.value === id)?.focus();
    };
    window.monthlyAlignmentSelectAll = function (checked) {
        if (!checked && plan.prepared.size &&
            !confirm('Deselezionare tutti annulla le proposte non ancora salvate. Continuare?')) return;
        plan.targets = checked ? allEmployees.filter(employee => employee.id !== plan.source &&
            (String(employee.stato || '').toLowerCase() === 'attivo' || plan.rows.some(row => row.user_id === employee.id)))
            .map(employee => employee.id) : [];
        if (!checked) {
            plan.mapping.clear();
            plan.prepared.clear();
            plan.reviewed.clear();
        }
        renderSetup();
        renderDays();
    };
    window.monthlyAlignmentExclude = function (day, excluded) {
        invalidateDay(day);
        if (excluded) plan.excluded.add(day);
        else plan.excluded.delete(day);
        clearErrors();
        renderDays();
        renderDay();
        el('monthlyAlignmentDayExclude').focus();
    };
    window.monthlyAlignmentReview = function (day, reviewed) {
        const key = pairKey(day, plan.activeTarget);
        if (reviewed) plan.reviewed.add(key);
        else plan.reviewed.delete(key);
        plan.prepared.delete(key);
        clearErrors();
        renderDays();
        renderDay();
        el('monthlyAlignmentDayReview').focus();
    };
    window.monthlyAlignmentMap = function (source, target, value) {
        plan.mapping.set(`${source}|${target}`, value);
        const shift = sourceShifts().find(row => row.id === source);
        if (shift) plan.prepared.delete(pairKey(shift.firstDay, target));
        clearErrors();
        renderDays();
        renderDay({ source, target, value });
    };
    window.monthlyAlignmentFilter = function (filter) {
        plan.dayFilter = filter;
        renderDays();
    };
    window.openMonthlyAlignmentDay = function (day) {
        if (!plan || !monthDays(plan.month).includes(day)) return;
        plan.activeDay = day;
        plan.activeTarget = null;
        el('monthlyAlignmentDayError').classList.add('hidden');
        renderDay();
        el('monthlyAlignmentDayBody').scrollTop = 0;
        el('monthlyAlignmentDayModal').classList.remove('hidden');
        el('monthlyAlignmentDayClose').focus();
    };
    window.closeMonthlyAlignmentDay = function () {
        const day = plan?.activeDay;
        if (plan) { plan.activeDay = null; plan.activeTarget = null; }
        el('monthlyAlignmentDayModal').classList.add('hidden');
        if (day) el(`monthlyDay-${day}`)?.querySelector('button')?.focus();
    };
    window.monthlyAlignmentChooseTarget = function (target) {
        if (!plan?.activeDay || !plan.targets.includes(target)) return;
        plan.activeTarget = target;
        clearErrors();
        renderDay();
        el('monthlyAlignmentDayBody').scrollTop = 0;
        el('monthlyAlignmentDayClose').focus();
    };
    window.monthlyAlignmentChooseAnother = function () {
        if (!plan?.activeDay) return;
        plan.activeTarget = null;
        clearErrors();
        renderDay();
        el('monthlyAlignmentDayBody').scrollTop = 0;
        el('monthlyAlignmentDayClose').focus();
    };
    window.monthlyAlignmentDayKeydown = function (event) {
        if (event.key === 'Escape') {
            event.preventDefault();
            window.closeMonthlyAlignmentDay();
        } else if (event.key === 'Tab') {
            const controls = [...el('monthlyAlignmentDayModal').querySelectorAll('button, input, summary')]
                .filter(control => !control.disabled && control.getClientRects().length);
            if (!controls.length) return;
            const first = controls[0], last = controls[controls.length - 1];
            if (event.shiftKey && document.activeElement === first) {
                event.preventDefault();
                last.focus();
            } else if (!event.shiftKey && document.activeElement === last) {
                event.preventDefault();
                first.focus();
            }
        }
    };
    function clearErrors() {
        el('monthlyAlignmentError').classList.add('hidden');
        el('monthlyAlignmentDayError').classList.add('hidden');
    }
    window.monthlyAlignmentAddDraft = function (day) {
        try {
            const entry = el(`monthlyEntry-${day}`).value;
            const exit = el(`monthlyExit-${day}`).value;
            const exitDay = el(`monthlyExitDay-${day}`).value;
            const breakStart = el(`monthlyBreakStart-${day}`).value;
            const breakEnd = el(`monthlyBreakEnd-${day}`).value;
            if (!entry || !exit) throw new Error('Inserisci ingresso e uscita del turno.');
            const interval = window.AttendanceUtils.manualInterval(day, entry, exit, exitDay);
            const pause = window.AttendanceUtils.manualBreak({ ...interval, pausa_inizio: breakStart || null, pausa_fine: breakEnd || null });
            const row = {
                ...interval, ...pause, id: crypto.randomUUID(), user_id: plan.source,
                stato: 'approved', tipo: 'normale', calcolo_versione: 2,
                lastDay: window.AttendanceUtils.dateKey(new Date(new Date(interval.uscita_at).getTime() - 1))
            };
            for (const affected of monthDays(plan.month)) {
                if (affected >= row.data && affected <= row.lastDay) invalidateDay(affected);
            }
            plan.drafts.push(row);
            plan.excluded.delete(day);
            clearErrors();
            renderDays();
            renderDay();
        } catch (err) {
            error(err.message);
        }
    };
    window.monthlyAlignmentRemoveDraft = function (id) {
        const draft = plan.drafts.find(row => row.id === id);
        if (draft) for (const day of monthDays(plan.month)) {
            if (day >= draft.data && day <= draft.lastDay) invalidateDay(day);
        }
        plan.drafts = plan.drafts.filter(row => row.id !== id);
        for (const key of plan.mapping.keys()) if (key.startsWith(`${id}|`)) plan.mapping.delete(key);
        clearErrors();
        renderDays();
        renderDay();
    };
    function renderDays() {
        if (!plan.source || !plan.targets.length) {
            el('monthlyAlignmentDays').innerHTML = '<p class="rounded-xl bg-slate-50 p-4 text-sm text-slate-600">Scegli il campione e almeno un dipendente per iniziare.</p>';
            return;
        }
        const sources = sourceShifts();
        for (const day of monthDays(plan.month)) {
            sources.filter(row => row.firstDay === day).forEach((source, index) => {
                for (const target of plan.targets) {
                    const key = `${source.id}|${target}`;
                    if (!plan.mapping.has(key)) plan.mapping.set(key, rowsFor(day, target)[index]?.id || 'create');
                }
            });
        }
        const days = monthDays(plan.month).filter(day => rowsFor(day, plan.source).length ||
            plan.targets.some(target => rowsFor(day, target).length));
        if (!days.length) {
            el('monthlyAlignmentDays').innerHTML = '<p class="p-4 text-sm text-slate-600">Nessuna timbratura nel mese selezionato.</p>';
            return;
        }
        const attention = days.filter(day => statusForDay(day).attention).length;
        const excludedCount = days.filter(day => plan.excluded.has(day)).length;
        el('monthlyAlignmentDays').innerHTML = `
            <div class="mb-3 flex flex-wrap items-end justify-between gap-3">
                <div class="flex items-start gap-3"><span class="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-indigo-100 font-bold text-indigo-700">3</span>
                    <div><h4 class="font-bold text-slate-900">Controlla le giornate</h4>
                        <p class="mt-1 text-xs text-slate-500">Apri una giornata per verificare gli abbinamenti. I turni non abbinati restano invariati.</p></div></div>
                <div class="flex flex-wrap gap-2 text-xs"><span class="rounded-full bg-amber-100 px-3 py-1.5 font-bold text-amber-800">${attention} da verificare</span>
                    <span class="rounded-full bg-slate-200 px-3 py-1.5 font-semibold text-slate-600">${excludedCount} escluse</span></div>
            </div>
            <div class="mb-3 flex flex-wrap items-center gap-2 text-sm" role="group" aria-label="Filtra giornate">
                <button type="button" onclick="monthlyAlignmentFilter('all')" aria-pressed="${plan.dayFilter === 'all'}" class="rounded-lg px-3 py-2 font-semibold ${plan.dayFilter === 'all' ? 'bg-indigo-700 text-white' : 'bg-white text-slate-600 ring-1 ring-slate-200'}">Tutte (${days.length})</button>
                <button type="button" onclick="monthlyAlignmentFilter('attention')" aria-pressed="${plan.dayFilter === 'attention'}" class="rounded-lg px-3 py-2 font-semibold ${plan.dayFilter === 'attention' ? 'bg-indigo-700 text-white' : 'bg-white text-slate-600 ring-1 ring-slate-200'}">Da verificare (${attention})</button>
                <span class="text-xs text-slate-500">Solo le proposte confermate saranno incluse nel salvataggio.</span>
            </div>
            ${plan.dayFilter === 'attention' && !attention ? '<p class="mb-3 rounded-xl bg-white p-4 text-sm text-slate-500">Nessun avviso in questa selezione. Controlla comunque gli abbinamenti prima di confermare.</p>' : ''}
        ` + days.map(day => {
            const { reference, missing, extras, invalid, excluded, attention } = statusForDay(day);
            const badge = excluded ? 'Giornata esclusa' : !attention ? 'Controllo completato' : missing ? 'Campione senza timbrature' :
                invalid ? 'Campione da correggere' : extras ? 'Turni in più da verificare' : 'Controlla abbinamenti';
            const prepared = plan.targets.filter(target => targetState(day, target).startsWith('Proposta pronta')).length;
            return `<section id="monthlyDay-${day}" ${plan.dayFilter === 'attention' && !attention ? 'hidden' : ''} class="mb-2 overflow-hidden rounded-xl border ${attention ? 'border-amber-300' : 'border-slate-200'} bg-white shadow-sm">
                <button type="button" onclick="openMonthlyAlignmentDay('${day}')" class="w-full p-4 text-left hover:bg-slate-50">
                    <span class="flex flex-wrap items-center justify-between gap-2">
                        <div class="flex items-center gap-3"><span class="flex h-10 w-10 items-center justify-center rounded-xl ${attention ? 'bg-amber-100 text-amber-800' : 'bg-indigo-50 text-indigo-700'} text-sm font-bold">${day.slice(8, 10)}</span>
                            <div><strong class="block text-slate-900">${date(day)}</strong><span class="text-xs text-slate-500">${reference.length} ${reference.length === 1 ? 'turno del campione' : 'turni del campione'} · ${prepared} proposte pronte</span></div></div>
                        <span class="flex items-center gap-3"><span class="rounded-full px-3 py-1 text-xs font-bold ${attention ? 'bg-amber-100 text-amber-800' : excluded ? 'bg-slate-100 text-slate-600' : 'bg-indigo-50 text-indigo-700'}">${badge}</span><span class="text-indigo-500" aria-hidden="true">→</span></span>
                    </span>
                </button>
            </section>`;
        }).join('');
    }

    function statusForDay(day) {
        const reference = rowsFor(day, plan.source);
        const missing = !reference.length && plan.targets.some(target => rowsFor(day, target).length);
        const extras = reference.length && plan.targets.some(target => rowsFor(day, target).length > reference.length);
        const invalid = reference.some(row => !validShift(row));
        const excluded = plan.excluded.has(day);
        return { reference, missing, extras, invalid, excluded,
            attention: !excluded && plan.targets.some(target => targetState(day, target) === 'Da verificare') };
    }
    function targetState(day, target) {
        if (plan.excluded.has(day)) return 'Giornata esclusa';
        const prepared = plan.prepared.get(pairKey(day, target));
        if (prepared) {
            const changes = sourceShifts().filter(row => row.firstDay === day).some(source => {
                const value = prepared.get(source.id);
                const current = rowsFor(day, target).find(row => row.id === value);
                return value !== 'keep' && (!current || !sameShift(source, current));
            });
            if (changes) return 'Proposta pronta · non salvata';
            if (!alreadyAligned(day, target)) return 'Verificato · nessuna modifica';
        }
        if (alreadyAligned(day, target)) return 'Già allineato';
        if (!rowsFor(day, plan.source).length && !rowsFor(day, target).length) return 'Nessuna timbratura';
        return 'Da verificare';
    }

    function shiftCard(row, compare) {
        const clock = value => value ? esc(String(value).slice(0, 8)) : '—';
        const start = row.data_turno || row.data;
        const end = row.data_uscita || start;
        const pauseLabel = value => value.pausa_inizio
            ? `${value.pausa_inizio_at ? date(window.AttendanceUtils.dateKey(value.pausa_inizio_at)) + ' ' : ''}${clock(value.pausa_inizio)} – ${value.pausa_fine_at ? date(window.AttendanceUtils.dateKey(value.pausa_fine_at)) + ' ' : ''}${clock(value.pausa_fine)}`
            : value.pausa_fine ? 'Pausa incompleta' : Number(value.pausa_minuti || 0) ? `${esc(value.pausa_minuti)} minuti (orari non disponibili)` : 'Nessuna';
        const different = (left, right) => compare && left !== right ? 'text-amber-700' : 'text-slate-900';
        const startStyle = different(`${start}|${clock(row.ora_ingresso)}`, compare && `${compare.data_turno || compare.data}|${clock(compare.ora_ingresso)}`);
        const endStyle = different(`${end}|${clock(row.ora_uscita)}`, compare && `${compare.data_uscita || compare.data_turno || compare.data}|${clock(compare.ora_uscita)}`);
        const pauseStyle = different(pauseLabel(row), compare && pauseLabel(compare));
        return `<div class="grid gap-3 sm:grid-cols-3 text-sm">
            <div><span class="block text-xs font-bold text-slate-500">INGRESSO</span><strong class="block ${startStyle}">${clock(row.ora_ingresso)}</strong><span class="text-xs ${startStyle}">${date(start)}</span></div>
            <div><span class="block text-xs font-bold text-slate-500">USCITA</span><strong class="block ${endStyle}">${clock(row.ora_uscita)}</strong><span class="text-xs ${endStyle}">${row.ora_uscita ? date(end) : 'Turno aperto'}</span></div>
            <div><span class="block text-xs font-bold text-slate-500">PAUSA</span><span class="${pauseStyle}">${pauseLabel(row)}</span></div>
        </div>${!validShift(row) ? '<p class="mt-2 text-xs font-bold text-red-700">Timbratura da correggere prima dell’allineamento.</p>' : ''}`;
    }

    function renderDay(focusMatch) {
        if (!plan?.activeDay) return;
        const day = plan.activeDay;
        const { reference, missing, invalid, excluded } = statusForDay(day);
        const sources = sourceShifts();
        const referenceHere = sources.filter(row => row.firstDay === day);
        const target = plan.activeTarget;
        el('monthlyAlignmentDayTitle').textContent = `Giornata ${date(day)}`;
        el('monthlyAlignmentDaySubtitle').textContent = target
            ? 'Confronta gli orari e scegli cosa allineare.'
            : 'Scegli un dipendente alla volta per controllare le sue timbrature.';
        if (!target) {
            el('monthlyAlignmentDayContent').innerHTML = `
                <div class="rounded-2xl bg-gradient-to-br from-indigo-50 to-blue-50 p-5 ring-1 ring-indigo-100">
                    <p class="text-xs font-bold uppercase tracking-wider text-indigo-600">Campione di riferimento</p>
                    <p class="mt-1 text-lg font-bold text-slate-900">${esc(name(plan.source))}</p>
                    <p class="mt-1 text-sm text-slate-600">${reference.length} ${reference.length === 1 ? 'turno nella giornata' : 'turni nella giornata'} · scegli chi confrontare qui sotto.</p>
                </div>
                ${missing ? '<p class="mt-4 rounded-xl bg-amber-50 p-4 text-sm text-amber-900">Il campione non ha timbrature: apri un dipendente per aggiungere un turno al campione oppure mantieni invariata la giornata.</p>' : ''}
                ${invalid && !excluded ? '<p class="mt-4 rounded-xl bg-amber-50 p-4 text-sm text-amber-900">Il campione ha timbrature da correggere manualmente prima di allineare questa giornata.</p>' : ''}
                <div class="mt-6 flex items-end justify-between gap-3"><div><h4 class="text-lg font-bold text-slate-900">Chi vuoi controllare?</h4>
                    <p class="mt-1 text-sm text-slate-500">“Già allineato” riguarda orari e pause. Le proposte pronte non sono ancora salvate.</p></div></div>
                <div class="mt-3 grid gap-3 sm:grid-cols-2">${plan.targets.map(person => {
                    const state = targetState(day, person);
                    const initials = name(person).split(/\s+/).slice(0, 2).map(part => part.charAt(0)).join('');
                    const style = state === 'Già allineato' || state.startsWith('Verificato') ? 'bg-emerald-50 text-emerald-700' :
                        state.startsWith('Proposta pronta') ? 'bg-indigo-100 text-indigo-700' : 'bg-amber-50 text-amber-800';
                    return `<button type="button" onclick="monthlyAlignmentChooseTarget('${esc(person)}')" class="flex items-center gap-3 rounded-2xl border border-slate-200 bg-white p-4 text-left shadow-sm hover:border-indigo-300 hover:shadow-md">
                        <span class="flex h-12 w-12 shrink-0 items-center justify-center rounded-xl bg-indigo-50 font-bold text-indigo-700">${esc(initials)}</span>
                        <span class="min-w-0 flex-1"><strong class="block text-slate-900">${esc(name(person))}</strong><span class="mt-1 inline-block rounded-full px-2 py-1 text-xs font-bold ${style}">${state}</span></span>
                        <span class="text-indigo-500" aria-hidden="true">→</span></button>`;
                }).join('')}</div>
                <label class="mt-5 flex items-start gap-2 rounded-xl border border-slate-200 bg-white p-4 text-sm font-semibold text-slate-700"><input id="monthlyAlignmentDayExclude" type="checkbox" ${excluded ? 'checked' : ''} onchange="monthlyAlignmentExclude('${day}', this.checked)" class="mt-1 accent-indigo-600"><span>Mantieni invariata questa giornata per tutti i destinatari.</span></label>`;
            el('monthlyAlignmentDayActions').innerHTML = '<button type="button" onclick="closeMonthlyAlignmentDay()" class="rounded-lg border border-slate-300 px-4 py-2 font-bold text-slate-700">Torna alle giornate</button>';
            return;
        }
        const targetRows = rowsFor(day, target);
        const targetExtras = reference.length && targetRows.length > reference.length;
        const state = targetState(day, target);
        el('monthlyAlignmentDayContent').innerHTML = `
            <div class="mb-4 flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-blue-100 bg-white p-4 shadow-sm">
                <div class="flex flex-wrap items-center gap-2 text-sm">
                    <span class="rounded-xl bg-indigo-50 px-3 py-2"><span class="block text-xs font-bold text-indigo-600">CAMPIONE</span><strong class="text-indigo-950">${esc(name(plan.source))}</strong></span>
                    <span class="px-1 text-lg font-bold text-blue-500" aria-label="allinea verso">→</span>
                    <span class="rounded-xl bg-cyan-50 px-3 py-2"><span class="block text-xs font-bold text-cyan-700">DA MODIFICARE</span><strong class="text-cyan-950">${esc(name(target))}</strong></span>
                </div>
                <span class="rounded-full px-3 py-1.5 text-xs font-bold ${state === 'Già allineato' || state.startsWith('Verificato') ? 'bg-emerald-100 text-emerald-800' : state.startsWith('Proposta pronta') ? 'bg-indigo-100 text-indigo-800' : 'bg-amber-100 text-amber-900'}">${state}</span>
            </div>
            ${missing && targetRows.length ? '<p class="mb-4 rounded-xl bg-amber-50 p-4 text-sm font-semibold text-amber-900">Il campione non ha timbrature. Aggiungi un turno al campione oppure mantieni invariata la giornata.</p>' : ''}
            ${invalid && !excluded ? '<p class="mb-4 rounded-xl bg-amber-50 p-4 text-sm font-semibold text-amber-900">Il campione ha timbrature da correggere manualmente prima di allineare questa giornata.</p>' : ''}
            ${excluded ? '<p class="mt-4 rounded-xl bg-slate-200 p-4 text-sm text-slate-700">Questa giornata resta invariata per tutti i destinatari.</p>' : referenceHere.map((source, index) => `
                <section class="mt-4">${renderMatch(day, source, target, index + 1)}</section>`).join('')}
            <details class="mt-5 rounded-2xl border border-indigo-200 bg-indigo-50 p-4" ${reference.some(row => plan.drafts.some(draft => draft.id === row.id) || !referenceHere.some(source => source.id === row.id)) || !reference.length ? 'open' : ''}>
                <summary class="cursor-pointer text-sm font-bold text-indigo-800">Turni del campione · ${esc(name(plan.source))} (${reference.length})</summary>
                <p class="mt-1 text-xs text-indigo-700">Questi sono gli orari di riferimento. I turni che attraversano la mezzanotte sono mostrati per intero.</p>
                <div class="mt-3 space-y-2">${reference.length ? reference.map(row => `<div class="rounded-xl bg-white p-3">${shiftCard(row)}
                    ${plan.drafts.some(draft => draft.id === row.id) ? `<div class="mt-2 text-xs font-bold text-indigo-700">Da aggiungere al campione · <button type="button" class="text-red-700 underline" onclick="monthlyAlignmentRemoveDraft('${esc(row.id)}')">Rimuovi</button></div>` : ''}
                    ${!referenceHere.some(source => source.id === row.id) ? '<p class="mt-2 text-xs text-slate-500">Turno iniziato in una giornata precedente; l’abbinamento si modifica nella prima giornata visualizzata per il turno.</p>' : ''}
                </div>`).join('') : '<p class="text-sm text-slate-600">Nessuna timbratura del campione.</p>'}</div>
            </details>
            <details class="mt-4 rounded-xl border border-dashed border-indigo-300 bg-white p-4">
                <summary class="cursor-pointer text-sm font-bold text-indigo-700">+ Aggiungi un turno mancante al campione</summary>
                <p class="mt-2 text-xs text-slate-500">Aggiungere o rimuovere un turno richiede di confermare di nuovo le proposte interessate.</p>
                <div class="mt-3 flex flex-wrap gap-3 text-xs text-slate-600">
                    <label>Ingresso<input id="monthlyEntry-${day}" type="time" class="mt-1 block rounded-lg border border-slate-300 p-2"></label>
                    <label>Uscita<input id="monthlyExit-${day}" type="time" class="mt-1 block rounded-lg border border-slate-300 p-2"></label>
                    <label>Data uscita<input id="monthlyExitDay-${day}" type="date" value="${day}" class="mt-1 block rounded-lg border border-slate-300 p-2"></label>
                    <label>Inizio pausa<input id="monthlyBreakStart-${day}" type="time" class="mt-1 block rounded-lg border border-slate-300 p-2"></label>
                    <label>Fine pausa<input id="monthlyBreakEnd-${day}" type="time" class="mt-1 block rounded-lg border border-slate-300 p-2"></label>
                </div><button type="button" onclick="monthlyAlignmentAddDraft('${day}')" class="mt-3 rounded-lg bg-indigo-100 px-3 py-2 text-sm font-bold text-indigo-800">Aggiungi alla proposta</button>
            </details>
            <details class="mt-5 rounded-2xl border ${targetExtras && !excluded ? 'border-amber-300 bg-amber-50' : 'border-slate-200 bg-white'} p-4" ${targetExtras && !excluded ? 'open' : ''}>
                <summary class="cursor-pointer font-bold ${targetExtras && !excluded ? 'text-amber-900' : 'text-slate-800'}">${targetExtras && !excluded ? 'Turni in più da verificare' : 'Altri dettagli delle timbrature'} · ${esc(name(target))}</summary>
                <p class="mt-1 text-xs text-slate-500">I turni non abbinati restano invariati. Verifica anche quelli che proseguono da un altro giorno.</p>
                <div class="mt-3 space-y-2">${(() => {
                    const selected = new Set(sources.filter(source => !plan.excluded.has(source.firstDay) &&
                        (source.firstDay === day || plan.prepared.has(pairKey(source.firstDay, target))))
                        .map(source => plan.mapping.get(`${source.id}|${target}`)));
                    return targetRows.length ? targetRows.map(row => `<div class="rounded-xl border border-slate-200 bg-white p-3">
                        <p class="mb-2 text-xs font-bold ${!excluded && selected.has(row.id) ? 'text-indigo-700' : 'text-slate-500'}">${!excluded && selected.has(row.id) ? 'Abbinato nella proposta' : 'Resta invariato nella proposta'}</p>${shiftCard(row)}</div>`).join('') : '<p class="text-sm text-slate-500">Nessuna timbratura.</p>';
                })()}</div>
                ${targetExtras && !excluded ? `<label class="mt-4 flex items-start gap-2 rounded-xl bg-white p-3 text-sm font-semibold text-amber-900"><input id="monthlyAlignmentDayReview" type="checkbox" ${plan.reviewed.has(pairKey(day, target)) ? 'checked' : ''} onchange="monthlyAlignmentReview('${day}', this.checked)" class="mt-1 accent-indigo-600"><span>Ho verificato i turni in più di ${esc(name(target))}: quelli non abbinati restano invariati.</span></label>` : ''}
            </details>`;
        el('monthlyAlignmentDayActions').innerHTML = `
            <button type="button" onclick="monthlyAlignmentChooseAnother()" class="rounded-lg border border-slate-300 px-4 py-2 font-bold text-slate-700">← Scegli un altro</button>
            ${!excluded && referenceHere.length ? `<button type="button" onclick="monthlyAlignmentPrepare()" class="rounded-lg bg-indigo-700 px-4 py-2 font-bold text-white hover:bg-indigo-800">Conferma proposta</button>` : ''}`;
        if (focusMatch) {
            const input = [...el('monthlyAlignmentDayContent').querySelectorAll('input[type="radio"]')].find(item =>
                item.name === `match-${focusMatch.source}-${focusMatch.target}` && item.value === focusMatch.value);
            if (input) {
                input.closest('details').open = true;
                input.focus();
            }
        }

    }

    window.monthlyAlignmentPrepare = function () {
        if (!plan?.activeDay || !plan.activeTarget) return;
        const day = plan.activeDay, target = plan.activeTarget;
        const assignments = new Map(sourceShifts().filter(row => row.firstDay === day)
            .map(source => [source.id, plan.mapping.get(`${source.id}|${target}`)]));
        try {
            const selection = new Map([[pairKey(day, target), assignments]]);
            buildMonthlyPlan(selection, null, true);
            plan.prepared.set(pairKey(day, target), assignments);
            clearErrors();
            renderDays();
            window.monthlyAlignmentChooseAnother();
        } catch (err) {
            el('monthlyAlignmentDayError').textContent = err.message;
            el('monthlyAlignmentDayError').classList.remove('hidden');
            el('monthlyAlignmentDayBody').scrollTop = 0;
        }
    };

    function renderMatch(day, source, target, index) {
        const available = rowsFor(day, target);
        const selected = plan.mapping.get(`${source.id}|${target}`);
        const current = available.find(row => row.id === selected);
        const duplicate = current && sourceShifts().some(other => {
            if (other.id === source.id || plan.excluded.has(other.firstDay)) return false;
            const value = other.firstDay === day ? plan.mapping.get(`${other.id}|${target}`) :
                plan.prepared.get(pairKey(other.firstDay, target))?.get(other.id);
            return value === current.id;
        });
        const options = [
            ...available.map(row => ({ value: row.id, label: 'Modifica questo turno', detail: shiftLabel(row) })),
            { value: 'create', label: 'Aggiungi un nuovo turno', detail: 'Il destinatario riceverà un nuovo turno con gli orari del campione.' },
            { value: 'keep', label: 'Non modificare', detail: 'Nessuna modifica per questo destinatario e questo turno.' }
        ];
        const action = current ? 'Modifica il turno abbinato' : selected === 'keep' ? 'Nessuna modifica' : 'Aggiungi un turno';
        return `<div class="overflow-hidden rounded-2xl border border-blue-100 bg-white shadow-sm">
            <div class="flex flex-wrap items-center justify-between gap-2 border-b border-blue-100 bg-blue-50 px-4 py-3">
                <h4 class="flex items-center gap-2 font-bold text-slate-900"><span aria-hidden="true" class="flex h-8 w-8 items-center justify-center rounded-lg bg-blue-600 text-sm text-white">${index}</span> Turno ${index}</h4>
                <span class="rounded-full bg-white px-3 py-1 text-xs font-semibold text-blue-800">${action}</span>
            </div>
            <div class="p-4">
            ${current && current.tipo !== source.tipo ? '<p class="mt-2 text-xs text-slate-500">Il tipo di timbratura del destinatario è diverso e rimane invariato.</p>' : ''}
            ${duplicate ? '<p class="mt-2 rounded-lg bg-amber-50 p-2 text-xs font-bold text-amber-900">Questo turno è abbinato anche a un altro turno del campione: scegli un altro abbinamento.</p>' : ''}
            <div class="grid gap-3 md:grid-cols-2">
                <div class="rounded-xl border border-orange-100 bg-orange-50 p-3"><p class="mb-2 text-xs font-bold text-orange-800">ATTUALE · ${esc(name(target))}</p>
                    ${current ? shiftCard(current) : `<p class="text-sm text-slate-600">${selected === 'keep' ? 'Nessun turno selezionato: rimane tutto invariato.' : 'Nuovo turno: nessuna timbratura viene sostituita.'}</p>`}</div>
                <div class="rounded-xl ${selected === 'keep' ? 'border border-slate-200 bg-slate-50' : 'border border-emerald-100 bg-emerald-50'} p-3"><p class="mb-2 text-xs font-bold text-emerald-800">DOPO · ${esc(name(target))}</p>
                    ${selected === 'keep' ? '<p class="text-sm text-slate-600">Nessuna modifica.</p>' : shiftCard(source, current)}
                    ${current ? '<p class="mt-2 text-xs text-amber-700">In evidenza i valori diversi da quelli attuali.</p>' : ''}</div>
            </div>
            <details class="mt-3 rounded-xl border border-blue-200 bg-blue-50 p-3"><summary class="cursor-pointer text-sm font-bold text-blue-800">Cambia abbinamento o azione</summary>
                <fieldset class="mt-3 space-y-2"><legend class="text-xs text-slate-500">Seleziona un turno oppure scegli un’altra azione.</legend>
                    ${options.map(option => `<label class="flex cursor-pointer items-start gap-3 rounded-xl border p-3 ${selected === option.value ? 'border-indigo-400 bg-indigo-50' : 'border-slate-200 hover:bg-slate-50'}">
                        <input type="radio" name="match-${esc(source.id)}-${esc(target)}" value="${esc(option.value)}" ${selected === option.value ? 'checked' : ''} onchange="monthlyAlignmentMap('${esc(source.id)}','${esc(target)}',this.value)" class="mt-1 accent-indigo-600">
                        <span><strong class="block text-sm text-slate-800">${esc(option.label)}</strong><span class="block mt-1 text-xs text-slate-600">${esc(option.detail)}</span></span></label>`).join('')}
                </fieldset>
            </details></div>
        </div>`;
    }

    function buildMonthlyPlan(prepared = plan.prepared, targetFilter = null, allowEmpty = false) {
        if (!plan?.source || !plan.targets.length) throw new Error('Scegli un campione e almeno un dipendente.');
        const days = monthDays(plan.month);
        const allSources = sourceShifts();
        const chosen = [];
        const selectedTargets = new Set();
        for (const [key, assignments] of prepared) {
            const day = key.slice(0, 10), target = key.slice(11);
            if (targetFilter && !targetFilter.has(target)) continue;
            if (!plan.targets.includes(target) || plan.excluded.has(day)) throw new Error(`${date(day)}: proposta non più valida. Controlla la giornata.`);
            const reference = rowsFor(day, plan.source);
            const targetRows = rowsFor(day, target);
            if (!reference.length && targetRows.length) {
                throw new Error(`${date(day)}: aggiungi un turno al campione oppure mantieni invariata la giornata.`);
            }
            if (reference.length && targetRows.length > reference.length && !plan.reviewed.has(key)) {
                throw new Error(`${date(day)}: verifica e conferma i turni in più degli altri dipendenti.`);
            }
            if (reference.some(row => !validShift(row))) {
                throw new Error(`${date(day)}: il campione ha turni aperti, storici, eventi o timbrature non approvate. Correggili oppure escludi la giornata.`);
            }
            const sources = allSources.filter(row => row.firstDay === day);
            if (sources.length !== assignments.size || !sources.length) {
                throw new Error(`${date(day)}: i turni sono cambiati. Controlla e conferma di nuovo la proposta.`);
            }
            for (const source of sources) {
                const value = assignments.get(source.id);
                if (!value) throw new Error('Gli abbinamenti sono cambiati: controlla di nuovo le giornate.');
                if (value === 'keep') continue;
                if (days.some(affected => plan.excluded.has(affected) && rowsFor(affected, plan.source).some(row => row.id === source.id))) {
                    throw new Error(`${shiftLabel(source)}: il turno del campione attraversa una giornata esclusa. Risolvi la scelta prima di proseguire.`);
                }
                let targetRow = null;
                if (value !== 'create') {
                    targetRow = rowsFor(source.firstDay, target).find(row => row.id === value);
                    if (!targetRow || !validShift(targetRow)) {
                        throw new Error(`${date(source.firstDay)}: il turno di ${name(target)} non è modificabile; correggilo o scegli un altro abbinamento.`);
                    }
                    if (selectedTargets.has(targetRow.id)) throw new Error(`Un turno di ${name(target)} è abbinato più volte.`);
                    if (days.some(day => plan.excluded.has(day) && rowsFor(day, target).some(row => row.id === targetRow.id))) {
                        throw new Error(`${shiftLabel(targetRow)}: il turno di ${name(target)} attraversa una giornata esclusa.`);
                    }
                    selectedTargets.add(targetRow.id);
                }
                if (!targetRow || !sameShift(source, targetRow)) chosen.push({ source, target, targetRow });
            }
        }
        const changedTargets = new Set(chosen.filter(choice => choice.targetRow).map(choice => choice.targetRow.id));
        const selectedDrafts = plan.drafts.filter(row => chosen.some(choice => choice.source.id === row.id));
        const allSourceRows = [...new Map([...plan.rows.filter(row => row.user_id === plan.source), ...selectedDrafts]
            .map(row => [row.id, row])).values()].filter(row => validShift(row));
        for (const draft of selectedDrafts) {
            if (allSourceRows.some(row => row.id !== draft.id &&
                Date.parse(row.ingresso_at) < Date.parse(draft.uscita_at) && Date.parse(row.uscita_at) > Date.parse(draft.ingresso_at))) {
                throw new Error(`Il nuovo turno ${shiftLabel(draft)} si sovrappone a un turno del campione.`);
            }
        }
        for (const choice of chosen) {
            const otherRows = [...new Map(plan.rows.filter(row => row.user_id === choice.target &&
                !changedTargets.has(row.id) && row.stato !== 'rejected').map(row => [row.id, row])).values()];
            if (otherRows.some(row => {
                const start = row.data_turno || row.data;
                const end = row.data_uscita || ((!row.ora_uscita && row.ora_ingresso) ? '9999-12-31' : start);
                const sourceStart = choice.source.data_turno || choice.source.data;
                if (start > choice.source.data_uscita || end < sourceStart) return false;
                return !row.ingresso_at || !row.uscita_at ||
                    (Date.parse(row.ingresso_at) < Date.parse(choice.source.uscita_at) &&
                     Date.parse(row.uscita_at) > Date.parse(choice.source.ingresso_at));
            })) {
                throw new Error(`Il turno proposto per ${name(choice.target)} potrebbe sovrapporsi a un turno mantenuto. Controlla gli abbinamenti.`);
            }
            if (chosen.some(other => other !== choice && other.target === choice.target &&
                Date.parse(other.source.ingresso_at) < Date.parse(choice.source.uscita_at) &&
                Date.parse(other.source.uscita_at) > Date.parse(choice.source.ingresso_at))) {
                throw new Error(`${date(choice.source.firstDay)}: i turni proposti per ${name(choice.target)} si sovrappongono.`);
            }
        }
        if (!allowEmpty && !chosen.length) throw new Error('Non ci sono proposte confermate con modifiche da salvare.');
        return { chosen, drafts: selectedDrafts };
    }

    window.previewMonthlyAlignment = function () {
        try {
            if (plan?.blocked) throw new Error('Dati da aggiornare: chiudi e riapri il confronto prima di salvare.');
            plan.previewAvailable = [...new Set([...plan.prepared.keys()]
                .filter(key => targetState(key.slice(0, 10), key.slice(11)).startsWith('Proposta pronta'))
                .map(key => key.slice(11)))];
            if (!plan.previewAvailable.length) throw new Error('Non ci sono proposte confermate con modifiche da salvare.');
            plan.previewTargets = new Set(plan.previewAvailable);
            el('monthlyAlignmentReason').value = '';
            el('monthlyAlignmentError').classList.add('hidden');
            renderPreview();
            el('monthlyAlignmentConfirmModal').classList.remove('hidden');
        } catch (err) {
            error(err.message);
        }
    };
    window.monthlyAlignmentSaveTarget = function (target, checked) {
        if (checked) plan.previewTargets.add(target);
        else plan.previewTargets.delete(target);
        renderPreview();
        [...el('monthlyAlignmentPreview').querySelectorAll('input[type="checkbox"]')]
            .find(input => input.value === target)?.focus();
    };
    function renderPreview() {
        const available = plan.previewAvailable;
        let result;
        try {
            if (!plan.previewTargets.size) throw new Error('Seleziona almeno un dipendente da salvare.');
            result = buildMonthlyPlan(plan.prepared, plan.previewTargets);
            plan.preview = result;
            el('monthlyAlignmentConfirmError').classList.add('hidden');
            el('monthlyAlignmentSave').disabled = false;
        } catch (err) {
            plan.preview = null;
            el('monthlyAlignmentConfirmError').textContent = err.message;
            el('monthlyAlignmentConfirmError').classList.remove('hidden');
            el('monthlyAlignmentSave').disabled = true;
        }
        const chosen = result?.chosen || [];
        const modified = new Set(chosen.filter(choice => choice.targetRow).map(choice => choice.targetRow.id));
        const preserved = [...new Map(plan.rows.filter(row => plan.previewTargets.has(row.user_id) && !modified.has(row.id))
            .map(row => [row.id, row])).values()];
        el('monthlyAlignmentPreview').innerHTML = `
            <p class="rounded-xl bg-indigo-50 p-4 text-sm text-indigo-900">Invia le proposte ai dipendenti selezionati: gli orari attuali restano validi fino all'accettazione. I turni oltre mezzanotte sono trattati per intero. Se aggiungi turni al campione, anche lui deve prima accettarli.</p>
            <fieldset class="mt-4"><legend class="font-bold text-slate-900">Chi vuoi salvare?</legend>
                <div class="mt-2 grid gap-2 sm:grid-cols-2">${available.map(target => `<label class="flex items-center gap-2 rounded-xl border border-slate-200 p-3 text-sm font-bold">
                    <input type="checkbox" value="${esc(target)}" ${plan.previewTargets.has(target) ? 'checked' : ''} onchange="monthlyAlignmentSaveTarget('${esc(target)}', this.checked)" class="accent-indigo-600"> ${esc(name(target))}</label>`).join('')}</div>
            </fieldset>
            <p class="mt-4 text-sm"><strong>Campione:</strong> ${esc(name(plan.source))} · ${esc(plan.month)}</p>
            <p class="mt-2 text-sm"><strong>Da aggiungere al campione:</strong> ${result?.drafts.length || 0}</p>
            <ul class="ml-5 list-disc text-sm">${(result?.drafts || []).map(row => `<li>${esc(shiftLabel(row))}</li>`).join('')}</ul>
            <div class="mt-4 space-y-3">${chosen.map(choice => `<div class="rounded-xl border border-slate-200 p-4 text-sm">
                <p class="font-bold text-indigo-800">${esc(name(plan.source))} → ${esc(name(choice.target))}</p>
                <p class="mt-1 text-xs text-slate-500">Campione → dipendente modificato</p>
                <p class="mt-2 text-slate-600"><strong>Attuale:</strong> ${choice.targetRow ? esc(shiftLabel(choice.targetRow)) : 'nessun turno: creazione proposta'}</p>
                <p class="mt-1 text-slate-900"><strong>Dopo:</strong> ${esc(shiftLabel(choice.source))}</p></div>`).join('')}</div>
            <details class="mt-4 rounded-lg bg-slate-50 p-3 text-sm"><summary class="cursor-pointer font-bold">Turni dei selezionati mantenuti invariati (${preserved.length})</summary>
                <ul class="mt-2 space-y-1">${preserved.map(row => `<li>${esc(name(row.user_id))} · ${esc(shiftLabel(row))}</li>`).join('')}</ul></details>
            <p class="mt-3 text-xs text-slate-500">Sono incluse solo le giornate confermate. Il salvataggio richiede la migrazione mensile sul database. Le assenze del calendario non sono considerate.</p>`;
    }
    window.closeMonthlyAlignmentPreview = function () {
        if (!saving) el('monthlyAlignmentConfirmModal').classList.add('hidden');
    };
    window.saveMonthlyAlignment = async function () {
        if (!plan?.preview || plan.blocked || saving) return;
        const reason = el('monthlyAlignmentReason').value.trim();
        const errorElement = el('monthlyAlignmentConfirmError');
        if (!reason) {
            errorElement.textContent = 'Inserisci il motivo dell’allineamento.';
            errorElement.classList.remove('hidden');
            return;
        }
        saving = true;
        el('monthlyAlignmentBack').disabled = true;
        el('monthlyAlignmentSave').disabled = true;
        errorElement.classList.add('hidden');
        let result;
        const savedTargets = new Set(plan.previewTargets);
        const savedDrafts = new Set(plan.preview.drafts.map(row => row.id));
        try {
            const { data, error: rpcError } = await window.supabaseClient.rpc('propose_attendance_month_alignment', {
                p_source: plan.source, p_month: `${plan.month}-01`, p_reason: reason,
                p_targets: [...savedTargets],
                p_expected: [...new Map(plan.rows.filter(row => row.user_id === plan.source || savedTargets.has(row.user_id))
                    .map(row => [row.id, { id: row.id, user_id: row.user_id, updated_at: row.updated_at ?? null }])).values()],
                p_excluded: [...plan.excluded],
                p_new_sources: plan.preview.drafts.map(({ lastDay, user_id, stato, ...row }) => row),
                p_assignments: plan.preview.chosen.map(choice => ({
                    source_id: choice.source.id, target_id: choice.target, target_row_id: choice.targetRow?.id || null
                }))
            });
            if (rpcError) throw rpcError;
            if (!data || data.proposals !== savedTargets.size + (savedDrafts.size ? 1 : 0) ||
                (savedDrafts.size && typeof data.source_proposal !== 'string')) {
                throw new Error('Risposta inattesa dal database.');
            }
            result = data;
        } catch (err) {
            console.error('Errore allineamento mensile:', err);
            errorElement.textContent = `Impossibile confermare l’esito: ${err.message}. Aggiorna e verifica i dati prima di riprovare.`;
            errorElement.classList.remove('hidden');
        }
        if (!result) {
            saving = false;
            el('monthlyAlignmentBack').disabled = false;
            el('monthlyAlignmentSave').disabled = false;
            return;
        }
        el('monthlyAlignmentPreview').innerHTML = '<p class="rounded-xl bg-indigo-50 p-4 text-sm text-indigo-900">Proposte inviate. Gli orari sono invariati fino all’accettazione.</p>';
        plan.blocked = true;
        for (const key of plan.prepared.keys()) if (savedTargets.has(key.slice(11))) plan.prepared.delete(key);
        for (const key of plan.reviewed) if (savedTargets.has(key.slice(11))) plan.reviewed.delete(key);
        for (const key of plan.mapping.keys()) if (savedTargets.has(key.slice(key.lastIndexOf('|') + 1))) plan.mapping.delete(key);
        showNotification(`${result.proposals} proposte inviate. Gli orari restano invariati fino all’accettazione.`, 'success');
        if (savedDrafts.size) {
            el('monthlyAlignmentError').textContent = 'Proposte inviate. I turni nuovi devono essere accettati dal campione; chiudi e riapri il confronto prima di preparare altre proposte.';
            el('monthlyAlignmentError').classList.remove('hidden');
            saving = false;
            el('monthlyAlignmentBack').disabled = false;
            el('monthlyAlignmentSave').disabled = false;
            window.closeMonthlyAlignmentPreview();
            return;
        }
        try {
            const start = `${plan.month}-01`;
            const end = window.AttendanceUtils.addDays(new Date(Date.UTC(Number(plan.month.slice(0, 4)), Number(plan.month.slice(5, 7)), 1)).toISOString().slice(0, 10), -1);
            const fresh = await loadDailyRecords(start, end);
            const unchanged = row => row.user_id === plan.source || (plan.targets.includes(row.user_id) && !savedTargets.has(row.user_id));
            const signature = rows => JSON.stringify([...new Map(rows.filter(unchanged)
                .filter(row => !savedDrafts.has(row.id))
                .map(row => [row.id, [row.id, row.user_id, row.updated_at ?? null]])).values()]
                .sort((a, b) => String(a[0]).localeCompare(String(b[0]))));
            if (signature(plan.rows) !== signature(fresh)) {
                throw new Error('Le timbrature del campione o degli altri destinatari sono cambiate.');
            }
            plan.rows = fresh;
            attendanceComparison.rows = fresh;
            renderAttendanceComparison();
            plan.blocked = false;
            renderSetup();
            renderDays();
        } catch (err) {
            console.error('Errore aggiornamento dopo allineamento mensile:', err);
            el('monthlyAlignmentError').textContent = `Proposte inviate, ma le bozze rimanenti non sono verificabili: ${err.message} Chiudi e riapri il confronto prima di continuare.`;
            el('monthlyAlignmentError').classList.remove('hidden');
            showNotification('Proposte inviate, ma è necessario riaprire il confronto prima di continuare.', 'error');
            saving = false;
            el('monthlyAlignmentBack').disabled = false;
            el('monthlyAlignmentSave').disabled = false;
            window.closeMonthlyAlignmentPreview();
            return;
        }
        saving = false;
        el('monthlyAlignmentBack').disabled = false;
        el('monthlyAlignmentSave').disabled = false;
        window.closeMonthlyAlignmentPreview();
        try {
            await loadData();
            await loadLiveStatus();
        } catch (err) {
            console.error('Errore aggiornamento dopo allineamento mensile:', err);
            showNotification(`Proposte inviate, ma aggiornamento non riuscito: ${err.message}`, 'error');
        }
    };
}());
