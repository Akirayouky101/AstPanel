import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import '../attendance-utils.js';

const source = await readFile(new URL('../api/admin-app.js', import.meta.url), 'utf8');
const profile = { id: 'admin', auth_id: 'auth-admin', nome: 'Test', cognome: 'Admin', email: 'admin@example.test', ruolo: 'tecnico', stato: 'attivo', first_login: false };

test('Warehouse helpers bundle only into guarded handler, not standalone serverless entrypoints', async () => {
    const config = JSON.parse(await readFile(new URL('../vercel.json', import.meta.url), 'utf8'));
    assert.deepEqual(config.builds.filter(build => build.use === '@vercel/node').map(build => build.src),
        ['api/manifest.js', 'api/admin-users.js', 'api/admin-app.js']);
    const denial = config.routes[0];
    assert.equal(denial.status, 404);
    for (const module of ['orders', 'products', 'kits']) {
        assert.match(`/api/admin-warehouse-${module}.js`, new RegExp(`^${denial.src}$`));
    }
});

async function fixture() {
    const state = { profile: { ...profile }, enabled: false, writes: [], reads: [], rpc: [], users: [profile], databaseError: null, warehouseError: null };
    const backend = {
        ADMIN_ROLES: new Set(['admin', 'amministratore', 'titolare', 'segreteria', 'tecnico']),
        warehouseFailure: () => state.warehouseError,
        authenticate: async request => {
            if (request.headers.authorization !== 'Bearer valid') throw Object.assign(new Error('Sessione non valida'), { status: 401 });
            return { id: 'auth-admin' };
        },
        getProfile: async () => state.profile,
        sendError: (res, status, message, code) => res.status(status).json({ error: message, ...(code ? { code } : {}) }),
        unwrap: result => { if (result.error) throw result.error; return result.data; },
        createUser: async input => { state.writes.push(['create', input]); return { user: { ...input, id: 'new' }, temporaryPassword: 'Temporary!123' }; },
        updateUser: async (id, input) => { state.writes.push(['update', id, input]); return { success: true }; },
        deleteUser: async id => { state.writes.push(['delete', id]); return { success: true }; },
        changeOwnPassword: async (_, __, password) => { state.writes.push(['password', password]); return { success: true }; },
        supabaseAdmin: {
            from(table) {
                state.reads.push(table);
                let target;
                let single = false;
                let offset = 0;
                let end = Infinity;
                const query = {
                    select() { return this; },
                    upsert(data) { state.writes.push(['upsert', table, data]); return Promise.resolve({ data: null, error: state.databaseError }); },
                    order() { return this; },
                    range(start, last) { offset = start; end = last; return this; },
                    eq(_, value) { target = value; return this; },
                    maybeSingle() { single = true; return this; },
                    single() { single = true; return this; },
                    then(resolve, reject) {
                        const rows = table === 'verifiche_access' ? { enabled: true } : table === 'admin_app_access'
                            ? (single ? { enabled: state.enabled } : [{ user_id: 'admin', enabled: state.enabled }])
                            : (single ? state.users.find(user => user.id === target) : state.users);
                        return Promise.resolve({ data: single ? rows : rows.slice(offset, end + 1), error: state.databaseError }).then(resolve, reject);
                    }
                };
                return query;
            }
        },
        createClient: () => ({
            rpc: async (name, args) => { state.rpc.push([name, args]); return { data: true }; },
            from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: { enabled: true } }) }) }) })
        })
    };
    const key = `__adminAppFixture${crypto.randomUUID().replaceAll('-', '')}`;
    globalThis[key] = backend;
    const executable = source
        .replace(/import \{ (\w+) \} from '\.\/admin-warehouse-[^']+\.js';/g, 'const $1 = async (_, profile, context) => { if (warehouseFailure()) throw warehouseFailure(); return { module: "$1", actor: profile.id, contextReady: !!context.supabaseAdmin && !!context.readAll && !!context.validId }; };')
        .replace("import { createClient } from '@supabase/supabase-js';", '')
        .replace("import '../attendance-utils.js';", '')
        .replace(/import \{\s*authenticate,[\s\S]*?\} from '\.\/admin-users\.js';/, `const { ${Object.keys(backend).join(',')} } = globalThis.${key};`);
    const { default: handler } = await import(`data:text/javascript;base64,${Buffer.from(executable).toString('base64')}`);
    delete globalThis[key];
    return {
        state,
        async request(body = {}, token = 'Bearer valid', method = 'POST') {
            const response = {
                statusCode: 200, headers: {},
                setHeader(key, value) { this.headers[key] = value; },
                status(status) { this.statusCode = status; return this; },
                json(body) { this.body = body; return this; }
            };
            await handler({ headers: { authorization: token }, body, method }, response);
            assert.equal(response.headers['Cache-Control'], 'no-store');
            return response;
        }
    };
}

