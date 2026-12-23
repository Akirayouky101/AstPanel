import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const source = await readFile(new URL('../Api/admin-app.js', import.meta.url), 'utf8');
const id = '11111111-1111-4111-8111-111111111111';
const relatedId = '22222222-2222-4222-8222-222222222222';
const profile = { id: '33333333-3333-4333-8333-333333333333' };

async function fixture() {
    const state = {
        tables: { clients: [], fornitori: [], tasks: [], component_fornitori: [] },
        error: null, uploads: [], removed: [], cleanupError: null, uploadError: null, queries: []
    };
    const backend = {
        unwrap({ data, error }) { if (error) throw error; return data; },
        supabaseAdmin: {
            from(table) {
                let operation = 'read', input, start = 0, end = Infinity, single = false, countOnly = false;
                const filters = [], ordering = [];
                const query = {
                    select(columns, options) { countOnly = options?.head === true; state.queries.push([table, columns]); return this; },
                    order(column) { ordering.push(column); return this; },
                    range(a, b) { start = a; end = b; return this; },
                    eq(key, value) { filters.push(row => key.split('.').reduce((v, k) => v?.[k], row) === value); return this; },
                    neq(key, value) { filters.push(row => row[key] !== value); return this; },
                    insert(data) { operation = 'insert'; input = data; return this; },
                    update(data) { operation = 'update'; input = data; return this; },
                    delete() { operation = 'delete'; return this; },
                    single() { single = true; return this; },
                    maybeSingle() { single = true; return this; },
                    then(resolve, reject) {
                        if (state.error) return Promise.resolve({ data: null, error: state.error }).then(resolve, reject);
                        const tableRows = state.tables[table];
                        let rows = tableRows.filter(row => filters.every(filter => filter(row)));
                        if (operation === 'insert') { tableRows.push({ ...input }); rows = [tableRows.at(-1)]; }
                        if (operation === 'update') rows.forEach(row => Object.assign(row, input));
                        if (operation === 'delete') state.tables[table] = tableRows.filter(row => !rows.includes(row));
                        rows = [...rows].sort((a, b) => {
                            for (const key of ordering) {
                                const result = String(a[key] ?? '').localeCompare(String(b[key] ?? ''));
                                if (result) return result;
                            }
                            return 0;
                        });
                        return Promise.resolve({ data: countOnly ? null : single ? rows[0] ?? null : rows.slice(start, end + 1),
                            count: rows.length, error: null }).then(resolve, reject);
                    }
                };
                return query;
            },
            storage: {
                from(bucket) {
                    assert.equal(bucket, 'loghi-fornitori');
                    return {
                        async upload(path, bytes, options) {
                            state.uploads.push({ path, bytes, options });
                            return { data: { path }, error: state.uploadError };
                        },
                        getPublicUrl(path) { return { data: { publicUrl: `https://example.test/${path}` } }; },
                        async remove(paths) { state.removed.push(...paths); return { data: paths, error: state.cleanupError }; }
                    };
                }
            }
        }
    };
    const key = `__directory${crypto.randomUUID().replaceAll('-', '')}`;
    globalThis[key] = backend;
    const executable = source.replace("import { createClient } from '@supabase/supabase-js';", '')
        .replace(/import \{ (\w+) \} from '\.\/admin-warehouse-[^']+\.js';/g, 'const $1 = async () => null;')
        .replace(/import \{\s*authenticate,[\s\S]*?\} from '\.\/admin-users\.js';/,
            `const { supabaseAdmin, unwrap } = globalThis.${key};`);
    const module = await import(`data:text/javascript;base64,${Buffer.from(executable).toString('base64')}`);
    delete globalThis[key];
    return { state, action: body => module.directoryAction(body, profile) };
}

test('Anagrafica: complete lists paginate beyond database row cap and statistics are real', async () => {
    const { state, action } = await fixture();
    state.tables.clients = Array.from({ length: 1101 }, (_, index) => ({ id: String(index).padStart(6, '0'), ragione_sociale: 'Cliente' }));
    state.tables.tasks = [{ stato: 'completato' }, { stato: 'in_corso' }, { stato: 'da_fare' }];
    const clients = await action({ action: 'clients-list' });
    assert.equal(clients.body.records.length, 1101);
    assert.equal(clients.body.activeTasks, 2);
    state.tables.fornitori = state.tables.clients;
    assert.equal((await action({ action: 'suppliers-list' })).body.records.length, 1101);
    assert.equal(await action({ action: 'unknown' }), null);
});

