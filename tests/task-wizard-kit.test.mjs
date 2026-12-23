import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';
import test from 'node:test';
import assert from 'node:assert/strict';

const source = await readFile(new URL('../task-wizard.js', import.meta.url), 'utf8');

function setup({ updateError = null, assignmentError = null } = {}) {
    let update;
    const alerts = [];
    const operations = [];
    const db = {
        from(table) {
            if (table === 'task_assignments') {
                return { delete: () => ({ eq: async () => { operations.push('delete assignments'); return { error: null }; } }) };
            }
            if (table === 'tasks') {
                return { update: data => {
                    update = data;
                    operations.push('update task');
                    return { eq: () => ({ select: () => ({ single: async () => ({ data: { id: 'existing' }, error: updateError }) }) }) };
                } };
            }
            if (table === 'v_kits_completi') {
                return { select: () => ({ eq: () => ({ single: async () => ({
                    data: { id: 'kit-new', nome_kit: 'Kit', codice_kit: 'K' }, error: null
                }) }) }) };
            }
            throw new Error(`Unexpected table: ${table}`);
        }
    };
    const window = { multiUserAssignment: { salvaAssegnazioni: async () => {
        operations.push('insert assignments');
        return assignmentError ? { success: false, error: assignmentError } : { success: true };
    } } };
    window.parent = window;
    const context = {
        window, supabaseClient: db, console: { log() {}, error() {}, warn() {} },
        document: { getElementById: () => null }
    };
    runInNewContext(source, context);
    context.showWizardAlert = async message => alerts.push(message);
    const wizard = window.taskWizard;
    wizard.resetData();
    wizard.wizardData.id = 'existing';
    wizard.saveCurrentStepData = () => {};
    wizard.closeWizard = () => {};
    wizard.renderComponentiSelezionati = () => {};
    return { wizard, alerts, operations, getUpdate: () => update };
}

test('la pagina di modifica conserva squadra e assegnazioni non modificate', async () => {
    const { wizard, getUpdate, operations } = setup();
    wizard._editPageMode = true;
    wizard.wizardData.assigned_team_id = 'team';
    wizard.wizardData.assigned_users = [{ user_id: 'anna', ore_assegnate: 4 }];
    wizard._editOriginalAssignments = JSON.stringify(wizard.wizardData.assigned_users);
    await wizard.submitWizard();
    assert.equal(getUpdate().assigned_team_id, 'team');
    assert.deepEqual(operations, ['update task']);
});

test('la pagina sostituisce le assegnazioni soltanto dopo un aggiornamento riuscito', async () => {
    const failed = setup({ updateError: { message: 'update negato' } });
    failed.wizard._editPageMode = true;
    failed.wizard._editOriginalAssignments = '[]';
    failed.wizard.wizardData.assigned_users = [{ user_id: 'anna' }];
    await failed.wizard.submitWizard();
    assert.deepEqual(failed.operations, ['update task']);
    assert.match(failed.alerts[0], /update negato/);

    const successful = setup();
    successful.wizard._editPageMode = true;
    successful.wizard._editOriginalAssignments = '[]';
    successful.wizard.wizardData.assigned_users = [{ user_id: 'anna' }];
    await successful.wizard.submitWizard();
    assert.deepEqual(successful.operations, ['update task', 'delete assignments', 'insert assignments']);
});

test('un errore sugli assegnatari avvisa del possibile salvataggio parziale', async () => {
    const { wizard, alerts } = setup({ assignmentError: { message: 'assegnazione negata' } });
    wizard._editPageMode = true;
    wizard._editOriginalAssignments = '[]';
    wizard.wizardData.assigned_users = [{ user_id: 'anna' }];
    await wizard.submitWizard();
    assert.match(alerts[0], /assegnazione negata/);
    assert.match(alerts[0], /parziale/);
});

test('il totale pianificato tiene conto della pausa salvata nella giornata', () => {
    const { wizard } = setup();
    wizard.wizardData.giornate = [{ ora_inizio: '08:00', ora_fine: '15:00', pausa_minuti: 30 }];
    wizard.updateEstimatedHoursFromSchedules();
    assert.equal(wizard.wizardData.ore_stimate, 6.5);
});

test('la modifica preserva collegamento principale e kit se non richiesti', async () => {
    const { wizard, getUpdate } = setup();
    await wizard.submitWizard();
    assert.equal(Object.hasOwn(getUpdate(), 'parent_task_id'), false);
    assert.equal(Object.hasOwn(getUpdate(), 'kit_id'), false);
});

