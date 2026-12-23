import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const source = await readFile(new URL('../Api/admin-users.js', import.meta.url), 'utf8');
const input = { nome: 'Mario', cognome: 'Rossi', email: 'mario@example.test', ruolo: 'tecnico', stato: 'attivo', telefono: '123' };

async function fixture() {
    const state = { profiles: [], auth: new Map(), nextId: 1, failAuthUpdate: false, failAuthDelete: false, failProfileUpdate: false, failProfileDelete: false };
    const db = {
        from() {
            let operation = 'select', values, target, targetColumn, single = false;
            const query = {
                select() { return this; },
                insert(value) { operation = 'insert'; values = value; return this; },
                update(value) { operation = 'update'; values = value; return this; },
                delete() { operation = 'delete'; return this; },
                eq(column, value) { targetColumn = column; target = value; return this; },
                single() { single = true; return this; },
                maybeSingle() { single = true; return this; },
                then(resolve, reject) {
                    if ((operation === 'update' && state.failProfileUpdate) || (operation === 'delete' && state.failProfileDelete)) {
                        return Promise.resolve({ error: new Error('Errore profilo') }).then(resolve, reject);
                    }
                    let rows = state.profiles.filter(row => target == null || row[targetColumn] === target);
                    if (operation === 'insert') {
                        const profile = { id: `profile-${state.nextId++}`, auth_id: null, ...values };
                        state.profiles.push(profile);
                        rows = [profile];
                    }
                    if (operation === 'update') rows.forEach(row => Object.assign(row, values));
                    if (operation === 'delete') state.profiles = state.profiles.filter(row => !rows.includes(row));
                    const data = rows.map(row => ({ ...row }));
                    return Promise.resolve({ data: single ? data[0] ?? null : data, error: null }).then(resolve, reject);
                }
            };
            return query;
        },
        auth: {
            async getUser(token) {
                if (token !== 'valid') return { error: Object.assign(new Error('Invalid JWT'), { status: 403 }) };
                return { data: { user: { id: 'auth-user' } }, error: null };
            },
            admin: {
            async createUser(values) {
                const user = { id: `auth-${state.nextId++}`, ...values };
                state.auth.set(user.id, user);
                return { data: { user }, error: null };
            },
            async updateUserById(id, values) {
                if (state.failAuthUpdate) return { error: new Error('Errore credenziali') };
                const user = state.auth.get(id);
                Object.assign(user, values);
                return { data: { user }, error: null };
            },
            async deleteUser(id) {
                if (state.failAuthDelete) return { error: new Error('Errore rimozione credenziali') };
                state.auth.delete(id);
                return { data: {}, error: null };
            }
        } }
    };
    const key = `__usersFixture${crypto.randomUUID().replaceAll('-', '')}`;
    globalThis[key] = db;
    const executable = source.replace("import { createClient } from '@supabase/supabase-js';", `const createClient = () => globalThis.${key};`)
        .replace('const SUPABASE_ADMIN_KEY = process.env.SUPABASE_SECRET_KEY;', "const SUPABASE_ADMIN_KEY = 'fixture';");
    const api = await import(`data:text/javascript;base64,${Buffer.from(executable).toString('base64')}`);
    delete globalThis[key];
    return { state, api };
}

test('Gestione utenti condivisa: creazione, email/password sincronizzate e conversioni esterno', async () => {
    const { state, api } = await fixture();
    const created = await api.createUser(input);
    assert.ok(created.temporaryPassword.length >= 12);
    assert.equal(state.profiles.length, 1);
    const profile = state.profiles[0];
    assert.equal(state.auth.get(profile.auth_id).email, input.email);
    await api.updateUser(profile.id, { ...input, email: 'new@example.test', password: 'NewPassword!123' });
    assert.equal(profile.email, 'new@example.test');
    assert.equal(state.auth.get(profile.auth_id).email, profile.email);
    assert.equal(state.auth.get(profile.auth_id).password, 'NewPassword!123');
    await api.updateUser(profile.id, { ...input, ruolo: 'esterno', email: '' });
    assert.equal(profile.auth_id, null);
    assert.equal(state.auth.size, 0);
    assert.match(profile.email, /@nologin\.local$/);
    assert.equal(profile.first_login, false);
    const converted = await api.updateUser(profile.id, input);
    assert.ok(converted.temporaryPassword);
    assert.equal(profile.first_login, true);
    assert.equal(state.auth.get(profile.auth_id).password, converted.temporaryPassword);
    const external = await api.createUser({ ...input, ruolo: 'esterno', email: '' });
    assert.equal(external.temporaryPassword, undefined);
    assert.equal(state.auth.size, 1, 'Gli esterni non ricevono credenziali');
    await api.deleteUser(profile.id);
    assert.equal(state.auth.size, 0);
});

test('Gestione utenti condivisa: validazione avviene prima delle scritture', async () => {
    const { state, api } = await fixture();
    const created = await api.createUser(input);
    const before = structuredClone(state.profiles);
    await assert.rejects(api.updateUser(created.user.id, { ...input, password: 'short' }), /almeno 8/);
    await assert.rejects(api.updateUser(created.user.id, { ...input, email: 'invalid' }), /Email non valida/);
    await assert.rejects(api.updateUser(created.user.id, { ...input, stato: 'unknown' }), /Stato non valido/);
    assert.deepEqual(state.profiles, before);
});

