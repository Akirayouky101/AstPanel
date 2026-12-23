import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const root = new URL('../', import.meta.url);
const accessScript = await readFile(new URL('verification-access.js', root), 'utf8');

test('Tornata Android: scelta persistita, errori espliciti e lettura riservata ai gestori', async () => {
    let response = { data: [{ group_id: 'new-round' }], error: null };
    let reads = 0;
    const errors = [];
    const context = vm.createContext({
        gestoreTornate: true,
        sbClient: { from: name => {
            reads++; assert.equal(name, 'verifiche_visible_folders');
            return { select: columns => {
                assert.equal(columns, 'group_id');
                return Promise.resolve(response);
            } };
        } }, console: { error: (...args) => errors.push(args) }
    });
    vm.runInContext(await readFile(new URL('verification-rounds.js', root), 'utf8'), context);
    await context.loadActiveVerificationRound();
    assert.equal(vm.runInContext("visibleVerificationFolders.has('new-round')", context), true);
    response = { data: null, error: { message: 'migration missing' } };
    await context.loadActiveVerificationRound();
    assert.match(vm.runInContext('activeVerificationRoundError', context), /add-verifiche-visible-folders.sql/);
    assert.equal(errors.length, 1);
    response = { data: null, error: null };
    await context.loadActiveVerificationRound();
    assert.equal(vm.runInContext('visibleVerificationFolders.size', context), 0);
    context.gestoreTornate = false;
    await context.loadActiveVerificationRound();
    assert.equal(reads, 3);
});

test('Tornate legacy: riconosce date manuali a due/quattro cifre senza confondere le sedi', async () => {
    const context = vm.createContext({});
    vm.runInContext(await readFile(new URL('verification-rounds.js', root), 'utf8'), context);
    for (const [nome, expected] of [['18/10/26', '2026-10-18'], ['18/10/2026', '2026-10-18'], ['29/02/28', '2028-02-29'],
        ['31/02/26', null], ['COMUNE', null], ['Caluso 2026', null]]) {
        assert.equal(context.verificationGroupDate({ nome }), expected);
    }
    assert.equal(context.verificationGroupDate({ nome: 'Nome modificato', round_date: '2026-10-18' }), '2026-10-18');
});

test('Occhi cartelle: scelte multiple, ereditarieta, errore e doppi clic', async () => {
    const groups = [
        { id: 'round', nome: '02/11/26', parent_id: null },
        { id: 'are', nome: 'ARE', parent_id: 'round' },
        { id: 'other', nome: 'COMUNE', parent_id: null },
        { id: 'history', nome: '18/10/26', parent_id: 'round' }
    ];
    let resolve;
    const calls = [], alerts = [];
    const context = vm.createContext({
        gestoreTornate: true, listaGruppi: groups, renderLista() {},
        esc: value => value.replaceAll("'", '&#39;'),
        alert: message => alerts.push(message), console: { error() {} },
        sbClient: { rpc: (name, payload) => {
            calls.push({ name, payload });
            return new Promise(done => { resolve = done; });
        } }
    });
    vm.runInContext(await readFile(new URL('verification-rounds.js', root), 'utf8'), context);
    const first = context.toggleVerificationFolder('round');
    await context.toggleVerificationFolder('round');
    assert.equal(calls.length, 1);
    resolve({ error: null }); await first;
    assert.equal(context.verificationFolderVisibility(groups[1]).inherited, true);
    assert.equal(context.verificationFolderVisibility(groups[3]).inherited, false);
    assert.match(context.verificationVisibilityButton(groups[1]), /disabled/);
    const second = context.toggleVerificationFolder('other');
    resolve({ error: null }); await second;
    assert.equal(vm.runInContext('visibleVerificationFolders.size', context), 2);
    const failed = context.toggleVerificationFolder('round');
    resolve({ error: { message: 'rete non disponibile' } }); await failed;
    assert.equal(vm.runInContext("visibleVerificationFolders.has('round')", context), true);
    assert.equal(alerts.length, 1);
    const off = context.toggleVerificationFolder('round');
    resolve({ error: null }); await off;
    assert.equal(vm.runInContext("visibleVerificationFolders.has('other')", context), true);
    assert.equal(context.verificationFolderVisibility(groups[1]).inherited, false);
});

