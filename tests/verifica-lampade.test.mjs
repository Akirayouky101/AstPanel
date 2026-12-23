import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';
import { PGlite } from '@electric-sql/pglite';

const source = await readFile(new URL('../Admin/verifiche-lampade.js', import.meta.url), 'utf8');
const migration = await readFile(new URL('../migrations/add-lampade-emergenza-verifiche.sql', import.meta.url), 'utf8');

function setup({ useFlatpickr = false } = {}) {
    const events = {};
    const list = { innerHTML: '' };
    const dateInputs = ['data_1', 'data_2'].map(field => ({
        dataset: { section: '0', row: '0', field },
        className: 'lampade-date-input',
        getAttribute: name => name === 'aria-label' ? `Data ${field}` : null
    }));
    const container = {
        innerHTML: '',
        querySelector() { return list; },
        querySelectorAll(selector) { return selector === 'input.lampade-date-input' && this.innerHTML.includes('lampade-date-input') ? dateInputs : []; },
        addEventListener(type, handler) { events[type] = handler; }
    };
    const storage = new Map();
    const localStorage = { getItem: key => storage.get(key) ?? null, setItem: (key, value) => storage.set(key, value) };
    const datePickerCalls = [];
    const contextData = { structuredClone, confirm: () => true, localStorage, VerificationUppercase: { bind() {} } };
    if (useFlatpickr) {
        contextData.document = {
            createElement() {
                return {
                    addEventListener(type, handler) { this[`on${type}`] = handler; },
                    setAttribute(name, value) { this[name] = value; }
                };
            }
        };
        contextData.flatpickr = (input, options) => {
            const instance = {
                altInput: { setAttribute(name, value) { this[name] = value; } },
                calendarContainer: { appendChild(child) { this.clearButton = child; } },
                clear() { options.onChange([], ''); },
                close() {},
                destroy() { this.destroyed = true; }
            };
            datePickerCalls.push({ input, options, instance });
            options.onReady([], '', instance);
            return instance;
        };
    }
    const context = vm.createContext(contextData);
    vm.runInContext(source, context);
    const module = context.VerificheLampade.create(container);
    const click = dataset => events.click({ target: { closest: () => ({ dataset }) } });
    const change = (dataset, value) => events.input({ target: { dataset, value } });
    const blurChange = (dataset, value) => events.change({ target: { dataset, value } });
    return { module, context, container, click, change, blurChange, list, storage, datePickerCalls };
}

test('La ricerca non ricrea le opzioni quando perde il focus', () => {
    const { module, click, change, blurChange, list } = setup();
    module.setAvailability(true);
    module.load(null);
    click({ action: 'add-module' });
    click({ action: 'open-model', section: '0', row: '0' });
    change({ field: 'model-new' }, 'MODELLO');
    click({ action: 'add-model' });
    click({ action: 'open-model', section: '0', row: '0' });
    change({ field: 'model-search' }, 'MOD');
    list.innerHTML = 'opzione invariata';
    blurChange({ field: 'model-search' }, 'MOD');
    assert.equal(list.innerHTML, 'opzione invariata');
});

test('Modelli personalizzati si salvano, riutilizzano e rimuovono senza modificare le lampade', () => {
    const { module, container, click, change, storage } = setup();
    module.setAvailability(true);
    module.load(null);
    click({ action: 'add-module' });
    click({ action: 'open-model', section: '0', row: '0' });
    change({ field: 'model-new' }, 'len st1105');
    assert.equal(module.pendingModel(), 'len st1105');
    click({ action: 'add-model' });
    assert.equal(module.payload().sezioni[0].righe[0].modello, 'LEN ST1105');
    assert.deepEqual(JSON.parse(storage.get('verifiche_modelli_lampade_custom')), ['LEN ST1105']);
    click({ action: 'add-row', section: '0' });
    click({ action: 'open-model', section: '0', row: '1' });
    assert.match(container.innerHTML, /LEN ST1105/);
    click({ action: 'choose-model', model: 'LEN ST1105' });
    assert.equal(module.payload().sezioni[0].righe[1].modello, 'LEN ST1105');
    click({ action: 'open-model', section: '0', row: '1' });
    click({ action: 'delete-model', model: 'LEN ST1105' });
    assert.deepEqual(JSON.parse(storage.get('verifiche_modelli_lampade_custom')), []);
    assert.equal(module.payload().sezioni[0].righe[0].modello, 'LEN ST1105');
});

