import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const html = await readFile(new URL('../gestione-contabilita.html', import.meta.url), 'utf8');
const source = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].at(-1)[1];

function fixture(tipo = 'entrata') {
    const elements = new Map();
    const document = {
        addEventListener() {},
        querySelector() { return { value: tipo }; },
        getElementById(id) {
            if (!elements.has(id)) elements.set(id, {
                value: '', innerHTML: '', focus() { this.focused = true; }, classList: {
                    hidden: false,
                    toggle(name, value) { this.hidden = value; }
                }
            });
            return elements.get(id);
        }
    };
    const context = vm.createContext({ document, Intl, console });
    vm.runInContext(source, context);
    return { context, element: id => document.getElementById(id), run: code => vm.runInContext(code, context) };
}

test('Ri.Ba. adds exact days before rounding to month end, including leap years and year rollover', () => {
    const { run } = fixture();
    for (const [data, metodo, attesa] of [
        ['2026-01-31', 'riba_30', '2026-03-31'],
        ['2026-01-31', 'riba_60', '2026-04-30'],
        ['2026-01-31', 'riba_90', '2026-05-31'],
        ['2026-01-31', 'riba_120', '2026-05-31'],
        ['2024-01-01', 'riba_30', '2024-01-31'],
        ['2024-01-30', 'riba_30', '2024-02-29'],
        ['2026-12-15', 'riba_60', '2027-02-28']
    ]) assert.equal(run(`scadenzaRiba('${data}', '${metodo}')`), attesa);
    assert.equal(run("scadenzaRiba('2026-01-31', 'riba')"), null);
    assert.equal(run("scadenzaRiba('', 'riba_30')"), null);
});

test('Both entry types retain document date and payment term while updating deadline and sheet month', () => {
    for (const tipo of ['entrata', 'uscita']) {
        const { run, element } = fixture(tipo);
        element('mData').value = '2026-01-31';
        element('mMetodo').value = 'riba_30';
        run('aggiornaMetodo()');
        assert.equal(element('mScadenza').value, '2026-03-31');
        assert.equal(element('mMese').value, '2026-03');
        assert.equal(element('mDataLabel').textContent, 'Data fattura / documento *');
        const dati = run('leggiFormMovimento()');
        assert.equal(dati.data_riferimento, '2026-01-31');
        assert.equal(dati.metodo, 'riba_30');
        assert.equal(dati.mese_competenza, '2026-03-01');
        element('mData').value = '2026-02-01';
        run('sincronizzaMese()');
        assert.equal(element('mScadenza').value, '2026-03-31');
        element('mMese').value = '2026-01';
        run('aggiornaMetodo(false)');
        assert.equal(element('mMese').value, '2026-01', 'Opening an existing record preserves its sheet');
        element('mMetodo').value = 'bonifico';
        run('aggiornaMetodo()');
        assert.equal(element('mScadenza').value, '');
        assert.equal(element('mScadenzaWrap').classList.hidden, true);
        assert.equal(element('mMese').value, '2026-02');
    }
});

test('Ri.Ba. becomes overdue only after its due date for income and expenses', () => {
    const { run } = fixture();
    for (const tipo of ['entrata', 'uscita']) {
        for (const [oggi, atteso] of [['2026-03-15', false], ['2026-03-31', false], ['2026-04-01', true]]) {
            run(`oggi = () => '${oggi}'`);
            assert.equal(run(`isScaduto({ tipo: '${tipo}', stato: 'previsto', data_riferimento: '2026-01-31', metodo: 'riba_30' })`), atteso);
        }
        assert.equal(run(`isScaduto({ tipo: '${tipo}', stato: 'pagato', data_riferimento: '2026-01-31', metodo: 'riba_30' })`), false);
    }
    assert.equal(run("isScaduto({ tipo: 'entrata', stato: 'previsto', data_riferimento: '2026-02-01', metodo: 'bonifico' })"), true);
});

test('Both tables show the calculated deadline alongside the original document date', () => {
    const { run } = fixture();
    for (const tipo of ['entrata', 'uscita']) {
        const tabella = run(`renderTabella('${tipo}', [{
            id: 'm1', tipo: '${tipo}', stato: 'previsto', controparte: 'Test',
            data_riferimento: '2026-01-31', mese_competenza: '2026-03-01',
            importo: 100, metodo: 'riba_30'
        }], 100, 0)`);
        assert.ok(tabella.includes('31/03/2026'));
        assert.ok(tabella.includes('Documento: 31/01/2026'));
        assert.ok(tabella.includes('Ri.Ba. 30 gg FM'));
    }
});