test('Calendario tornate: settimane da lunedi, mesi, bisestili e date ISO locali', async () => {
    const script = await readFile(new URL('verification-rounds.js', root), 'utf8');
    const context = vm.createContext({});
    vm.runInContext(script, context);
    const days = (year, month) => Array.from(context.roundCalendarDays(year, month));
    const february = days(2028, 1);
    assert.equal(february[0], null);
    assert.equal(february[1], '2028-02-01');
    assert.equal(february.filter(Boolean).length, 29);
    assert.ok(february.includes('2028-02-29'));
    assert.equal(days(2026, 1).filter(Boolean).length, 28);
    assert.equal(days(2026, 10)[6], '2026-11-01');
    assert.equal(days(2026, 11).filter(Boolean).at(-1), '2026-12-31');
    assert.equal(context.roundDateValue(new Date(2026, 5, 1)), '2026-06-01');
    for (let month = 0; month < 12; month++) {
        const values = days(2026, month);
        assert.equal(values.length % 7, 0);
        assert.equal(values.filter(Boolean).length, new Date(2026, month + 1, 0).getDate());
    }
    assert.doesNotMatch(script, /type="date"/);
    assert.match(script, /event\.key === 'Escape'/);
    assert.match(script, /field\('archive'\)\.checked && !parameters\.previous_date/);
});

