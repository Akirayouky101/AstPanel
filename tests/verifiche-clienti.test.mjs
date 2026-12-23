import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';
import { PGlite } from '@electric-sql/pglite';

const root = new URL('../', import.meta.url);
const helper = await readFile(new URL('Admin/verifiche-clienti.js', root), 'utf8');
const uppercaseHelper = await readFile(new URL('verification-uppercase.js', root), 'utf8');
const subjectPage = await readFile(new URL('Admin/verifiche-soggetto.js', root), 'utf8');
const verificationPage = await readFile(new URL('Admin/verifiche-semestrali-comune.html', root), 'utf8');
const migration = await readFile(new URL('migrations/add-verifiche-clienti-snapshot.sql', root), 'utf8');
const locationsMigration = await readFile(new URL('migrations/add-clienti-sedi-luoghi.sql', root), 'utf8');

test('Ricerca e dati cliente rispettano tipi e valori legacy del pannello', () => {
    const context = vm.createContext({});
    vm.runInContext(helper, context);
    const api = context.VerificheClienti;
    const company = {
        tipo_cliente: 'azienda', ragione_sociale: 'Alfa Srl', partita_iva: '123',
        indirizzo: 'Via Roma 1', cap: '10014', citta: 'Caluso', provincia: 'TO',
        nome_referente: 'Luca', cognome_referente: 'Verdi'
    };
    const person = { nome: 'Anna', cognome: 'Rossi', indirizzo: 'Via Sole 2' };
    assert.equal(api.match(company, 'azienda', '123'), true);
    assert.equal(api.match(company, 'privato', 'alfa'), false);
    assert.equal(api.match(person, 'privato', 'ROSSI'), true);
    assert.equal(api.match({ ...person, tipo_cliente: 'comune' }, 'privato', 'rossi'), false);
    assert.equal(api.snapshot(company, 'azienda').referente, 'Luca Verdi');
    assert.equal(api.snapshot(company, 'azienda').indirizzo, 'Via Roma 1, 10014 Caluso (TO)');
    assert.equal(api.snapshot(person, 'privato').nome, 'Anna');
});

test('Sedi legacy e luoghi vengono filtrati per cliente e sede', () => {
    const context = vm.createContext({});
    vm.runInContext(helper, context);
    const api = context.VerificheClienti;
    const clients = [
        { id: 's1', tipo_cliente: 'struttura', azienda_id: 'a1' },
        { id: 's2', tipo_cliente: 'struttura', soggetto_id: 'p1' },
        { id: 'l1', tipo_cliente: 'luogo', soggetto_id: 'a1', sede_id: 's1' },
        { id: 'l2', tipo_cliente: 'luogo', soggetto_id: 'a1', sede_id: 'altro' },
        { id: 'l3', tipo_cliente: 'luogo', azienda_id: 'a1' },
        { id: 'l4', tipo_cliente: 'luogo', soggetto_id: 'p1', sede_id: 's2' }
    ];
    assert.deepEqual(Array.from(api.sitesFor(clients, 'a1'), c => c.id), ['s1']);
    assert.deepEqual(Array.from(api.sitesFor(clients, 'p1'), c => c.id), ['s2']);
    assert.deepEqual(Array.from(api.placesFor(clients, 'a1', 's1'), c => c.id), ['l1', 'l3']);
    assert.deepEqual(Array.from(api.placesFor(clients, 'p1', 's2'), c => c.id), ['l4']);
});