test('Errori della lista modelli sono visibili e non distruggono i dati', () => {
    const { module, container, click, storage } = setup();
    module.setAvailability(true);
    module.load(null);
    click({ action: 'add-module' });
    storage.set('verifiche_modelli_lampade_custom', '{');
    click({ action: 'open-model', section: '0', row: '0' });
    assert.match(container.innerHTML, /Impossibile leggere la lista/);
    assert.equal(storage.get('verifiche_modelli_lampade_custom'), '{');
    assert.equal(module.payload().sezioni[0].righe[0].modello, '');
});

test('ID, ubicazioni e autonomie personalizzati sono riutilizzabili e la copia resta indipendente', () => {
    const { module, click, change, storage } = setup();
    module.setAvailability(true);
    module.load(null);
    click({ action: 'add-module' });
    for (const [field, text] of [['id', '1.10'], ['ubicazione', 'corridoio'], ['autonomia_1', '90 minuti']]) {
        click({ action: 'open-model', section: '0', row: '0', choiceField: field });
        change({ field: 'model-new' }, text);
        click({ action: 'add-model' });
    }
    assert.deepEqual(JSON.parse(storage.get('verifiche_autonomie_lampade_custom')), ['90 MINUTI']);
    click({ action: 'open-model', section: '0', row: '0', choiceField: 'autonomia_2' });
    click({ action: 'choose-model', model: '90 MINUTI' });
    change({ section: '0', row: '0', field: 'esito_1' }, 'OK');
    click({ action: 'copy-row', section: '0', row: '0' });
    let rows = module.payload().sezioni[0].righe;
    assert.deepEqual(rows[1], { ...rows[0], id: '1.11' });
    click({ action: 'open-model', section: '0', row: '1', choiceField: 'ubicazione' });
    change({ field: 'model-new' }, 'ingresso');
    click({ action: 'add-model' });
    rows = module.payload().sezioni[0].righe;
    assert.equal(rows[0].ubicazione, 'CORRIDOIO');
    assert.equal(rows[1].ubicazione, 'INGRESSO');
    assert.equal(rows[1].autonomia_2, '90 MINUTI');
    click({ action: 'open-model', section: '0', row: '1', choiceField: 'id' });
    click({ action: 'clear-model' });
    assert.equal(module.payload().sezioni[0].righe[1].id, '');
    assert.equal(module.payload().sezioni[0].righe[0].id, '1.10');
});

test('La copia incrementa il numero finale dell’ID e conserva gli ID senza numero', () => {
    const { module, click, change } = setup();
    module.setAvailability(true);
    module.load(null);
    click({ action: 'add-module' });
    for (const [original, expected] of [['1.2', '1.3'], ['1.09', '1.10'], ['LAMPADA', 'LAMPADA'], ['', '']]) {
        change({ section: '0', row: '0', field: 'id' }, original);
        click({ action: 'copy-row', section: '0', row: '0' });
        const rows = module.payload().sezioni[0].righe;
        assert.equal(rows[0].id, original);
        assert.equal(rows[1].id, expected);
    }
    change({ section: '0', row: '0', field: 'id' }, '1.2');
    click({ action: 'copy-row', section: '0', row: '0' });
    click({ action: 'copy-row', section: '0', row: '1' });
    assert.deepEqual(module.payload().sezioni[0].righe.slice(0, 3).map(row => row.id), ['1.2', '1.3', '1.4']);
});