test('Finestra tornate: stili dedicati, campi condizionali e riepilogo prima della conferma', async () => {
    const script = await readFile(new URL('verification-rounds.js', root), 'utf8');
    const css = await readFile(new URL('verification-rounds.css', root), 'utf8');
    const html = await readFile(new URL('scheda-verifica-rapida.html', root), 'utf8');
    assert.doesNotThrow(() => new vm.Script(script));
    assert.match(html, /href="\/verification-rounds\.css"/);
    assert.match(css, /\.verification-round-dialog \[hidden\]\s*\{\s*display:\s*none !important/);
    assert.match(css, /@media \(max-width: 540px\)/);
    assert.match(script, /aria-labelledby/);
    assert.match(script, /data-preview/);
    assert.match(script, /sourceCount\(\)/);
    assert.match(script, /disabled = saving \|\| !count/);
    assert.match(script, /querySelector\('\[data-selection\]'\)\.hidden = isGroup/);
});

test('Menu Verifiche: negato per default, abilitazione, revoca ed errore', async () => {
    const link = { hidden: false, style: {}, title: '' };
    const callbacks = {};
    let response = { data: false, error: null };
    const window = {
        supabaseClient: { rpc: async name => {
            assert.equal(name, 'can_access_verifiche');
            return response;
        } },
        addEventListener: (name, fn) => { callbacks[name] = fn; }
    };
    const document = {
        querySelector: () => link,
        querySelectorAll: () => [link],
        addEventListener: (name, fn) => { callbacks[name] = fn; }
    };
    const errors = [];
    vm.runInNewContext(accessScript, { window, document, console: { error: (...args) => errors.push(args) }, setInterval: () => {} });
    callbacks.DOMContentLoaded();
    await window.VerificationAccess.refreshMenu();
    assert.equal(link.hidden, true);
    assert.equal(link.style.display, 'none');
    response = { data: true, error: null };
    await window.VerificationAccess.refreshMenu();
    assert.equal(link.hidden, false);
    assert.equal(link.style.display, '');
    response = { data: false, error: null };
    await window.VerificationAccess.refreshMenu();
    assert.equal(link.hidden, true);
    response = { data: true, error: { message: 'rete non disponibile' } };
    await window.VerificationAccess.refreshMenu();
    assert.equal(link.hidden, true, 'Errore non puo mantenere il vecchio accesso');
    assert.equal(link.style.display, 'none');
    assert.ok(errors.length > 0, 'Gli errori non devono essere ignorati');
    await assert.rejects(window.VerificationAccess.allowed(window.supabaseClient));
});

test('Script inline delle pagine modificate: sintassi JavaScript valida', async () => {
    for (const name of [
        'gestione-utenti.html', 'admin-functional.html', 'pannello-utente.html',
        'scheda-verifica-rapida.html', 'calendario-admin.html', 'orari-dipendente.html'
    ]) {
        const html = await readFile(new URL(name, root), 'utf8');
        for (const match of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
            if (/\bsrc\s*=|\btype\s*=\s*["'](?:module|application\/)/i.test(match[1])) continue;
            assert.doesNotThrow(() => new vm.Script(match[2], { filename: name }));
        }
    }
});

test('Ingresso diretto: controllo abilitazione precedente al caricamento dati', async () => {
    const html = await readFile(new URL('scheda-verifica-rapida.html', root), 'utf8');
    const start = html.slice(html.indexOf('// -- Init'));
    assert.match(start, /if \(!await checkVerificheAccess\(\)\) return;/);
    assert.ok(start.indexOf('await checkVerificheAccess()') < start.indexOf('await caricaScheda()'));
    for (const name of ['admin-functional.html', 'pannello-utente.html']) {
        const page = await readFile(new URL(name, root), 'utf8');
        assert.match(page, /data-verifiche-link hidden style="display:none"/);
    }
});

test('Gestione utenti: onchange globale, caricamento, assegnazione e ripristino su errore', async () => {
    const html = await readFile(new URL('gestione-utenti.html', root), 'utf8');
    const script = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
        .find(match => match[2].includes('let currentEditingUserId'))[2];
    const elements = new Map();
    const element = id => {
        if (!elements.has(id)) {
            const classes = new Set();
            elements.set(id, { value: '', checked: false, disabled: false, textContent: '',
                classList: { add: name => classes.add(name), remove: name => classes.delete(name), contains: name => classes.has(name) },
                addEventListener() {} });
        }
        return elements.get(id);
    };
    let enabled = false;
    let failure = false;
    const grants = [];
    const alerts = [];
    const user = { id: 'employee-id', nome: 'Marco', cognome: 'Rossi', email: 'nobody@example.invalid', ruolo: 'dipendente', stato: 'attivo' };
    const context = vm.createContext({
        document: { getElementById: element, addEventListener() {} },
        lucide: { createIcons() {} }, console: { error() {} },
        showAlert: (...args) => alerts.push(args),
        window: {
            dataManager: { getUtenti: async () => [user] },
            supabaseClient: {
                rpc: async (name, payload) => {
                    if (name === 'can_manage_verifiche_access') return { data: true, error: null };
                    assert.equal(name, 'set_verifiche_access');
                    grants.push(payload);
                    if (!failure) enabled = payload.access_enabled;
                    return { error: failure ? new Error('Accesso negato') : null };
                },
                from: table => {
                    assert.equal(table, 'verifiche_access');
                    return { select: () => ({ eq: (_key, id) => {
                        assert.equal(id, user.id);
                        return { maybeSingle: async () => ({ data: { enabled }, error: null }) };
                    } }) };
                }
            }
        }
    });
    vm.runInContext(script, context);
    assert.equal(typeof context.saveVerificheAccess, 'function', 'Handler onchange deve essere globale, non annidato in editUser');
    await context.editUser(user.id);
    const checkbox = element('verificheEnabled');
    assert.equal(checkbox.checked, false);
    assert.equal(checkbox.disabled, false);
    assert.equal(element('verificheAccessSection').classList.contains('hidden'), false);
    checkbox.checked = true;
    await vm.runInContext("saveVerificheAccess(document.getElementById('verificheEnabled'))", context);
    assert.equal(enabled, true);
    assert.equal(grants[0].target_user_id, user.id);
    assert.match(element('verificheAccessStatus').textContent, /abilitato su web e Android/);
    failure = true;
    checkbox.checked = false;
    await context.saveVerificheAccess(checkbox);
    assert.equal(enabled, true, 'Errore non deve fingere una revoca riuscita');
    assert.equal(checkbox.checked, true, 'Ripristino del precedente stato confermato');
    assert.equal(checkbox.disabled, false);
    assert.equal(alerts.length, 1);
});

test('Compatibilita gestione account: anche il dataManager usa l’API server', async () => {
    const source = await readFile(new URL('data-migration.js', root), 'utf8');
    const calls = [];
    const user = { id: 'existing-id', nome: 'Marco' };
    const window = {
        AdminUsersAPI: {
            create: async value => { calls.push('create'); return { user: value }; },
            update: async () => { calls.push('update'); return { success: true }; }
        },
        UsersAPI: { getById: async id => { assert.equal(id, user.id); return user; } }
    };
    vm.runInNewContext(source, { window, console });
    assert.equal(await window.dataManager.saveUtente(user), user);
    const newUser = { nome: 'Nuovo' };
    assert.equal(await window.dataManager.saveUtente(newUser), newUser);
    assert.deepEqual(calls, ['update', 'create']);
});

test('API utenti: un gestore sospeso non puo riattivarsi per concedere accessi', async () => {
    const source = (await readFile(new URL('Api/admin-users.js', root), 'utf8'))
        .replace(/^import .*;\r?$/gm, '').replace('export default async function handler', 'async function handler');
    for (const [role, state, expected] of [['tecnico', 'sospeso', 403], ['titolare', 'inattivo', 403],
        ['dipendente', 'attivo', 403], ['tecnico', 'attivo', 200], ['titolare', 'attivo', 200], ['segreteria', 'attivo', 200]]) {
        let updates = 0;
        const admin = {
            auth: { getUser: async () => ({ data: { user: { id: 'auth-id' } }, error: null }) },
            from: table => {
                assert.equal(table, 'users');
                return {
                    select: columns => {
                        assert.match(columns, /stato/);
                        return { eq: () => ({ maybeSingle: async () => ({ data: { id: 'profile-id', ruolo: role, stato: state }, error: null }) }) };
                    },
                    update: () => { updates++; return { eq: async () => ({ data: null, error: null }) }; }
                };
            }
        };
        const context = vm.createContext({
            crypto: {}, console: { error() {} },
            process: { env: { SUPABASE_SECRET_KEY: 'test-only-server-key' } },
            createClient: () => admin
        });
        vm.runInContext(source, context);
        const response = { code: 0, setHeader() {}, status(code) { this.code = code; return this; }, json(value) { this.value = value; return this; } };
        await context.handler({
            method: 'POST', headers: { authorization: 'Bearer test-only-token' },
            body: { action: 'update', id: 'profile-id', user: { nome: 'Marco', cognome: 'Rossi', email: 'nobody@example.invalid', ruolo: role, stato: 'attivo' } }
        }, response);
        assert.equal(response.code, expected, `${role}/${state}`);
        assert.equal(updates, expected === 200 ? 1 : 0);
    }
});

test('API utenti: list dipendenti restituisce dati solo ai gestori attivi', async () => {
    const source = (await readFile(new URL('Api/admin-users.js', root), 'utf8'))
        .replace(/^import .*;\r?$/gm, '').replace('export default async function handler', 'async function handler');
    const users = [{ id: 'employee-id', nome: 'Ada', cognome: 'Rossi', ruolo: 'dipendente', stato: 'attivo' }];
    for (const [role, state, expected] of [['tecnico', 'attivo', 200], ['dipendente', 'attivo', 403], ['tecnico', 'sospeso', 403]]) {
        let listQueryCount = 0;
        const admin = {
            auth: { getUser: async () => ({ data: { user: { id: 'auth-id' } }, error: null }) },
            from: table => {
                assert.equal(table, 'users');
                return {
                    select: columns => {
                        if (columns === 'id,ruolo,stato') {
                            return { eq: () => ({ maybeSingle: async () => ({
                                data: { id: 'profile-id', ruolo: role, stato: state }, error: null
                            }) }) };
                        }
                        assert.equal(columns, 'id,nome,cognome,ruolo,stato');
                        listQueryCount++;
                        const query = {
                            order() { return this; },
                            then(resolve, reject) {
                                return Promise.resolve({ data: users, error: null }).then(resolve, reject);
                            }
                        };
                        return query;
                    }
                };
            }
        };
        const context = vm.createContext({
            crypto: {}, console: { error() {} },
            process: { env: { SUPABASE_SECRET_KEY: 'test-only-server-key' } },
            createClient: () => admin
        });
        vm.runInContext(source, context);
        const response = { code: 0, setHeader() {}, status(code) { this.code = code; return this; }, json(value) { this.value = value; return this; } };
        await context.handler({
            method: 'POST', headers: { authorization: 'Bearer test-token' }, body: { action: 'list' }
        }, response);
        assert.equal(response.code, expected, `${role}/${state}`);
        assert.equal(listQueryCount, expected === 200 ? 1 : 0);
        if (expected === 200) assert.deepEqual(response.value.users, users);
    }
});