for (const sector of ['azienda', 'privato']) {
    test(`Selezione ${sector}: ricerca, sede, luogo e ripristino della bozza`, async () => {
        class Element {
            constructor(id = '') { this.id = id; this.value = ''; this.options = []; this.children = []; this.events = {}; this.dataset = {}; }
            replaceChildren(...children) { this.children = children; this.options = children; this.value = ''; }
            add(option) { this.options.push(option); }
            appendChild(child) { this.children.push(child); }
            append(...children) { this.children.push(...children); }
            addEventListener(event, callback) { this.events[event] = callback; }
            setAttribute(name, value) { this[name] = value; }
            contains(element) { return this.children.includes(element); }
            querySelectorAll() { return this.children.flatMap(child => child.children); }
            get selectedOptions() { return this.options.filter(option => option.value === this.value); }
        }
        class Option {
            constructor(text, value) { this.textContent = text; this.value = value; }
        }
        const elements = new Map();
        const document = {
            getElementById(id) { if (!elements.has(id)) elements.set(id, new Element(id)); return elements.get(id); },
            createElement() { return new Element(); },
            addEventListener() {}
        };
        const client = sector === 'azienda'
            ? { id: 'a', tipo_cliente: sector, ragione_sociale: 'Alfa', indirizzo: 'Via Principale 1' }
            : { id: 'a', tipo_cliente: sector, nome: 'Anna', cognome: 'Rossi', indirizzo: 'Via Principale 1' };
        const clients = [
            client,
            { id: 's1', tipo_cliente: 'struttura', soggetto_id: 'a', indirizzo: 'Via Sede 2', citta: 'Caluso' },
            { id: 's2', tipo_cliente: 'struttura', soggetto_id: 'a', ragione_sociale: 'Deposito' },
            { id: 'l1', tipo_cliente: 'luogo', soggetto_id: 'a', sede_id: 's1', ragione_sociale: 'Laboratorio', indirizzo: 'Via Luogo 3' }
        ];
        const db = { from(table) {
            const query = {
                select() { return query; }, order() { return query; }, range() { return query; },
                eq() { return query; }, limit() { return query; },
                then(resolve) { resolve({ data: table === 'clients' ? clients : [{ id: 'check-1', data_verifica: '2026-01-02' }], error: null }); }
            };
            return query;
        } };
        const key = `verifiche-soggetto-${sector}`;
        const storage = new Map([[key, JSON.stringify({
            client_id: 'a', sede_key: 's1', luogo_id: 'l1', luogo_nome: 'Vecchio luogo', indirizzo: 'Via Luogo 3'
        })]]);
        const context = vm.createContext({
            document, Option, URLSearchParams, console,
            location: { search: `?settore=${sector}` },
            sessionStorage: {
                getItem: key => storage.get(key) || null,
                setItem: (key, value) => storage.set(key, value),
                removeItem: key => storage.delete(key)
            },
            AuthHelper: { requireLogin: async () => true },
            VerificationAccess: { allowed: async () => true },
            supabase: db
        });
        context.window = context;
        vm.runInContext(uppercaseHelper, context);
        vm.runInContext(helper, context);
        vm.runInContext(subjectPage, context);
        await new Promise(resolve => setImmediate(resolve));
        const site = document.getElementById('site');
        const place = document.getElementById('place');
        const address = document.getElementById('address');
        assert.equal(site.value, 's1');
        assert.equal(site.selectedOptions[0].textContent, 'Via Sede 2, Caluso');
        assert.equal(place.value, 'l1');
        assert.equal(address.value, 'VIA LUOGO 3');
        assert.equal(JSON.parse(storage.get(key)).luogo_id, 'l1');
        assert.equal(JSON.parse(storage.get(key)).luogo_nome, 'LABORATORIO');
        assert.equal(JSON.parse(storage.get(key)).client_id, 'a');
        assert.equal(JSON.parse(storage.get(key)).sede_id, 's1');
        assert.equal(JSON.parse(storage.get(key)).sede_nome, 'VIA SEDE 2, CALUSO');
        const history = document.getElementById('history');
        assert.equal(history.children.length, 1);
        assert.equal(history.children[0].children[1].href, `verifiche-semestrali-comune.html?settore=${sector}&vista=scheda&id=check-1`);
        site.value = 's2';
        site.events.change();
        assert.equal(address.value, '');
        assert.equal(place.value, '');
        assert.equal(document.getElementById('placeField').hidden, true);
        assert.match(site.selectedOptions[0].textContent, /indirizzo non disponibile/);
        site.value = '__main__';
        site.events.change();
        assert.match(site.selectedOptions[0].textContent, /Via Principale 1/);
        assert.equal(address.value, 'VIA PRINCIPALE 1');
        const search = document.getElementById('clientSearch');
        search.value = sector === 'azienda' ? 'alfa' : 'rossi';
        search.events.input();
        const results = document.getElementById('clientOptions');
        assert.equal(results.children.length, 1);
        results.children[0].events.click();
        assert.equal(search.value, sector === 'azienda' ? 'Alfa' : 'Anna Rossi');
        assert.equal(document.getElementById('newSheet').disabled, false);
        assert.equal(site.value, '__main__');
        assert.equal(address.value, 'VIA PRINCIPALE 1');
        site.value = 's1';
        site.events.change();
        assert.equal(address.value, 'VIA SEDE 2, CALUSO');
        place.value = 'l1';
        place.events.change();
        assert.equal(address.value, 'VIA LUOGO 3');
        assert.equal(JSON.parse(storage.get(key)).luogo_id, 'l1');
    });
}