test('Late receipts and payments count as actual cash only in the payment month, not twice', () => {
    for (const tipo of ['entrata', 'uscita']) {
        const { run, context } = fixture(tipo);
        context.registrazioni = [{
            id: 'm1', azienda_id: 'a1', tipo, controparte: 'Test', riferimento: 'FAT-10',
            stato: 'pagato', importo: 100, importo_pagato: 95,
            data_riferimento: '2026-09-01', metodo: 'riba_60',
            mese_competenza: '2026-10-01', data_pagamento: '2026-11-02'
        }];
        run("mese = '2026-10'");
        const ottobre = run('riepilogoMensile(registrazioni)');
        assert.equal(ottobre.totale, 100);
        assert.equal(ottobre.effettivo, 0);
        assert.equal(ottobre.aperto, 0);
        const tabellaOttobre = run(`renderTabella('${tipo}', registrazioni, 100, 0)`);
        assert.ok(tabellaOttobre.includes('Conteggiato negli effettivi di novembre 2026'));
        assert.ok(tabellaOttobre.includes('02/11/2026'));

        run("mese = '2026-11'");
        const novembre = run('riepilogoMensile(registrazioni)');
        assert.equal(novembre.totale, 0, 'Settled October invoice is not a new November forecast');
        assert.equal(novembre.effettivo, 95, 'Use the actual amount received/paid');
        assert.equal(novembre.aperto, 0, 'Other-month cash must not produce a negative outstanding amount');
        const tabellaNovembre = run(`renderTabella('${tipo}', registrazioni, 0, 95)`);
        assert.ok(tabellaNovembre.includes('del mese · riferimento al foglio di ottobre 2026'));
        assert.ok(tabellaNovembre.includes('31/10/2026'));
        assert.ok(tabellaNovembre.includes('Rif. FAT-10'));
        assert.equal(ottobre.effettivo + novembre.effettivo, 95);

        run("movimenti = registrazioni; movimentiTotali = registrazioni");
        const foglio = run("renderFoglio({ id: 'a1', nome: 'Azienda A' })");
        assert.ok(foglio.includes('Effettivi entrati nel mese'));
        assert.ok(foglio.includes('Uscite evase nel mese'));
        const altroFoglio = run("renderFoglio({ id: 'a2', nome: 'Azienda B' })");
        assert.ok(!altroFoglio.includes('FAT-10'), 'Payment stays with its own company');
    }
});

test('Monthly forecasts retain open arrears while early and on-time cash follow their actual dates', () => {
    const { run, context } = fixture();
    context.registrazioni = [
        { stato: 'previsto', importo: 40, mese_competenza: '2026-10-01', data_riferimento: '2026-10-01', tipo: 'entrata' },
        { stato: 'previsto', importo: 60, mese_competenza: '2026-11-01', data_riferimento: '2026-11-01', tipo: 'entrata' },
        { stato: 'pagato', importo: 100, mese_competenza: '2026-12-01', data_pagamento: '2026-11-30' },
        { stato: 'pagato', importo: 20, mese_competenza: '2026-11-01', data_pagamento: '2026-11-01' },
        { stato: 'annullato', importo: 999, mese_competenza: '2026-11-01', data_pagamento: '2026-11-01' }
    ];
    run("mese = '2026-11'");
    const novembre = run('riepilogoMensile(registrazioni)');
    assert.equal(novembre.totale, 120);
    assert.equal(novembre.aperto, 100);
    assert.equal(novembre.effettivo, 120);
    run("mese = '2026-12'");
    const dicembre = run('riepilogoMensile(registrazioni)');
    assert.equal(dicembre.totale, 200);
    assert.equal(dicembre.effettivo, 0, 'An early payment is not counted again in its due month');
});

test('Monthly loading includes payments from other sheets and uses exclusive next-month boundaries', async () => {
    for (const [mese, prossimo] of [['2026-11', '2026-12-01'], ['2026-12', '2027-01-01']]) {
        const { run, context } = fixture();
        const queries = [];
        context.supabase = {
            from(table) {
                return {
                    select() { return this; },
                    or(value) { queries.push(value); return this; },
                    eq() { return this; },
                    order() { return this; },
                    range() { return this; },
                    then(resolve, reject) { return Promise.resolve({ data: [], error: null }).then(resolve, reject); }
                };
            }
        };
        run(`mese = '${mese}'; renderTutto = () => {}`);
        await run('caricaMese()');
        assert.equal(queries.length, 1);
        assert.equal(queries[0], `mese_competenza.eq.${mese}-01,and(mese_competenza.lt.${mese}-01,stato.eq.previsto),and(stato.eq.pagato,data_pagamento.gte.${mese}-01,data_pagamento.lt.${prossimo})`);
    }
});