test('API amministratori: flag obbligatorio su sessione, letture e scritture', async () => {
    const { state, request } = await fixture();
    assert.equal((await request({ action: 'session' }, '')).statusCode, 401);
    for (const action of ['session', 'users-list', 'users-create', 'users-update', 'users-delete', 'set-app-access', 'change-own-password', 'verification-access', 'set-verification-access',
        'clients-list', 'clients-create', 'clients-update', 'clients-delete', 'suppliers-list',
        'suppliers-create', 'suppliers-update', 'suppliers-delete', 'supplier-products', 'reservations-list', 'reservations-release',
        'products-load', 'products-save', 'orders-load', 'orders-save', 'orders-email', 'orders-receive', 'orders-delete', 'kits-load', 'kits-save', 'kits-pick']) {
        const response = await request({ action, id: 'other', user: {}, enabled: true });
        assert.equal(response.statusCode, 403, action);
        assert.equal(response.body.code, 'ADMIN_APP_ACCESS_DENIED');
    }
    assert.deepEqual(state.writes, []);
    assert.deepEqual(state.rpc, []);
    assert.equal(state.reads.includes('users'), false, 'Non legge dati altrui prima del consenso');
    assert.equal(state.reads.includes('impegni_magazzino'), false, 'Non legge impegni prima del consenso');
});

test('API amministratori: il flag concede tutte le funzioni indipendentemente dal ruolo, ma non dallo stato', async () => {
    const { state, request } = await fixture();
    state.enabled = true;
    for (const role of ['dipendente', 'esterno', 'unknown']) {
        state.profile.ruolo = role;
        state.users[0] = { ...state.profile };
        assert.equal((await request({ action: 'session' })).statusCode, 200);
        assert.equal((await request({ action: 'users-list' })).statusCode, 200);
        assert.equal((await request({ action: 'reservations-list' })).statusCode, 200);
        assert.equal((await request({ action: 'set-app-access', id: 'other', enabled: true })).statusCode, 200);
        assert.equal((await request({ action: 'verification-access', id: 'admin' })).body.canManage, true);
        assert.equal((await request({ action: 'set-verification-access', id: 'admin', enabled: true })).statusCode, role === 'esterno' ? 400 : 200);
    }
    state.profile.ruolo = 'tecnico';
    state.profile.stato = 'sospeso';
    assert.equal((await request({ action: 'users-list' })).statusCode, 403);
    state.profile = null;
    assert.equal((await request({ action: 'session' })).statusCode, 403);
});

test('API amministratori: sessione, utenti, abilitazioni e revoca con lo stesso token', async () => {
    const { state, request } = await fixture();
    state.enabled = true;
    assert.deepEqual((await request({ action: 'session' })).body.profile, profile);
    const listed = await request({ action: 'users-list' });
    assert.equal(listed.body.users[0].admin_app_enabled, true);
    const created = await request({ action: 'users-create', user: { nome: 'Nuovo' } });
    assert.equal(created.statusCode, 201);
    assert.equal(created.body.temporaryPassword, 'Temporary!123');
    assert.equal((await request({ action: 'users-update', id: 'admin', user: profile })).statusCode, 200);
    assert.equal((await request({ action: 'users-update', id: 'admin', user: { ...profile, email: 'other@example.test' } })).statusCode, 200);
    assert.equal((await request({ action: 'users-delete', id: 'admin' })).statusCode, 400);
    assert.equal((await request({ action: 'users-delete', id: 'other' })).statusCode, 200);
    assert.equal((await request({ action: 'set-app-access', id: 'other', enabled: true })).statusCode, 200);
    assert.equal(state.rpc.at(-1)[0], 'set_admin_app_access');
    assert.deepEqual((await request({ action: 'verification-access', id: 'other' })).body, { canManage: true, enabled: true });
    assert.equal((await request({ action: 'set-verification-access', id: 'admin', enabled: true })).statusCode, 200);
    assert.equal(state.writes.at(-1)[1], 'verifiche_access');
    assert.equal(state.writes.at(-1)[2].updated_by, 'admin');
    assert.equal((await request({ action: 'set-verification-access', id: 'missing', enabled: true })).statusCode, 400);
    state.enabled = false;
    const writes = state.writes.length;
    assert.equal((await request({ action: 'users-delete', id: 'other' })).statusCode, 403);
    assert.equal(state.writes.length, writes);
});

