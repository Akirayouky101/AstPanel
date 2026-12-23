import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';
import vm from 'node:vm';

const pageUrl = process.env.QUICK_VERIFICATION_PAGE
    ? pathToFileURL(resolve(process.env.QUICK_VERIFICATION_PAGE))
    : new URL('../scheda-verifica-rapida.html', import.meta.url);
const html = await readFile(pageUrl, 'utf8');
const uppercaseHelper = await readFile(new URL('../verification-uppercase.js', import.meta.url), 'utf8');
const mainScript = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)]
    .map(match => match[1])
    .find(script => script.includes('function toISODate'));
assert.ok(mainScript, 'Script data della scheda non trovato');
const dateHelpers = mainScript.slice(0, mainScript.indexOf('// -- Supabase'));

function makeContext() {
    const elements = new Map([
        ['campoDataVerifica', { value: '' }],
        ['campoDataVerificaIso', { value: '' }],
        ['campoLuogo', { value: '' }],
        ['campoQuadro', { value: '' }],
        ['saveStatus', { innerHTML: '' }]
    ]);
    let calendarOptions;
    const calendar = { selectedDate: null, setDate(date) { this.selectedDate = date; } };
    const context = vm.createContext({
        document: { getElementById: id => elements.get(id), addEventListener() {} },
        window: { flatpickr: true, location: { pathname: '/scheda-verifica-rapida.html' }, history: { replaceState() {} } },
        flatpickr: (_input, options) => {
            calendarOptions = options;
            return calendar;
        },
        autoSalva() {},
        clearTimeout() {},
        setSaveStatus() {},
        aggiornaTitolo() {},
        renderRighe() {},
        mostraView() {},
        aggiungiRiga() {},
        verificationGuard: { start() {}, capture() { return ''; }, markSaved() {}, isDirty() { return false; } }
    });
    vm.runInContext(uppercaseHelper, context);
    context.VerificationUppercase = context.window.VerificationUppercase;
    vm.runInContext(dateHelpers, context);
    return {
        context,
        elements,
        calendar,
        selectDate: date => calendarOptions.onChange([date])
    };
}

function extractFunction(name, endMarker) {
    const functionStart = mainScript.indexOf(`function ${name}(`);
    const asyncStart = mainScript.lastIndexOf(`async function ${name}(`);
    const start = asyncStart >= 0 && asyncStart <= functionStart ? asyncStart : functionStart;
    const end = mainScript.indexOf(endMarker, start);
    assert.ok(start >= 0 && end > start, `Funzione ${name} non trovata`);
    return mainScript.slice(start, end);
}

test('una nuova scheda usa la data locale di oggi', () => {
    const { context, elements } = makeContext();
    context.schedaId = null;
    context._nuovaSchedaGruppoId = null;
    context.currentGruppoId = null;
    context.righe = [];
    vm.runInContext(extractFunction('nuovaScheda', '// -- Modal conferma'), context);
    context.nuovaScheda();

    const expected = new Date();
    const today = [
        expected.getFullYear(),
        String(expected.getMonth() + 1).padStart(2, '0'),
        String(expected.getDate()).padStart(2, '0')
    ].join('-');
    assert.equal(elements.get('campoDataVerificaIso').value, today);
});

test('la data scelta dal calendario resta invariata nel salvataggio e alla riapertura', async () => {
    const { context, elements, calendar, selectDate } = makeContext();
    const expected = '2026-12-17';
    const selected = vm.runInContext('new Date(2026, 11, 17)', context);
    selectDate(selected);

    let savedRecord;
    context.verificheAllowed = true;
    context.schedaId = null;
    context._nuovaSchedaGruppoId = null;
    context.righe = [];
    context.isSaving = false;
    context.saveTimeout = null;
    context.setSaveStatus = () => {};
    context.sbClient = {
        from: () => ({
            upsert: payload => {
                savedRecord = payload;
                return { select: () => ({ single: async () => ({ data: { id: 'test-sheet' }, error: null }) }) };
            }
        })
    };
    vm.runInContext(extractFunction('salvaScheda', '// -- Carica scheda'), context);
    await context.salvaScheda();
    assert.equal(savedRecord.data_verifica, expected);

    context.sbClient = {
        from: () => ({
            select: () => ({
                eq: () => ({ single: async () => ({ data: { ...savedRecord, id: 'test-sheet' }, error: null }) })
            })
        })
    };
    context.schedaId = 'test-sheet';
    vm.runInContext(extractFunction('caricaScheda', '// -- Operazioni righe'), context);
    await context.caricaScheda();
    assert.equal(elements.get('campoDataVerificaIso').value, expected);
    assert.equal(elements.get('campoDataVerifica').value, '17/12/2026');
    assert.equal(calendar.selectedDate.getDate(), 17);
    assert.equal(calendar.selectedDate.getMonth(), 11);
});

test('la data salvata su una scheda esistente non viene sostituita', async () => {
    const { context, elements } = makeContext();
    const existing = '2024-02-29';
    context.schedaId = 'existing-sheet';
    context.sbClient = {
        from: () => ({
            select: () => ({
                eq: () => ({ single: async () => ({ data: { data_verifica: existing, righe: [] }, error: null }) })
            })
        })
    };
    context.setSaveStatus = () => {};
    vm.runInContext(extractFunction('caricaScheda', '// -- Operazioni righe'), context);
    await context.caricaScheda();
    assert.equal(elements.get('campoDataVerificaIso').value, existing);
    assert.equal(elements.get('campoDataVerifica').value, '29/02/2024');
});

test('la data digitata è validata senza slittamenti di fuso orario', () => {
    const { context } = makeContext();
    assert.equal(context.toISODate('17/12/2026'), '2026-12-17');
    assert.equal(context.toISODate('2026-12-17'), '2026-12-17');
    assert.equal(context.toISODate('31/02/2026'), '');
});