test('Creditor suggestions include defaults and saved historical names without duplicates or HTML injection', () => {
    const { run, element } = fixture('uscita');
    run(`movimenti = [];
        movimentiTotali = [
            { tipo: 'uscita', controparte: ' Creditore storico ', stato: 'pagato' },
            { tipo: 'uscita', controparte: 'unicredit' },
            { tipo: 'uscita', controparte: 'Creditore storico' },
            { tipo: 'uscita', controparte: 'A & "B"' },
            { tipo: 'entrata', controparte: 'Solo debitore' },
            { tipo: 'uscita', controparte: null }
        ];
        ricorrenti = [{ tipo: 'uscita', controparte: 'Canone manuale' }];
        aggiornaTipo();`);
    const lista = element('mControparteScelta').innerHTML;
    for (const nome of ['Unicredit', 'INPS', 'Agenzia delle Entrate', 'Creditore storico', 'Canone manuale']) {
        assert.ok(lista.includes(`value="${nome}"`));
    }
    assert.equal(lista.match(/value="Creditore storico"/g).length, 1);
    assert.ok(!lista.includes('value="unicredit"'));
    assert.ok(!lista.includes('Solo debitore'));
    assert.ok(lista.includes('value="A &amp; &quot;B&quot;"'));
    run("mese = '2027-01'; aggiornaTipo()");
    assert.equal(element('mControparteScelta').innerHTML, lista, 'Historical creditor names survive changing month');
});

test('Recurring form switches between creditor and debtor suggestions and newly saved names are reusable', async () => {
    const { run, element, context } = fixture();
    const salvato = { tipo: 'uscita', controparte: 'Nuovo creditore', importo: 100 };
    context.supabase = {
        from() {
            return {
                select(columns) {
                    assert.ok(columns.split(',').includes('controparte'));
                    return this;
                },
                order() { return this; },
                range() { return this; },
                then(resolve, reject) { return Promise.resolve({ data: [salvato], error: null }).then(resolve, reject); }
            };
        }
    };
    await run('caricaMovimentiTotali().then(result => { movimentiTotali = result.data; })');
    element('rTipo').value = 'uscita';
    run('popolaCollegaRicorrente()');
    assert.ok(element('rControparteScelta').innerHTML.includes('Nuovo creditore'));
    assert.ok(element('rControparteScelta').innerHTML.includes('INPS'));
    run("movimentiTotali.push({ tipo: 'entrata', controparte: 'Nuovo debitore' })");
    element('rTipo').value = 'entrata';
    run('popolaCollegaRicorrente()');
    assert.equal(element('rControparteScelta').innerHTML, '<option value="">Inserisci un nuovo nome...</option><option value="Nuovo debitore">Nuovo debitore</option>');
});

test('Visible creditor selectors fill the saved name and allow manual names without stale linked contacts', () => {
    const { run, element } = fixture('uscita');
    for (const prefisso of ['m', 'r']) {
        element(`${prefisso}ControparteScelta`).value = 'Unicredit';
        element(`${prefisso}Collega`).value = 'vecchio-fornitore';
        run(`selezionaControparte('${prefisso}')`);
        assert.equal(element(`${prefisso}Controparte`).value, 'Unicredit');
        assert.equal(element(`${prefisso}Collega`).value, '');
        if (prefisso === 'm') assert.equal(run('leggiFormMovimento().controparte'), 'Unicredit');
        element(`${prefisso}Controparte`).value = 'Nuovo nome manuale';
        element(`${prefisso}Collega`).value = 'vecchio-fornitore';
        run(`modificaControparte('${prefisso}')`);
        assert.equal(element(`${prefisso}Controparte`).value, 'Nuovo nome manuale');
        assert.equal(element(`${prefisso}ControparteScelta`).value, '');
        assert.equal(element(`${prefisso}Collega`).value, '');
        run(`selezionaControparte('${prefisso}')`);
        assert.equal(element(`${prefisso}Controparte`).value, '');
        assert.equal(element(`${prefisso}Controparte`).focused, true);
    }
    element('mControparte').value = 'unicredit';
    run("popolaControparti('uscita')");
    assert.equal(element('mControparteScelta').value, 'Unicredit', 'Editing a saved name selects its visible option');
    assert.equal(element('mControparte').value, 'unicredit', 'Populating options does not overwrite the saved text');
});

