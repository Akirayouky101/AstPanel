import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

async function setup({ event, proposal, proposalError, acknowledgeError } = {}) {
    const source = await readFile(new URL('../attendance-office-alerts.js', import.meta.url), 'utf8');
    const children = [];
    const calls = [];
    let acknowledged = false;
    let fail = acknowledgeError;
    let refreshes = 0;
    const createElement = tag => {
        const listeners = {};
        return {
            tag, children: [], listeners, textContent: '', disabled: false, open: false, style: {},
            classList: { add() {}, remove() {} },
            setAttribute() {}, addEventListener(name, callback) { listeners[name] = callback; },
            append(...items) { this.children.push(...items); },
            replaceChildren(...items) { this.children = items; },
            showModal() { this.open = true; }, close() { this.open = false; }
        };
    };
    const query = {
        select(value) { calls.push(['select', value]); return this; },
        eq(key, value) { calls.push(['eq', key, value]); return this; },
        lt(key, value) { calls.push(['lt', key, value]); return this; },
        order(key, options) { calls.push(['order', key, options]); return this; },
        limit(value) { calls.push(['limit', value]); return this; },
        async maybeSingle() { return { data: proposal ?? null, error: proposalError }; }
    };
    const context = {
        console, setInterval() {}, document: {
            hidden: false, createElement, addEventListener() {},
            body: { appendChild(child) { children.push(child); } }
        },
        window: { supabaseClient: {
            from(table) { calls.push(['from', table]); return query; },
            async rpc(name, args) {
                calls.push([name, args]);
                if (name === 'unread_attendance_proposal_events') {
                    return { data: acknowledged || !event ? [] : [event], error: null };
                }
                if (fail) return { error: new Error('offline') };
                acknowledged = true;
                return { error: null };
            }
        } }
    };
    vm.runInNewContext(source, context);
    context.window.AttendanceOfficeAlerts.start({ onAccepted: async () => { refreshes++; } });
    await new Promise(resolve => setImmediate(resolve));
    const dialog = children[0];
    return {
        dialog, banner: children[1], calls,
        get refreshes() { return refreshes; },
        setFail(value) { fail = value; }
    };
}

function text(node) {
    return [node.textContent, ...node.children.map(text)].filter(Boolean).join('\n');
}

test('accepted alert shows historical proposed snapshot and accepted values in separate cards', async () => {
    const s = await setup({
        event: { event_id: 7, proposal_id: 'p', employee_name: 'Raoul', day: '2026-11-18',
            action: 'accepted', detail: { after: [{ data: '2026-11-18', ora_ingresso: '09:00:00', pausa_inizio: '13:00:12.123' }] } },
        proposal: { detail: { source: 'Lorenzo', reason: 'Cambio pausa', before: [
            { data: '2026-11-18', ora_ingresso: '08:00:00', pausa_inizio: '12:00' },
            { data: '2026-11-18', ora_ingresso: '14:00' }
        ], after: [{ ora_ingresso: '09:00' }] } }
    });
    assert.equal(s.dialog.open, true);
    assert.equal(s.refreshes, 1);
    const content = text(s.dialog.children[1]);
    assert.match(content, /Raoul[\s\S]*18\/11\/2026[\s\S]*Accettata[\s\S]*Lorenzo[\s\S]*Cambio pausa/);
    assert.match(content, /Orario precedente[\s\S]*Turno 1[\s\S]*08:00[\s\S]*12:00[\s\S]*Turno 2[\s\S]*14:00/);
    assert.match(content, /Orario accettato[\s\S]*09:00[\s\S]*13:00:12/);
    assert.ok(s.calls.some(call => call[0] === 'lt' && call[1] === 'id' && call[2] === 7));
    assert.ok(s.calls.some(call => call[0] === 'order' && call[1] === 'id' && call[2].ascending === false));
});