test('Clienti: create, relation, zero coordinates, private names, update preserving hidden columns and delete', async () => {
    const { state, action } = await fixture();
    state.tables.clients.push({ id: relatedId, tipo_cliente: 'amministratore_condominio' });
    const created = await action({ action: 'clients-create', record: {
        tipo_cliente: 'condominio', ragione_sociale: ' Condominio ',
        nome_amministratore: 'Mario', email_amministratore: 'mario@example.test',
        telefono_amministratore: '123', amministratore_id: relatedId,
        latitudine: 0, longitudine: 0, sede_legale_indirizzo: 'Via Legale',
        id: 'injected', created_at: 'injected', unsupported: 'ignore'
    } });
    assert.equal(created.status, 201);
    const saved = created.body.record;
    assert.notEqual(saved.id, 'injected');
    assert.equal(saved.unsupported, undefined);
    assert.equal(saved.created_at, undefined);
    assert.equal(saved.ragione_sociale, 'Condominio');
    assert.equal(saved.email, 'mario@example.test');
    assert.equal(saved.latitudine, 0);
    assert.equal(saved.longitudine, 0);
    saved.whatsapp_number = 'untouched';
    const updated = await action({ action: 'clients-update', id: saved.id, record: {
        tipo_cliente: 'privato', nome: ' Anna ', cognome: 'Bianchi', provincia: 'mi', amministratore_id: null
    } });
    assert.equal(updated.body.record.ragione_sociale, 'Anna Bianchi');
    assert.equal(updated.body.record.provincia, 'MI');
    assert.equal(updated.body.record.whatsapp_number, 'untouched');
    assert.equal(updated.body.record.amministratore_id, null);
    assert.equal((await action({ action: 'clients-delete', id: saved.id })).body.success, true);
    assert.equal(state.tables.clients.length, 1);
});

test('Clienti: bad ids, relationships, coordinates, names and email reject before writes', async () => {
    const { state, action } = await fixture();
    const base = { tipo_cliente: 'azienda', ragione_sociale: 'Test' };
    for (const invalid of [
        { tipo_cliente: 'unknown' }, { ragione_sociale: '' }, { email: 'not-email' },
        { latitudine: 91, longitudine: 0 }, { latitudine: '0', longitudine: 0 },
        { latitudine: 0 }, { latitudine: 0, longitudine: Infinity },
        { azienda_id: 'invalid' }, { amministratore_id: relatedId },
        { nome: 'x'.repeat(101) }, { ragione_sociale: 123 }
    ]) {
        await assert.rejects(action({ action: 'clients-create', record: { ...base, ...invalid } }), { status: 400 });
        assert.equal(state.tables.clients.length, 0);
    }
    await assert.rejects(action({ action: 'clients-update', id: 'bad', record: base }), { status: 400 });
    await assert.rejects(action({ action: 'clients-update', id, record: base }), { status: 404 });
    state.tables.clients.push({ ...base, id });
    await assert.rejects(action({ action: 'clients-update', id, record: { azienda_id: id } }), { status: 400 });
});

test('Fornitori: all web fields, zero delivery, creator attribution, update and deletion', async () => {
    const { state, action } = await fixture();
    const created = await action({ action: 'suppliers-create', record: {
        ragione_sociale: 'Fornitore', referente_commerciale: 'Mario', referente_email: 'ordini@example.test',
        referente_telefono: '123', email_ufficio: 'ufficio@example.test', provincia: 'mi',
        giorni_consegna: 0, attivo: false, iban: 'IT-test', note: 'note', created_by: 'injected', logo_url: 'injected'
    } });
    assert.equal(created.status, 201);
    assert.equal(created.body.record.created_by, profile.id);
    assert.equal(created.body.record.logo_url, undefined);
    assert.equal(created.body.record.giorni_consegna, 0);
    assert.equal(created.body.record.attivo, false);
    assert.equal(created.body.record.referente_email, 'ordini@example.test');
    const supplierId = created.body.record.id;
    const updated = await action({ action: 'suppliers-update', id: supplierId, record: { attivo: true } });
    assert.equal(updated.body.record.created_by, profile.id);
    assert.equal(updated.body.record.attivo, true);
    for (const bad of [{ giorni_consegna: -1 }, { giorni_consegna: 2.5 }, { attivo: 'true' }, { provincia: 'abc' }]) {
        await assert.rejects(action({ action: 'suppliers-update', id: supplierId, record: bad }), { status: 400 });
    }
    assert.equal((await action({ action: 'suppliers-delete', id: supplierId })).body.success, true);
});

