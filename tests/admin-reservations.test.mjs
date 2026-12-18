import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const source = await readFile(new URL('../api/admin-app.js', import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

async function fixture() {
    const state = { records: [], writes: [], reads: [], error: null, mutateBeforeUpdate: null };
    const backend = {
        unwrap({ data, error }) { if (error) throw error; return data; },
        supabaseAdmin: {
            async rpc(name, args) {
                assert.equal(name, 'release_warehouse_reservation');
                if (state.error) return { error: state.error };
                if (state.mutateBeforeUpdate) state.mutateBeforeUpdate();
                const row = state.records.find(record => record.id === args.p_id);
                if (!row) return { error: { code: 'KT404', message: 'Impegno non trovato.' } };
                if (row.stato !== 'attivo') return { error: { code: 'KT409', message: 'Impegno non piu attivo.' } };
                Object.assign(row, { stato: 'annullato', completed_at: new Date().toISOString() });
                state.writes.push({ id: args.p_id });
                return { data: { id: row.id, stato: row.stato, completed_at: row.completed_at }, error: null };
            },
            from(table) {
                assert.equal(table, 'impegni_magazzino');
                const filters = [], ordering = [];
                let input, single = false, start = 0, end = Infinity;
                return {
                    select(columns) { state.reads.push(columns); return this; },
                    order(column) { ordering.push(column); return this; },
                    range(a, b) { start = a; end = b; return this; },
                    eq(key, value) { filters.push(row => row[key] === value); return this; },
                    maybeSingle() { single = true; return this; },
                    update(data) { input = data; return this; },
                    then(resolve, reject) {
                        if (state.error) return Promise.resolve({ error: state.error }).then(resolve, reject);
                        if (input && state.mutateBeforeUpdate) state.mutateBeforeUpdate();
                        const rows = state.records.filter(row => filters.every(filter => filter(row)));
                        if (input) {
                            rows.forEach(row => Object.assign(row, input));
                            state.writes.push({ input, matched: rows.map(row => row.id) });
                        }
                        rows.sort((a, b) => {
                            for (const column of ordering) {
                                const result = String(a[column]).localeCompare(String(b[column]));
                                if (result) return result;
                            }
                            return 0;
                        });
                        return Promise.resolve({ data: single ? rows[0] ?? null : rows.slice(start, end + 1), error: null }).then(resolve, reject);
                    }
                };
            }
        }
    };
    const key = `__reservations${crypto.randomUUID().replaceAll('-', '')}`;
    globalThis[key] = backend;
    const executable = source.replace("import { createClient } from '@supabase/supabase-js';", '')
        .replace("import '../attendance-utils.js';", `import '${new URL('../attendance-utils.js', import.meta.url).href}';`)
        .replace(/import \{ (\w+) \} from '\.\/admin-warehouse-[^']+\.js';/g, 'const $1 = async () => null;')
        .replace(/import \{\s*authenticate,[\s\S]*?\} from '\.\/admin-users\.js';/,
            `const { supabaseAdmin, unwrap } = globalThis.${key};`);
    const { reservationAction } = await import(`data:text/javascript;base64,${Buffer.from(executable).toString('base64')}`);
    delete globalThis[key];
    return { state, action: reservationAction };
}

test('Reservations list includes every page and relation in stable newest-first order', async () => {
    const { state, action } = await fixture();
    state.records = Array.from({ length: 1101 }, (_, n) => ({
        id: id(n), created_at: n < 800 ? '2026-11-09' : '2026-11-10', quantita_impegnata: 2.5, stato: 'attivo'
    }));
    const result = await action({ action: 'reservations-list' });
    assert.equal(result.records.length, 1101);
    assert.equal(result.records[0].id, id(1100));
    assert.equal(result.records.at(-1).id, id(0));
    assert.ok(state.reads.every(columns => ['components:prodotto_id', 'preventivi:preventivo_id',
        'tasks:lavorazione_id', 'kits:kit_id', 'completed_at', 'quantita_impegnata'].every(name => columns.includes(name))));
    assert.deepEqual(state.writes, []);
    assert.equal(await action({ action: 'unknown' }), null);
});

test('Release invokes the atomic reservation RPC and preserves other records', async () => {
    const { state, action } = await fixture();
    state.records = [
        { id: id(1), stato: 'attivo', quantita_impegnata: 2.5, note: 'Original note', prodotto_id: id(10) },
        { id: id(2), stato: 'attivo', quantita_impegnata: 8, note: 'Unchanged' }
    ];
    const result = await action({ action: 'reservations-release', id: id(1), stato: 'completato', quantita_impegnata: 999 });
    assert.equal(result.record.stato, 'annullato');
    assert.equal(state.records[0].quantita_impegnata, 2.5);
    assert.equal(state.records[0].note, 'Original note');
    assert.ok(Math.abs(Date.now() - Date.parse(result.record.completed_at)) < 5_000);
    assert.deepEqual(state.writes, [{ id: id(1) }]);
    assert.equal(state.records[1].stato, 'attivo');
    await assert.rejects(action({ action: 'reservations-release', id: id(1) }), { status: 409 });
    await assert.rejects(action({ action: 'reservations-release', id: id(99) }), { status: 404 });
    await assert.rejects(action({ action: 'reservations-release', id: 'invalid' }), { status: 400 });
});

test('Concurrent completion cannot be overwritten by release, and DB errors stay explicit', async () => {
    const { state, action } = await fixture();
    state.records = [{ id: id(1), stato: 'attivo' }];
    state.mutateBeforeUpdate = () => { state.records[0].stato = 'completato'; };
    await assert.rejects(action({ action: 'reservations-release', id: id(1) }), { status: 409 });
    assert.equal(state.records[0].stato, 'completato');
    assert.equal(state.records[0].completed_at, undefined);
    state.error = new Error('Database offline');
    await assert.rejects(action({ action: 'reservations-list' }), /Database offline/);
    await assert.rejects(action({ action: 'reservations-release', id: id(1) }), /Database offline/);
});