test('Piano e voce personalizzata descrivono un solo quadro senza spostare le righe storiche', () => {
    function section(start, end) {
        const from = verificationPage.indexOf(start);
        const to = verificationPage.indexOf(end, from);
        assert.ok(from !== -1 && to > from);
        return verificationPage.slice(from, to);
    }
    const elements = new Map();
    const document = { getElementById(id) {
        if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', className: '' });
        return elements.get(id);
    } };
    const context = vm.createContext({ document, localStorage: { setItem() {} } });
    vm.runInContext(uppercaseHelper, context);
    vm.runInContext(`
        let sheetMode = true;
        let _quadroSelezionate = new Set();
        let _pianoOrdine = [];
        let _quadroOpzioni = [];
        const QUADRO_DEFAULT = [];
        let _righe = [{ piano: '1° Piano (P1)', ubicazione: 'Riga 1' }, { piano: 'Cucina', ubicazione: 'Riga 2' }];
        function _buildRigaHtml(riga) { return '<tr><td>' + riga.ubicazione + '</td></tr>'; }
        function renderQuadroOpzioni() {}
    `, context);
    vm.runInContext(section('    function toggleQuadroOpzione(', '    function rimuoviPianoSezione('), context);
    vm.runInContext(section('    function aggiornaQuadroUI(', '    function toggleQuadroPicker('), context);
    vm.runInContext(section('    function aggiungiVoceQuadro(', '    function ricalcolaProssima('), context);
    vm.runInContext(section('    function renderRighe()', '    // ── Dropdown Marche'), context);
    context.toggleQuadroOpzione('1° Piano (P1)', true);
    context.toggleQuadroOpzione('1° PIANO (P1)', true);
    document.getElementById('quadroNuovaVoce').value = 'Quadro cucina';
    context.aggiungiVoceQuadro();
    assert.equal(document.getElementById('f_quadro').value, '1° Piano (P1) + QUADRO CUCINA');
    let markup = document.getElementById('righeContainer').innerHTML;
    assert.equal((markup.match(/<table/g) || []).length, 1);
    assert.match(markup, /Riga 1/);
    assert.match(markup, /Riga 2/);
    assert.equal(vm.runInContext("_righe.map(r => r.piano).join('|')", context), '1° Piano (P1)|Cucina');
    vm.runInContext('sheetMode = false; renderRighe()', context);
    markup = document.getElementById('righeContainer').innerHTML;
    assert.ok((markup.match(/<table/g) || []).length > 1, 'Comune conserva la suddivisione esistente');
});

test('La zona di una riga storica rimane selezionata senza modificarne il valore salvato', () => {
    const start = verificationPage.indexOf('    function _buildRigaHtml(');
    const end = verificationPage.indexOf('    function spostaNellaSezione(', start);
    assert.ok(start !== -1 && end > start);
    const context = vm.createContext({});
    vm.runInContext(uppercaseHelper, context);
    vm.runInContext(verificationPage.slice(start, end), context);
    const row = { zona: 'Zona 1', ubicazione: 'Sala', marca: 'BTicino', codice: 'abc' };
    const html = context._buildRigaHtml(row, 0);
    assert.match(html, /value="ZONA 1" selected/);
    assert.equal(row.zona, 'Zona 1');
    assert.equal(row.marca, 'BTicino');
});