test('Fornitori: only active associated products returned with supplier-specific price/code and stable pagination', async () => {
    const { state, action } = await fixture();
    const product = { id: relatedId, nome: 'Prodotto', codice: 'internal', stato: 'attivo', quantita_disponibile: 0 };
    state.tables.component_fornitori = [
        { id: 'a', fornitore_id: id, attivo: true, product, prezzo_acquisto: 0, codice_fornitore: 'supplier-code', principale: true },
        { id: 'b', fornitore_id: id, attivo: false, product },
        { id: 'c', fornitore_id: relatedId, attivo: true, product },
        { id: 'd', fornitore_id: id, attivo: true, product: { ...product, stato: 'eliminato' } }
    ];
    const result = await action({ action: 'supplier-products', id });
    assert.equal(result.body.products.length, 1);
    assert.equal(result.body.products[0].codice, 'supplier-code');
    assert.equal(result.body.products[0].prezzo_acquisto, 0);
    assert.equal(result.body.products[0].principale, true);
});

test('Fornitori: logos enforce format/size, preserve existing URL, support removal and report storage errors', async () => {
    const { state, action } = await fixture();
    state.tables.fornitori.push({ id, ragione_sociale: 'Fornitore', logo_url: 'original' });
    const logo = { contentType: 'image/png', base64: Buffer.from('89504e470d0a1a0a', 'hex').toString('base64') };
    const uploaded = await action({ action: 'suppliers-update', id, record: {}, logo });
    assert.equal(state.uploads.length, 1);
    assert.equal(state.uploads[0].options.upsert, false);
    const url = uploaded.body.record.logo_url;
    assert.match(url, /^https:\/\/example.test\/fornitore_/);
    assert.equal((await action({ action: 'suppliers-update', id, record: {} })).body.record.logo_url, url);
    assert.equal((await action({ action: 'suppliers-update', id, record: {}, removeLogo: true })).body.record.logo_url, null);
    for (const bad of [
        { contentType: 'text/plain', base64: logo.base64 },
        { contentType: 'image/png', base64: 'aW52YWxpZA==' },
        { contentType: 'image/png', base64: '*' },
        { contentType: 'image/png', base64: Buffer.alloc(2 * 1024 * 1024 + 1).toString('base64') }
    ]) await assert.rejects(action({ action: 'suppliers-update', id, record: {}, logo: bad }), { status: 400 });
    state.uploadError = new Error('Storage unavailable');
    await assert.rejects(action({ action: 'suppliers-update', id, record: {}, logo }), /Storage unavailable/);
});

test('Fornitori: new logo is cleaned up if the following database mutation fails', async () => {
    const { state, action } = await fixture();
    const originalPush = state.uploads.push.bind(state.uploads);
    state.uploads.push = (...items) => { state.error = new Error('Database unavailable'); return originalPush(...items); };
    const logo = { contentType: 'image/jpeg', base64: Buffer.from('ffd8ff', 'hex').toString('base64') };
    await assert.rejects(action({ action: 'suppliers-create', record: { ragione_sociale: 'Test' }, logo }), /Database unavailable/);
    assert.deepEqual(state.removed, [state.uploads[0].path]);
    state.error = null;
    state.cleanupError = new Error('Storage cleanup failed');
    await assert.rejects(action({ action: 'suppliers-create', record: { ragione_sociale: 'Test' }, logo }), /Pulizia del logo non riuscita/);
});