test('Charts separate company forecasts from actual payment dates without counting cancelled movements or arrears twice', () => {
    const { run } = fixture();
    run(`movimentiTotali = [
        { azienda_id: 'a1', tipo: 'entrata', stato: 'pagato', importo: 100, importo_pagato: 95, mese_competenza: '2026-10-01', data_pagamento: '2026-11-02' },
        { azienda_id: 'a1', tipo: 'uscita', stato: 'pagato', importo: 40, mese_competenza: '2026-10-01', data_pagamento: '2026-11-03' },
        { azienda_id: 'a1', tipo: 'entrata', stato: 'previsto', importo: 20, mese_competenza: '2026-10-01' },
        { azienda_id: 'a1', tipo: 'entrata', stato: 'annullato', importo: 999, mese_competenza: '2026-10-01' },
        { azienda_id: 'a2', tipo: 'entrata', stato: 'pagato', importo: 500, mese_competenza: '2026-11-01', data_pagamento: '2026-11-01' }
    ]`);
    const dati = run("datiGrafico('a1')");
    assert.equal(dati.length, 2);
    assert.deepEqual(JSON.parse(JSON.stringify(dati)), [
        { mese: '2026-10', entratePreviste: 120, uscitePreviste: 40, incassi: 0, pagamenti: 0 },
        { mese: '2026-11', entratePreviste: 0, uscitePreviste: 0, incassi: 95, pagamenti: 40 }
    ]);
    assert.equal(run("datiGrafico('a2')[0].incassi"), 500);
    assert.equal(run("datiGrafico('inesistente').length"), 0);
});

test('Chart year filter follows each event date and includes zero months and year-crossing payments', () => {
    const { run } = fixture();
    run(`movimentiTotali = [
        { azienda_id: 'a1', tipo: 'entrata', stato: 'pagato', importo: 100, mese_competenza: '2026-12-01', data_pagamento: '2027-02-02' }
    ]`);
    const tutti = run("datiGrafico('a1')");
    assert.equal(tutti.length, 3);
    assert.equal(tutti[1].mese, '2027-01');
    assert.equal(tutti[1].entratePreviste + tutti[1].incassi, 0);
    const anno = run("datiGrafico('a1', '2027')");
    assert.equal(anno.length, 12);
    assert.equal(anno[0].mese, '2027-01');
    assert.equal(anno[11].mese, '2027-12');
    assert.equal(anno[1].incassi, 100);
    assert.equal(anno.reduce((totale, r) => totale + r.entratePreviste, 0), 0);
    assert.equal(run("datiGrafico('a1', '2025').length"), 0);
});

test('Chart modal animates separate companies, switches views and cleans up old instances', () => {
    const { run, context, element } = fixture();
    const instances = [];
    context.Chart = class {
        constructor(canvas, config) { this.config = config; instances.push(this); }
        destroy() { this.destroyed = true; }
    };
    context.window = { matchMedia: () => ({ matches: false }) };
    element('graficoModal').showModal = () => { element('graficoModal').open = true; };
    element('graficoTipo').value = 'line';
    run(`aziende = [{ id: 'a1', nome: 'A & B' }, { id: 'a2', nome: 'Seconda' }];
        movimentiTotali = [
            { azienda_id: 'a1', tipo: 'entrata', stato: 'pagato', importo: 100, mese_competenza: '2026-12-01', data_pagamento: '2027-01-02' },
            { azienda_id: 'a2', tipo: 'uscita', stato: 'pagato', importo: 40, mese_competenza: '2026-12-01', data_pagamento: null }
        ]; apriGrafico()`);
    assert.equal(element('graficoModal').open, true);
    assert.ok(element('graficoAzienda').innerHTML.includes('A &amp; B'));
    assert.ok(element('graficoAnno').innerHTML.includes('2027'));
    assert.equal(instances.length, 2);
    assert.equal(instances[0].config.options.animation.duration, 900);
    assert.equal(instances[0].config.data.datasets[2].data[1], 100);
    assert.ok(element('graficiAziende').innerHTML.includes('movimenti pagati senza data'));
    assert.ok(element('graficiAziende').innerHTML.includes('Dati mensili'));
    element('graficoAzienda').value = 'a1';
    element('graficoAnno').value = '2027';
    element('graficoTipo').value = 'bar';
    context.window.matchMedia = () => ({ matches: true });
    run('renderGrafici()');
    assert.equal(instances.length, 3);
    assert.ok(instances[0].destroyed && instances[1].destroyed);
    assert.equal(instances[2].config.type, 'bar');
    assert.equal(instances[2].config.options.animation, false);
    run('distruggiGrafici()');
    assert.ok(instances[2].destroyed);
});