test('API amministratori: primo accesso, errori DB e input non validi non danno successo', async () => {
    const { state, request } = await fixture();
    state.enabled = true;
    state.profile.first_login = true;
    assert.equal((await request({ action: 'session' })).statusCode, 200);
    assert.equal((await request({ action: 'users-list' })).body.code, 'PASSWORD_CHANGE_REQUIRED');
    assert.equal((await request({ action: 'clients-list' })).body.code, 'PASSWORD_CHANGE_REQUIRED');
    assert.equal((await request({ action: 'suppliers-create', record: {} })).body.code, 'PASSWORD_CHANGE_REQUIRED');
    assert.equal((await request({ action: 'reservations-list' })).body.code, 'PASSWORD_CHANGE_REQUIRED');
    assert.equal((await request({ action: 'reservations-release', id: 'other' })).body.code, 'PASSWORD_CHANGE_REQUIRED');
    for (const action of ['products-load', 'products-save', 'orders-load', 'orders-save', 'orders-email', 'kits-load', 'kits-save']) {
        assert.equal((await request({ action })).body.code, 'PASSWORD_CHANGE_REQUIRED');
    }
    assert.equal((await request({ action: 'change-own-password', password: 'Password!123' })).statusCode, 200);
    state.profile.first_login = false;
    assert.equal((await request({ action: 'set-app-access', id: 'other', enabled: 'true' })).statusCode, 400);
    assert.equal((await request({ action: 'unknown' })).statusCode, 400);
    assert.equal((await request({}, 'Bearer valid', 'GET')).statusCode, 405);
    state.databaseError = new Error('Database non raggiungibile');
    assert.equal((await request({ action: 'users-list' })).statusCode, 500);
});

test('Warehouse module routing shares the access gate and supplies the trusted actor and helpers', async () => {
    const { state, request } = await fixture();
    state.enabled = true;
    state.profile.ruolo = 'dipendente';
    for (const [prefix, module] of [['products', 'productAction'], ['orders', 'orderAction'], ['kits', 'kitAction']]) {
        const result = await request({ action: `${prefix}-load`, actor: 'forged' });
        assert.equal(result.statusCode, 200);
        assert.deepEqual(result.body, { module, actor: profile.id, contextReady: true });
    }
    assert.equal((await request({ action: 123 })).statusCode, 400);
});

test('Warehouse transaction conflicts are explicit and a grant revoked during RPC blocks the app', async () => {
    const { state, request } = await fixture();
    state.enabled = true;
    state.warehouseError = Object.assign(new Error('deadlock detected'), { code: '40P01' });
    const concurrent = await request({ action: 'orders-save' });
    assert.equal(concurrent.statusCode, 409);
    assert.match(concurrent.body.error, /senza modifiche/);
    state.warehouseError = Object.assign(new Error('Revocato durante la transazione'), { code: '42501' });
    const revoked = await request({ action: 'kits-save' });
    assert.equal(revoked.statusCode, 403);
    assert.equal(revoked.body.code, 'ADMIN_APP_ACCESS_DENIED');
});

test('API amministratori: lista completa oltre i limiti di pagina Supabase', async () => {
    const { state, request } = await fixture();
    state.enabled = true;
    state.users = Array.from({ length: 1201 }, (_, index) => ({ ...profile, id: `user-${index}` }));
    const response = await request({ action: 'users-list' });
    assert.equal(response.statusCode, 200);
    assert.equal(response.body.users.length, 1201);
    assert.equal(response.body.users.at(-1).id, 'user-1200');
});
