(function (root) {
    'use strict';
    const u = root.AttendanceUtils;
    const $ = id => document.getElementById(id);
    let dialog, draft, field, month, opener;
    const format = day => day ? new Intl.DateTimeFormat('it-IT', {
        day: '2-digit', month: 'short', year: 'numeric', timeZone: 'UTC'
    }).format(new Date(`${day}T12:00:00Z`)) : 'Seleziona data';
    function range(kind, today = u.dateKey()) {
        const first = `${today.slice(0, 7)}-01`;
        const date = new Date(`${first}T12:00:00Z`);
        const monthEnd = value => {
            const next = new Date(`${value}T12:00:00Z`);
            next.setUTCMonth(next.getUTCMonth() + 1);
            return u.addDays(next.toISOString().slice(0, 10), -1);
        };
        if (kind === 'today') return { start: today, end: today };
        if (kind === 'week') {
            const weekday = new Date(`${today}T12:00:00Z`).getUTCDay();
            const start = u.addDays(today, -((weekday + 6) % 7));
            return { start, end: u.addDays(start, 6) };
        }
        if (kind === 'previous') {
            date.setUTCMonth(date.getUTCMonth() - 1);
            const start = date.toISOString().slice(0, 10);
            return { start, end: monthEnd(start) };
        }
        if (kind !== 'month') throw new Error('Periodo non riconosciuto');
        return { start: first, end: monthEnd(first) };
    }
    function sync() {
        const start = $('filterStartDate').value;
        const end = $('filterEndDate').value;
        $('filterStartButton').textContent = format(start);
        $('filterEndButton').textContent = format(end);
        $('attendancePeriodLabel').textContent = start && end ? `${format(start)} — ${format(end)}` : '';
    }
    function commit(value) {
        $('filterStartDate').value = value.start;
        $('filterEndDate').value = value.end;
        sync();
        return root.loadData();
    }
    function close() {
        dialog.close();
        opener?.focus();
    }
    function ensureDialog() {
        if (dialog) return;
        dialog = document.createElement('dialog');
        dialog.className = 'attendance-calendar';
        dialog.setAttribute('aria-labelledby', 'attendanceCalendarTitle');
        dialog.innerHTML = `
            <header><h2 id="attendanceCalendarTitle">Scegli il periodo</h2><button type="button" class="calendar-close" aria-label="Chiudi calendario" data-close>×</button></header>
            <p class="calendar-subtitle">Seleziona la data iniziale e quella finale, poi applica.</p>
            <div class="calendar-fields">
                <button type="button" data-field="start"><small>DA DATA</small><strong></strong></button>
                <button type="button" data-field="end"><small>A DATA</small><strong></strong></button>
            </div>
            <div class="calendar-month"><button type="button" class="calendar-nav" data-month="-1" aria-label="Mese precedente">‹</button><h3 id="attendanceCalendarMonth" aria-live="polite"></h3><button type="button" class="calendar-nav" data-month="1" aria-label="Mese successivo">›</button></div>
            <div class="calendar-week" aria-hidden="true"><span>LUN</span><span>MAR</span><span>MER</span><span>GIO</span><span>VEN</span><span>SAB</span><span>DOM</span></div>
            <div class="calendar-days" role="group" aria-labelledby="attendanceCalendarMonth"></div>
            <p class="calendar-error" role="alert"></p>
            <div class="calendar-footer"><button type="button" data-close>Annulla</button><button type="button" class="calendar-apply">Applica periodo</button></div>`;
        document.body.appendChild(dialog);
        dialog.querySelectorAll('[data-close]').forEach(button => button.addEventListener('click', close));
        dialog.addEventListener('close', () => opener?.focus());
        dialog.querySelectorAll('[data-field]').forEach(button => button.addEventListener('click', () => {
            field = button.dataset.field;
            month = `${draft[field].slice(0, 7)}-01`;
            render();
        }));
        dialog.querySelectorAll('[data-month]').forEach(button => button.addEventListener('click', () => {
            const date = new Date(`${month}T12:00:00Z`);
            date.setUTCMonth(date.getUTCMonth() + Number(button.dataset.month));
            month = date.toISOString().slice(0, 10);
            render();
        }));
        dialog.querySelector('.calendar-apply').addEventListener('click', () => {
            if (draft.end < draft.start) {
                dialog.querySelector('.calendar-error').textContent = 'La data finale non può precedere quella iniziale.';
                return;
            }
            close();
            commit(draft);
        });
    }
    function render() {
        dialog.querySelectorAll('[data-field]').forEach(button => {
            button.setAttribute('aria-pressed', String(field === button.dataset.field));
            button.querySelector('strong').textContent = format(draft[button.dataset.field]);
        });
        $('attendanceCalendarMonth').textContent = new Intl.DateTimeFormat('it-IT', {
            month: 'long', year: 'numeric', timeZone: 'UTC'
        }).format(new Date(`${month}T12:00:00Z`));
        dialog.querySelector('.calendar-error').textContent = '';
        const grid = dialog.querySelector('.calendar-days');
        const focusedDay = grid.contains(document.activeElement) ? document.activeElement.dataset.day : null;
        grid.replaceChildren();
        const weekday = new Date(`${month}T12:00:00Z`).getUTCDay();
        const first = u.addDays(month, -((weekday + 6) % 7));
        const today = u.dateKey();
        for (let i = 0; i < 42; i++) {
            const day = u.addDays(first, i);
            const button = document.createElement('button');
            button.type = 'button';
            button.dataset.day = day;
            button.textContent = String(Number(day.slice(8)));
            button.setAttribute('aria-label', format(day));
            const selected = day === draft.start || day === draft.end;
            button.setAttribute('aria-pressed', String(selected));
            if (day === today) button.setAttribute('aria-current', 'date');
            button.className = [
                day.slice(0, 7) !== month.slice(0, 7) ? 'is-outside' : '',
                day > draft.start && day < draft.end ? 'is-range' : '',
                selected ? 'is-selected' : '', day === today ? 'is-today' : ''
            ].filter(Boolean).join(' ');
            button.addEventListener('click', () => {
                draft[field] = day;
                if (field === 'start') {
                    if (draft.end < day) draft.end = day;
                    field = 'end';
                }
                render();
            });
            grid.appendChild(button);
        }
        if (focusedDay) grid.querySelector(`[data-day="${focusedDay}"]`)?.focus();
    }
    function open(which) {
        ensureDialog();
        opener = document.activeElement;
        field = which;
        const fallback = range('month');
        draft = {
            start: $('filterStartDate').value || fallback.start,
            end: $('filterEndDate').value || fallback.end
        };
        month = `${draft[field].slice(0, 7)}-01`;
        render();
        dialog.showModal();
        dialog.querySelector(`[data-day="${draft[field]}"]`)?.focus();
    }
    root.AttendanceCalendar = { range, sync, open, preset: kind => commit(range(kind)) };
})(window);
