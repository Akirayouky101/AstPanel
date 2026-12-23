import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const page = await readFile(new URL('../scheda-verifica-rapida.html', import.meta.url), 'utf8');
const helper = await readFile(new URL('../verification-leave-guard.js', import.meta.url), 'utf8');

function extract(start, end) {
    const from = page.indexOf(start);
    const to = page.indexOf(end, from);
    assert.ok(from !== -1 && to > from);
    return page.slice(from, to);
}

function setup() {
    const elements = {
        campoLuogo: { value: '' }, campoQuadro: { value: '' },
        campoDataVerifica: { value: '18/12/2026' }, campoDataVerificaIso: { value: '2026-12-18' }
    };
    let response;
    let scheduled = 0;
    let allow = false;
    let navigation = 0;
    const window = {
        addEventListener() {},
        confirm: () => allow,
        location: { pathname: '/scheda-verifica-rapida.html' },
        history: { replaceState() { navigation++; } }
    };
    const context = vm.createContext({
        window, document: { getElementById: id => elements[id] }, console,
        verificheAllowed: true, isSaving: false, pendingSave: null, leavingSheet: false,
        schedaId: 'sheet-1', saveTimeout: null, righe: [], _nuovaSchedaGruppoId: null,
        getDataVerificaISO: () => elements.campoDataVerificaIso.value,
        clearTimeout() {}, setSaveStatus() {}, autoSalva() { scheduled++; },
        mostraView() {}, caricaLista() {},
        sbClient: { from: () => ({ upsert: () => ({ select: () => ({ single: () => new Promise(resolve => { response = resolve; }) }) }) }) }
    });
    vm.runInContext(helper, context);
    context.verificationGuard = window.VerificationLeaveGuard.create(() => ({
        luogo: elements.campoLuogo.value, quadro: elements.campoQuadro.value, righe: context.righe
    }));
    context.verificationGuard.start();
    vm.runInContext(extract('    async function salvaScheda()', '    // -- Carica scheda'), context);
    vm.runInContext(extract('    async function tornaAllaLista()', '    // -- Lista schede'), context);
    return { context, elements, resolve: result => response(result), allow: () => { allow = true; },
        scheduled: () => scheduled, navigation: () => navigation };
}

test('Modifiche durante il salvataggio automatico restano protette e vengono rischedulate', async () => {
    const { context, elements, resolve, scheduled } = setup();
    elements.campoLuogo.value = 'PRIMA';
    const saving = context.salvaScheda();
    elements.campoLuogo.value = 'DOPO';
    resolve({ data: { id: 'sheet-1' }, error: null });
    await saving;
    assert.equal(context.verificationGuard.isDirty(), true);
    assert.equal(scheduled(), 1);
    const savingAgain = context.salvaScheda();
    resolve({ data: { id: 'sheet-1' }, error: null });
    await savingAgain;
    assert.equal(context.verificationGuard.isDirty(), false);
});

test('Annullare il ritorno conserva le modifiche; confermare attende il salvataggio in corso', async () => {
    const { context, elements, resolve, allow, navigation } = setup();
    elements.campoLuogo.value = 'PRIMA';
    const saving = context.salvaScheda();
    elements.campoLuogo.value = 'DOPO';
    await context.tornaAllaLista();
    assert.equal(navigation(), 0);
    assert.equal(elements.campoLuogo.value, 'DOPO');
    allow();
    const leaving = context.tornaAllaLista();
    assert.equal(navigation(), 0);
    resolve({ data: { id: 'sheet-1' }, error: null });
    await saving;
    await leaving;
    assert.equal(navigation(), 1);
    assert.equal(context.verificationGuard.isDirty(), false);
});