test('Modulo della verifica conserva piani e prove semestrali, stampa e rimozione', () => {
    const { module, context, container, click, change } = setup();
    module.setAvailability(true);
    module.load(null);
    click({ action: 'add-module' });
    assert.match(container.innerHTML, /type="date"/);
    change({ field: 'frequenza' }, 'MARZO / NOVEMBRE');
    change({ section: '0', field: 'piano' }, 'PIANO TERRA');
    for (const [field, value] of Object.entries({
        id: '1.10', modello: 'LEN ST1105', ubicazione: 'CORRIDOIO',
        data_1: '2026-03-19', esito_1: 'OK', autonomia_1: '1 ORA',
        data_2: '2026-11-18', esito_2: 'NON OK', autonomia_2: '30 MIN'
    })) change({ section: '0', row: '0', field }, value);
    click({ action: 'add-section' });
    change({ section: '1', field: 'piano' }, 'PRIMO PIANO');
    const saved = module.payload();
    assert.equal(saved.sezioni[0].righe[0].id, '1.10');
    assert.equal(saved.sezioni[0].righe[0].data_2, '2026-11-18');
    assert.equal(saved.sezioni[1].piano, 'PRIMO PIANO');
    module.load(null);
    module.load(saved);
    assert.match(container.innerHTML, /value="2026-11-18"/);
    const printed = context.VerificheLampade.printHtml(saved);
    assert.match(printed, /18\/11\/2026/);
    assert.match(printed, /NON OK/);
    const badDate = structuredClone(saved);
    badDate.sezioni[0].righe[0].data_1 = '2026-02-31';
    assert.throws(() => context.VerificheLampade.printHtml(badDate), /non validi/);
    saved.sezioni[0].righe[0].modello = '<script>alert(1)</script>';
    assert.match(context.VerificheLampade.printHtml(saved), /&lt;script&gt;alert\(1\)&lt;\/script&gt;/);
    context.confirm = () => false;
    click({ action: 'remove-module' });
    assert.notEqual(module.payload(), null);
    context.confirm = () => true;
    click({ action: 'remove-module' });
    assert.equal(module.payload(), null);
});

test('Date lampade usano il calendario italiano, restano ISO e si possono cancellare', () => {
    const { module, container, click, datePickerCalls } = setup({ useFlatpickr: true });
    module.setAvailability(true);
    module.load(null);
    click({ action: 'add-module' });

    assert.match(container.innerHTML, /class="lampade-date-input"/);
    assert.doesNotMatch(container.innerHTML, /type="date"/);
    assert.equal(datePickerCalls.length, 2);
    const firstDate = datePickerCalls[0];
    assert.equal(firstDate.options.locale, 'it');
    assert.equal(firstDate.options.dateFormat, 'Y-m-d');
    assert.equal(firstDate.options.altFormat, 'd/m/Y');

    firstDate.options.onChange([], '2026-12-23');
    assert.equal(module.payload().sezioni[0].righe[0].data_1, '2026-12-23');
    firstDate.instance.calendarContainer.clearButton.onclick();
    assert.equal(module.payload().sezioni[0].righe[0].data_1, '');

    click({ action: 'add-row', section: '0' });
    assert.equal(firstDate.instance.destroyed, true);
});

test('Registro non disponibile o non riconosciuto non viene sovrascritto', () => {
    const { module, container, click, context } = setup();
    module.setAvailability(false, 'Migrazione necessaria');
    module.load(null);
    click({ action: 'add-module' });
    assert.equal(module.isWritable(), false);
    assert.equal(module.snapshot(), null);
    assert.match(container.innerHTML, /Migrazione necessaria/);
    module.setAvailability(true);
    module.load({ frequenza: 'TEST', sezioni: [{ piano: 'A', righe: [{ id: '1' }] }] });
    assert.equal(module.isWritable(), false);
    assert.match(container.innerHTML, /non leggibile/);
    assert.throws(() => context.VerificheLampade.printHtml({ frequenza: 'TEST', sezioni: [{}] }), /non validi/);
});