test('una scelta o rimozione esplicita del kit viene salvata', async () => {
    const selected = setup();
    await selected.wizard.preloadKitComponenti('kit-new');
    await selected.wizard.submitWizard();
    assert.equal(selected.getUpdate().kit_id, 'kit-new');
    const removed = setup();
    removed.wizard._rimuoviKitRiferimento();
    await removed.wizard.submitWizard();
    assert.equal(removed.getUpdate().kit_id, null);
});

test('un kit ancora da caricare blocca il salvataggio', async () => {
    const { wizard, alerts, getUpdate } = setup();
    wizard._pendingKitId = 'kit-new';
    await wizard.submitWizard();
    assert.equal(getUpdate(), undefined);
    assert.match(alerts[0], /kit non è stato ancora caricato/);
});

test('la modifica dal calendario non scollega un rientro dalla principale', async () => {
    const calendar = await readFile(new URL('../calendario-admin.html', import.meta.url), 'utf8');
    const match = calendar.match(/async function saveCalEditTask\(\) \{[\s\S]*?\n        \}/);
    assert.ok(match);
    let update;
    const button = {};
    const context = {
        window: {
            _calEditTaskId: 'existing',
            dataManager: { saveLavorazione: async data => { update = data; } }
        },
        document: { getElementById: id => id === 'calEditSaveBtn' ? button : { value: id === 'calEditTitle' ? 'Rientro' : '' } },
        _calEditGiornate: [],
        showCalToast() {}, closeCalEditModal() {},
        async initCalendar() {}, async filterCalendar() {},
        lucide: { createIcons() {} },
        console
    };
    await runInNewContext(`(${match[0]})()`, context);
    assert.ok(update);
    assert.equal(Object.hasOwn(update, 'parent_task_id'), false);
});

test('la duplicazione avvia il calendario senza creare direttamente la lavorazione', async () => {
    const html = await readFile(new URL('../gestione-lavorazioni.html', import.meta.url), 'utf8');
    const match = html.match(/async function duplicateTask\(taskId\) \{[\s\S]*?\n        \}/);
    assert.ok(match);
    const context = { window: { location: {} } };
    await runInNewContext(`(${match[0]})('task-1')`, context);
    assert.equal(context.window.location.href, 'calendario-admin.html?duplica_id=task-1');
});

test('il calendario precompila la copia e mantiene la squadra e gli assegnatari', async () => {
    const html = await readFile(new URL('../calendario-admin.html', import.meta.url), 'utf8');
    const match = html.match(/async function openCreateTaskModal\(dateStr\) \{[\s\S]*?\n        \}/);
    assert.ok(match);
    const original = { id: 'old', titolo: 'Impianto', descrizione: 'Nota', priorita: 'alta',
        client_id: 'client', assigned_user_id: 'user', assigned_team_id: 'team', ore_stimate: 2 };
    const db = { from(table) {
        return { select() { return {
            eq() {
                if (table === 'tasks') return { single: async () => ({ data: original }) };
                if (table === 'teams') return { single: async () => ({ data: { nome: 'Tecnici' } }) };
                if (table === 'task_preventivi') return Promise.resolve({ data: [] });
                if (table === 'task_assignments') return Promise.resolve({ data: [{ user_id: 'user', ruolo_assegnazione: 'membro', ore_assegnate: 2 }] });
                throw new Error(table);
            },
            in: async () => ({ data: [{ id: 'user', nome: 'Mario', cognome: 'Rossi' }] })
        }; } };
    } };
    const elements = new Map();
    const document = { getElementById(id) {
        if (!elements.has(id)) elements.set(id, { classList: { add() {}, remove() {}, toggle() {} } });
        return elements.get(id);
    } };
    const wizard = { wizardData: {}, async iniziaWizard() {}, async loadClienti() {},
        populateStep1Form() {}, populateStep2Form() {}, closeWizard() { throw new Error('wizard chiuso'); } };
    const context = {
        window: { taskWizard: wizard, supabaseClient: db, location: { search: '?duplica_id=old', pathname: '/calendario-admin.html', hash: '' } },
        document, URLSearchParams, history: { replaceState() {} },
        showCalToast: message => { throw new Error(message); },
        selectedDate: null, duplicateTaskSourceId: null
    };
    await runInNewContext(`(${match[0]})('2026-12-20')`, context);
    assert.equal(wizard.wizardData.titolo, 'Copia di Impianto');
    assert.equal(wizard.wizardData.cliente_id, 'client');
    assert.equal(wizard.wizardData.assigned_users[0].user_id, 'user');
    assert.equal(wizard.wizardData.scadenza, '2026-12-20');
    assert.equal(wizard._duplicateTeamId, 'team');
    assert.equal(elements.get('wizard-duplicate-team-name').textContent, 'Tecnici');
});