test('individual acceptance never substitutes the whole monthly proposal for the event snapshot', async () => {
    const s = await setup({
        event: { event_id: 8, proposal_id: 'p', employee_name: 'Ada', day: '2026-11-01',
            action: 'accepted', detail: { shift_index: 1, before: [{ ora_ingresso: '08:30' }],
                after: [{ ora_ingresso: '08:00' }] } },
        proposal: { detail: { before: [{ ora_ingresso: '10:30' }], after: [{ ora_ingresso: '11:30' }] } }
    });
    const content = text(s.dialog.children[1]);
    assert.match(content, /Turno 2[\s\S]*Orario precedente[\s\S]*08:30[\s\S]*Orario accettato[\s\S]*08:00/);
    assert.doesNotMatch(content, /10:30|11:30/);
});

test('accepted overnight alignment displays both dates and times and refreshes the office view', async () => {
    const s = await setup({
        event: { event_id: 14, proposal_id: 'p', employee_name: 'Dipendente Test', day: '2026-11-18',
            action: 'accepted', detail: { after: [{ data: '2026-11-17', data_uscita: '2026-11-18',
                ora_ingresso: '21:11:00', ora_uscita: '01:30:00' }] } },
        proposal: { detail: { before: [{ data: '2026-11-18', ora_ingresso: '08:00:00' }] } }
    });
    const content = text(s.dialog.children[1]);
    assert.equal(s.dialog.open, true);
    assert.equal(s.refreshes, 1);
    assert.match(content, /Accettata[\s\S]*Orario accettato[\s\S]*17\/11\/2026[\s\S]*18\/11\/2026[\s\S]*21:11[\s\S]*01:30/);
});

test('rejection shows the original proposal, reason and requires acknowledgement', async () => {
    const s = await setup({
        event: { event_id: 9, proposal_id: 'p', employee_name: 'Raoul', day: '2026-11-18',
            action: 'revision_requested', detail: { note: 'La pausa non è corretta' } },
        proposal: { detail: { before: { pausa_inizio: '12:00' }, after: { pausa_inizio: '13:00' } } },
        acknowledgeError: true
    });
    const [, content, error, button] = s.dialog.children;
    assert.match(text(content), /Rifiutata[\s\S]*La pausa non è corretta[\s\S]*12:00[\s\S]*13:00/);
    await button.listeners.click();
    assert.equal(s.dialog.open, true);
    assert.match(error.textContent, /offline/);
    s.setFail(false);
    await button.listeners.click();
    assert.equal(s.dialog.open, false);
    assert.equal(s.calls.filter(call => call[0] === 'acknowledge_attendance_proposal_event').length, 2);
    assert.equal(s.calls.filter(call => call[0] === 'acknowledge_attendance_proposal_event')[0][1].p_event_id, 9);
});

test('missing and empty snapshots remain explicit without inventing a comparison', async () => {
    const s = await setup({
        event: { event_id: 10, proposal_id: 'p', action: 'accepted', day: '2026-11-18',
            detail: { shift_index: 0, after: { missing: true, data: '2026-11-18' } } },
        proposal: { detail: { before: [{ ora_ingresso: '10:30' }] } }
    });
    const content = text(s.dialog.children[1]);
    assert.match(content, /Orario precedente[\s\S]*Dati non disponibili per questo evento/);
    assert.match(content, /Orario accettato[\s\S]*Nessuna timbratura · 18\/11\/2026/);
    assert.doesNotMatch(content, /10:30/);
    const empty = await setup({
        event: { event_id: 11, proposal_id: 'p', action: 'accepted', detail: { after: [] } },
        proposal: { detail: { before: [] } }
    });
    assert.equal((text(empty.dialog.children[1]).match(/Nessuna timbratura/g) || []).length, 2);
});

test('history lookup failure is reported without showing or acknowledging the event', async () => {
    const s = await setup({
        event: { event_id: 12, proposal_id: 'p', action: 'accepted', detail: { after: {} } },
        proposalError: new Error('offline')
    });
    assert.notEqual(s.dialog.open, true);
    assert.match(s.banner.textContent, /offline/);
    assert.equal(s.calls.filter(call => call[0] === 'acknowledge_attendance_proposal_event').length, 0);
});
