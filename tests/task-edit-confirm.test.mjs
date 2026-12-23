import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const html = await readFile(new URL('../gestione-lavorazioni.html', import.meta.url), 'utf8');
const start = html.indexOf('        let taskEditSession = null;');
const end = html.indexOf('        function closeTaskEditPage()', start);
assert.ok(start > 0 && end > start);
const editCode = html.slice(start, end);

function fixture() {
    const ids = ['wizard-titolo', 'wizard-cliente-select', 'wizard-descrizione', 'wizard-priorita',
        'wizard-data-inizio', 'wizard-scadenza', 'wizard-categoria', 'wizard-task-progress',
        'wizard-progress-notes', 'edit-wizard-team', 'wizard-add-schedule-date'];
    const fields = Object.fromEntries(ids.map(id => [id, { value: '' }]));
    fields['wizard-titolo'].value = 'Titolo';
    const dialog = { open: false, showCount: 0, showModal() { this.open = true; this.showCount++; }, close() { this.open = false; } };
    const primary = { focus() { focused = 'primary'; } };
    let focused = 'field';
    const originalFocus = { isConnected: true, focus() { focused = 'field'; } };
    const document = { activeElement: originalFocus, getElementById(id) {
        return id === 'task-edit-confirm' ? dialog : id === 'task-edit-continue' ? primary : fields[id];
    } };
    const window = { scrollX: 0, scrollY: 540, taskWizard: { wizardData: {
        assigned_users: [{ user_id: 'anna', ruolo_assegnazione: 'membro', ore_assegnate: 2 }],
        componenti: [], kit_id: null
    } }, scrollTo(x, y) { this.scrollX = x; this.scrollY = y; } };
    const days = [{ data: '2026-07-03', ora_inizio: '08:00', ora_fine: '12:00', giornata_intera: false, pausa_minuti: 0 }];
    const context = vm.createContext({ window, document, _collectWizardDaySchedules: () => days });
    vm.runInContext(editCode, context);
    vm.runInContext('taskEditSession = { saved: false, snapshot: taskEditSnapshot() };', context);
    return { context, fields, dialog, window, days, get focused() { return focused; } };
}

test('avvisa soltanto per cambiamenti dei dati effettivi', () => {
    const f = fixture();
    f.fields['wizard-add-schedule-date'].value = '2026-07-04';
    assert.equal(f.context.taskEditIsDirty(), false);
    f.fields['wizard-titolo'].value = 'Altro';
    assert.equal(f.context.taskEditIsDirty(), true);
    f.fields['wizard-titolo'].value = 'Titolo';
    assert.equal(f.context.taskEditIsDirty(), false);
    f.days[0].ora_fine = '13:00';
    assert.equal(f.context.taskEditIsDirty(), true);
});

test('un solo avviso mantiene focus e posizione oppure prosegue una sola volta', () => {
    const f = fixture();
    f.fields['wizard-titolo'].value = 'Modificato';
    let exits = 0;
    f.context.confirmTaskEditExit(() => exits++);
    f.context.confirmTaskEditExit(() => exits++);
    assert.equal(f.dialog.showCount, 1);
    assert.equal(f.focused, 'primary');
    f.window.scrollY = 10;
    f.context.resolveTaskEditExit(false);
    assert.equal(f.fields['wizard-titolo'].value, 'Modificato');
    assert.equal(f.window.scrollY, 540);
    assert.equal(f.focused, 'field');
    assert.equal(exits, 0);
    f.context.confirmTaskEditExit(() => exits++);
    f.context.resolveTaskEditExit(true);
    f.context.resolveTaskEditExit(true);
    assert.equal(exits, 1);
});

test('senza modifiche la destinazione viene aperta senza avviso', () => {
    const f = fixture();
    let exits = 0;
    f.context.confirmTaskEditExit(() => exits++);
    assert.equal(exits, 1);
    assert.equal(f.dialog.showCount, 0);
});

test('il collegamento alla Dashboard conferma le modifiche prima di navigare', () => {
    const first = html.indexOf("        document.addEventListener('click', event => {");
    const last = html.indexOf('        const previousTaskWizardSaved', first);
    assert.ok(first > 0 && last > first);
    let onClick, onDiscard;
    const session = { saved: false };
    const location = {
        href: 'https://test.invalid/gestione-lavorazioni.html?lavorazione=1&modifica=1',
        origin: 'https://test.invalid',
        pathname: '/gestione-lavorazioni.html',
        search: '?lavorazione=1&modifica=1',
        assign(url) { this.destination = url; }
    };
    const context = vm.createContext({
        document: { addEventListener(_type, callback) { onClick = callback; } },
        location, URL, taskEditSession: session,
        taskEditIsDirty: () => true,
        confirmTaskEditExit: callback => { onDiscard = callback; }
    });
    vm.runInContext(html.slice(first, last), context);
    const event = {
        button: 0,
        target: { closest() { return {
            href: 'https://test.invalid/admin-functional.html',
            target: '', hasAttribute: () => false
        }; } },
        preventDefault() { this.prevented = true; }
    };
    onClick(event);
    assert.equal(event.prevented, true);
    assert.equal(location.destination, undefined);
    assert.equal(session.saved, false);
    onDiscard();
    assert.equal(session.saved, true);
    assert.equal(location.destination, 'https://test.invalid/admin-functional.html');
});

test('il ritorno del browser ripristina la pagina prima della conferma', () => {
    const first = html.indexOf("        window.addEventListener('popstate', () => {");
    const last = html.indexOf("        window.addEventListener('beforeunload'", first);
    assert.ok(first > 0 && last > first);
    let onPop, onDiscard;
    const history = { pushed: 0, backCount: 0, pushState() { this.pushed++; }, back() { this.backCount++; } };
    const context = vm.createContext({
        window: { addEventListener(_type, callback) { onPop = callback; } },
        history, location: { search: '' }, URLSearchParams, detailParam: 'lavorazione',
        taskEditIsDirty: () => true,
        confirmTaskEditExit: callback => { onDiscard = callback; },
        closeTaskEditPage: () => { context.closed = true; },
        renderTaskDetail() {}, restoreTaskList() {}
    });
    vm.runInContext("let taskEditSession = { saved: false, historyState: {}, url: '/edit' }; let taskEditRequest = 0;\n" + html.slice(first, last), context);
    onPop();
    assert.equal(history.pushed, 1);
    assert.equal(context.closed, undefined);
    onDiscard();
    assert.equal(context.closed, true);
    assert.equal(history.backCount, 1);
});