test('la copia con preventivi collegati è bloccata invece di perdere il collegamento', async () => {
    const html = await readFile(new URL('../calendario-admin.html', import.meta.url), 'utf8');
    const match = html.match(/async function openCreateTaskModal\(dateStr\) \{[\s\S]*?\n        \}/);
    let message = '';
    let closed = false;
    const db = { from(table) {
        return { select: () => ({ eq: () => table === 'tasks'
            ? { single: async () => ({ data: { id: 'old' } }) }
            : Promise.resolve({ data: [{ preventivo_id: 'quote' }] }) }) };
    } };
    const wizard = { async iniziaWizard() {}, closeWizard() { closed = true; } };
    const context = {
        window: { taskWizard: wizard, supabaseClient: db, location: { search: '?duplica_id=old' } },
        document: { getElementById: () => ({ classList: { add() {} } }) },
        URLSearchParams, selectedDate: null, duplicateTaskSourceId: null,
        showCalToast: text => { message = text; }
    };
    await runInNewContext(`(${match[0]})('2026-12-20')`, context);
    assert.equal(closed, true);
    assert.match(message, /collegamenti non verrebbero conservati/);
});

test('il calendario precompila il preventivo e blocca il salvataggio non verificato', async () => {
    const html = await readFile(new URL('../calendario-admin.html', import.meta.url), 'utf8');
    const match = html.match(/async function openCreateTaskModal\(dateStr\) \{[\s\S]*?\n        \}/);
    const elements = new Map();
    const document = { getElementById(id) {
        if (!elements.has(id)) elements.set(id, { classList: { add() {}, remove() {}, toggle() {} } });
        return elements.get(id);
    } };
    const db = { from(table) {
        assert.equal(table, 'preventivi');
        return { select: () => ({ eq: () => ({ single: async () => ({
            data: { id: 'q1', numero: 'P1', oggetto: 'Impianto', cliente_id: 'c1' }, error: null
        }) }) }) };
    } };
    const wizard = { wizardData: {}, async iniziaWizard() {}, async loadClienti() {},
        populateStep1Form() {}, closeWizard() { throw new Error('wizard chiuso'); } };
    const context = {
        window: { taskWizard: wizard, supabaseClient: db, location: { search: '?preventivo_id=q1' } },
        document, URLSearchParams, selectedDate: null, duplicateTaskSourceId: null,
        showCalToast: message => { throw new Error(message); }
    };
    await runInNewContext(`(${match[0]})('2026-12-20')`, context);
    assert.equal(wizard.wizardData.titolo, 'Impianto');
    assert.equal(wizard.wizardData.cliente_id, 'c1');
    assert.equal(wizard.wizardData.scadenza, '2026-12-20');
    assert.match(wizard._sourceBlockReason, /impegni e gli scarichi/);
    assert.equal(elements.get('wizard-submit-btn').disabled, true);
});

test('la protezione impedisce il salvataggio diretto del preventivo', async () => {
    const { wizard, alerts, getUpdate } = setup();
    wizard._sourceBlockReason = 'Magazzino da verificare';
    await wizard.submitWizard();
    assert.equal(getUpdate(), undefined);
    assert.match(alerts[0], /Magazzino da verificare/);
});

test('doppio salvataggio e errore dopo inserimento non creano una seconda lavorazione', async () => {
    let inserts = 0;
    const alerts = [];
    const window = { multiUserAssignment: { salvaAssegnazioni: async () => ({ success: false, error: new Error('assegnazione negata') }) } };
    window.parent = window;
    const db = { from(table) {
        assert.equal(table, 'tasks');
        return { insert: () => {
            inserts++;
            return { select: () => ({ single: async () => ({ data: { id: 'created' }, error: null }) }) };
        } };
    } };
    const context = { window, supabaseClient: db, console: { log() {}, error() {}, warn() {} },
        document: { getElementById: () => null } };
    runInNewContext(source, context);
    context.showWizardAlert = async message => alerts.push(message);
    const wizard = window.taskWizard;
    wizard.resetData();
    wizard.wizardData.assigned_users = [{ user_id: 'employee' }];
    wizard.saveCurrentStepData = () => {};
    await Promise.all([wizard.submitWizard(), wizard.submitWizard()]);
    await wizard.submitWizard();
    assert.equal(inserts, 1);
    assert.match(alerts[0], /assegnazione negata/);
    assert.match(alerts[1], /già stato inviato/);
});