test('Migrazione collega il registro alla singola verifica senza modificare lo storico', async () => {
    const db = new PGlite();
    try {
        await db.exec(`
            CREATE ROLE authenticated;
            CREATE TABLE public.clients (id integer PRIMARY KEY, nome text);
            INSERT INTO public.clients VALUES (10, 'Cliente attuale');
            CREATE TABLE public.verifiche (
                id integer PRIMARY KEY, settore text, data_verifica date, righe jsonb,
                cliente_id integer REFERENCES public.clients(id), cliente_snapshot jsonb
            );
            ALTER TABLE public.verifiche ENABLE ROW LEVEL SECURITY;
            CREATE POLICY accesso_verifiche ON public.verifiche TO authenticated
                USING (current_setting('test.allowed', true) = 'yes');
            GRANT SELECT ON public.verifiche TO authenticated;
            INSERT INTO public.verifiche VALUES
                (1, 'azienda', '2026-12-17', '[{"ubicazione":"QUADRO"}]', 10, '{"nome":"Cliente storico"}'),
                (2, 'privato', '2026-12-18', '[{"ubicazione":"CASA"}]', 10, '{"nome":"Cliente storico"}'),
                (3, 'comune', '2026-12-19', '[{"ubicazione":"MUNICIPIO"}]', 10, '{"nome":"Comune storico"}');
        `);
        const policies = (await db.query("SELECT policyname, qual FROM pg_policies WHERE tablename='verifiche'")).rows;
        await db.exec(migration);
        await db.exec(migration);
        assert.deepEqual((await db.query("SELECT policyname, qual FROM pg_policies WHERE tablename='verifiche'")).rows, policies);
        const lampade = { frequenza: 'MARZO / NOVEMBRE', sezioni: [{
            piano: 'PIANO TERRA', righe: [{ id: '1.10', modello: 'LEN', ubicazione: 'CORRIDOIO',
                data_1: '2026-03-19', esito_1: 'OK', autonomia_1: '1 ORA',
                data_2: '2026-11-18', esito_2: 'NON OK', autonomia_2: '30 MIN' }]
        }] };
        await db.query('UPDATE public.verifiche SET lampade_emergenza=$1 WHERE id=1', [JSON.stringify(lampade)]);
        const result = await db.query('SELECT id,cliente_id,cliente_snapshot,righe,lampade_emergenza FROM public.verifiche ORDER BY id');
        assert.deepEqual(result.rows[0].lampade_emergenza, lampade);
        assert.equal(result.rows[0].cliente_id, 10);
        assert.deepEqual(result.rows[0].cliente_snapshot, { nome: 'Cliente storico' });
        assert.deepEqual(result.rows[0].righe, [{ ubicazione: 'QUADRO' }]);
        assert.equal(result.rows[1].lampade_emergenza, null);
        assert.deepEqual(result.rows[1].righe, [{ ubicazione: 'CASA' }]);
        assert.equal(result.rows[2].lampade_emergenza, null);
        assert.deepEqual(result.rows[2].righe, [{ ubicazione: 'MUNICIPIO' }]);
        await db.exec("BEGIN; UPDATE public.verifiche SET lampade_emergenza=NULL, righe='[]' WHERE id=1; ROLLBACK;");
        assert.deepEqual((await db.query('SELECT lampade_emergenza FROM public.verifiche WHERE id=1')).rows[0].lampade_emergenza, lampade);
        await db.exec("SET ROLE authenticated; SET test.allowed='no'");
        assert.equal((await db.query('SELECT id FROM public.verifiche')).rows.length, 0);
        await db.exec("SET test.allowed='yes'");
        assert.deepEqual((await db.query('SELECT lampade_emergenza FROM public.verifiche WHERE id=1')).rows[0].lampade_emergenza, lampade);
    } finally {
        await db.close();
    }
});