test('Migrazione sedi isolata è ripetibile e non altera i legami legacy', async () => {
    const db = new PGlite();
    try {
        await db.exec(`
            CREATE TABLE public.clients(id uuid PRIMARY KEY, azienda_id uuid, comune_id uuid);
            INSERT INTO public.clients VALUES ('00000000-0000-0000-0000-000000000001', NULL, NULL),
                ('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', NULL),
                ('00000000-0000-0000-0000-000000000003', NULL, NULL);
        `);
        await db.exec(locationsMigration);
        await db.exec(locationsMigration);
        await db.exec(`
            UPDATE public.clients SET soggetto_id='00000000-0000-0000-0000-000000000001',
                sede_id='00000000-0000-0000-0000-000000000002'
                WHERE id='00000000-0000-0000-0000-000000000003';
        `);
        const { rows } = await db.query('SELECT azienda_id, soggetto_id, sede_id FROM public.clients ORDER BY id');
        assert.equal(rows[1].azienda_id, '00000000-0000-0000-0000-000000000001');
        assert.equal(rows[2].sede_id, '00000000-0000-0000-0000-000000000002');
        await db.exec("DELETE FROM public.clients WHERE id='00000000-0000-0000-0000-000000000002'");
        const result = await db.query("SELECT soggetto_id, sede_id FROM public.clients WHERE id='00000000-0000-0000-0000-000000000003'");
        assert.equal(result.rows[0].sede_id, null);
        assert.equal(result.rows[0].soggetto_id, '00000000-0000-0000-0000-000000000001');
    } finally {
        await db.close();
    }
});

test('Migrazione isolata conserva storico e protegge solo i nuovi settori', async () => {
    const db = new PGlite();
    try {
        await db.exec(`
            CREATE ROLE authenticated;
            CREATE TABLE public.clients(id uuid PRIMARY KEY, ragione_sociale text);
            CREATE TABLE public.verifiche(id int PRIMARY KEY, settore text NOT NULL, cliente_id uuid REFERENCES public.clients(id));
            CREATE FUNCTION public.can_access_verifiche() RETURNS boolean LANGUAGE sql STABLE
                AS $$ SELECT current_setting('test.allowed', true) = 'yes' $$;
            ALTER TABLE public.verifiche ENABLE ROW LEVEL SECURITY;
            CREATE POLICY old_access ON public.verifiche FOR ALL TO authenticated USING (true) WITH CHECK (true);
            GRANT SELECT, INSERT, UPDATE, DELETE ON public.verifiche TO authenticated;
        `);
        await db.exec(migration);
        await db.exec(migration);
        await db.exec(`
            INSERT INTO public.clients VALUES ('00000000-0000-0000-0000-000000000001', 'Alfa');
            SET ROLE authenticated;
            SET test.allowed = 'yes';
            INSERT INTO public.verifiche VALUES
                (1, 'azienda', '00000000-0000-0000-0000-000000000001', '{"ragione_sociale":"Alfa","indirizzo":"Via Roma"}'),
                (2, 'privato', NULL, '{"nome":"Anna"}'),
                (3, 'comune', NULL, NULL);
            RESET ROLE;
            UPDATE public.clients SET ragione_sociale = 'Alfa Nuova';
        `);
        let result = await db.query("SELECT cliente_snapshot->>'ragione_sociale' AS nome FROM public.verifiche WHERE id=1");
        assert.equal(result.rows[0].nome, 'Alfa');
        await db.exec("SET ROLE authenticated; SET test.allowed = 'no'");
        result = await db.query('SELECT id FROM public.verifiche ORDER BY id');
        assert.deepEqual(result.rows.map(row => row.id), [3]);
        await assert.rejects(db.exec("INSERT INTO public.verifiche(id, settore) VALUES (4, 'privato')"), /row-level security/i);
        await assert.rejects(db.exec("UPDATE public.verifiche SET settore='azienda' WHERE id=3"), /row-level security/i);
        await db.exec("SET test.allowed = 'yes'");
        result = await db.query('SELECT id FROM public.verifiche ORDER BY id');
        assert.deepEqual(result.rows.map(row => row.id), [1, 2, 3]);
    } finally {
        await db.close();
    }
});