test('Gestione utenti condivisa: errore Auth ripristina il profilo e resta visibile', async () => {
    const { state, api } = await fixture();
    const created = await api.createUser(input);
    const before = structuredClone(state.profiles);
    state.failAuthUpdate = true;
    await assert.rejects(api.updateUser(created.user.id, { ...input, nome: 'Cambiato', email: 'new@example.test' }), /Errore credenziali/);
    assert.deepEqual(state.profiles, before);
    state.failAuthDelete = true;
    await assert.rejects(api.updateUser(created.user.id, { ...input, ruolo: 'esterno' }), /rimozione credenziali/);
    assert.deepEqual(state.profiles, before);
});

test('Gestione utenti condivisa: credenziali appena create rimosse se il profilo non si salva', async () => {
    const { state, api } = await fixture();
    state.failProfileUpdate = true;
    await assert.rejects(api.createUser(input), /Errore profilo/);
    assert.equal(state.profiles.length, 0);
    assert.equal(state.auth.size, 0);
    state.failProfileUpdate = false;
    const external = await api.createUser({ ...input, ruolo: 'esterno', email: '' });
    state.failProfileUpdate = true;
    await assert.rejects(api.updateUser(external.user.id, input), /Errore profilo/);
    assert.equal(state.auth.size, 0);
    assert.equal(state.profiles[0].ruolo, 'esterno');
});

test('Gestione utenti condivisa: mancata rimozione Auth non viene dichiarata un successo', async () => {
    const { state, api } = await fixture();
    const created = await api.createUser(input);
    state.failAuthDelete = true;
    await assert.rejects(api.deleteUser(created.user.id), /Profilo eliminato.*credenziali/);
});

test('Gestione utenti condivisa: JWT mancante o non valido produce sempre 401', async () => {
    const { api } = await fixture();
    await assert.rejects(api.authenticate({ headers: {} }), error => error.status === 401);
    await assert.rejects(api.authenticate({ headers: { authorization: 'Bearer invalid' } }), error => error.status === 401);
    assert.deepEqual(await api.authenticate({ headers: { authorization: 'Bearer valid' } }), { id: 'auth-user' });
});

test('creazione rapida crea solo profili per amministratori attivi', async () => {
    const { state, api } = await fixture();
    const respond = () => ({
        setHeader() {},
        status(code) { this.code = code; return this; },
        json(body) { this.body = body; return this; }
    });
    const request = { method: 'POST', headers: { authorization: 'Bearer valid' }, body: {
        action: 'create-profile-only', user: { nome: 'Mario', cognome: 'Rossi', ruolo: 'dipendente',
            email: 'mario@example.test', auth_id: 'untrusted', first_login: false }
    } };
    state.profiles.push({ id: 'actor', auth_id: 'auth-user', ruolo: 'dipendente', stato: 'attivo' });
    let response = respond();
    await api.default(request, response);
    assert.equal(response.code, 403);
    assert.equal(state.profiles.length, 1);
    state.profiles[0].ruolo = 'tecnico';
    response = respond();
    await api.default(request, response);
    assert.equal(response.code, 201);
    assert.equal(state.profiles[1].auth_id, null);
    assert.equal(response.body.user.email, 'mario@example.test');
    assert.equal(state.auth.size, 0);
    assert.equal(state.profiles[1].first_login, undefined);
    response = respond();
    request.body.user.ruolo = 'admin';
    await api.default(request, response);
    assert.equal(response.code, 400);
    request.body.user.ruolo = 'dipendente';
    request.body.user.email = '';
    response = respond();
    await api.default(request, response);
    assert.equal(response.code, 400);
    request.body.user.email = 'non-valida';
    response = respond();
    await api.default(request, response);
    assert.equal(response.code, 400);
    assert.equal(state.profiles.length, 2);
});

test('creazione rapida nelle lavorazioni usa il server e impedisce il doppio invio', async () => {
    const html = await readFile(new URL('../gestione-lavorazioni.html', import.meta.url), 'utf8');
    const start = html.indexOf('        async function saveNewDipendente()');
    const end = html.indexOf('        async function openClientPicker()', start);
    assert.ok(start >= 0 && end > start);
    const fields = Object.fromEntries(Object.entries({
        newDipNome: 'Mario', newDipCognome: 'Rossi', newDipEmail: 'mario@example.test', newDipTelefono: '', newDipRuolo: 'dipendente'
    }).map(([key, value]) => [key, { value }]));
    fields.newDipSaveButton = { disabled: false };
    fields.newDipForm = { classList: { add() {} } };
    const calls = [], notices = [];
    let finish;
    const ctx = vm.createContext({
        window: { AdminUsersAPI: { createProfileOnly(user) {
            calls.push(user);
            return new Promise(resolve => { finish = resolve; });
        } } },
        document: { getElementById: id => fields[id] },
        showNotification: message => notices.push(message),
        selectWizardDip() {}, _wizardDipAllUsers: []
    });
    vm.runInContext(html.slice(start, end), ctx);
    const first = ctx.saveNewDipendente();
    await ctx.saveNewDipendente();
    assert.equal(calls.length, 1);
    assert.equal(calls[0].email, 'mario@example.test');
    finish({ user: { id: 'profile-1' } });
    await first;
    assert.equal(fields.newDipSaveButton.disabled, false);
    assert.match(notices[0], /senza accesso/);
});
