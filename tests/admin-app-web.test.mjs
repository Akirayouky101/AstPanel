import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
import test from 'node:test';

const html = await readFile(new URL('../gestione-utenti.html', import.meta.url), 'utf8');
const functions = html.match(/        async function loadAdminAppAccess\(user\) \{[\s\S]*?(?=        async function deleteUser)/)?.[0];
assert.ok(functions);

function fixture() {
    const elements = new Map();
    const element = id => {
        if (!elements.has(id)) {
            const classes = new Set(['hidden']);
            elements.set(id, {
                checked: false, disabled: true, textContent: '', dataset: {},
                classList: { add: value => classes.add(value), remove: value => classes.delete(value), contains: value => classes.has(value) }
            });
        }
        return elements.get(id);
    };
    const state = { allowed: true, grant: false, failure: null, saves: [], alerts: [] };
    const context = vm.createContext({
        document: { getElementById: element },
        currentEditingUserId: 'target',
        console: { error() {} },
        showAlert: (...args) => state.alerts.push(args),
        window: { supabaseClient: {
            async rpc(name, args) {
                if (state.failure) return { error: state.failure };
                if (name === 'set_admin_app_access') {
                    state.grant = args.access_enabled;
                    state.saves.push(args);
                    return { error: null };
                }
                return { data: state.allowed, error: null };
            },
            from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: { enabled: state.grant } }) }) }) })
        } }
    });
    vm.runInContext(functions, context);
    return { state, context, element };
}

test('Flag web App amministratori: lettura, consenso e revoca immediata', async () => {
    const { state, context, element } = fixture();
    const user = { id: 'target', ruolo: 'tecnico', stato: 'attivo' };
    await context.loadAdminAppAccess(user);
    const checkbox = element('adminAppEnabled');
    assert.equal(element('adminAppAccessSection').classList.contains('hidden'), false);
    assert.equal(checkbox.checked, false);
    assert.equal(checkbox.disabled, false);
    checkbox.checked = true;
    await context.saveAdminAppAccess(checkbox);
    assert.equal(state.grant, true);
    assert.match(element('adminAppAccessStatus').textContent, /abilitata/);
    checkbox.checked = false;
    await context.saveAdminAppAccess(checkbox);
    assert.equal(state.grant, false);
    assert.equal(state.saves.length, 2);
    assert.match(element('adminAppAccessStatus').textContent, /sessioni/);
});

test('Flag web App amministratori: errori espliciti con rollback del checkbox', async () => {
    const { state, context, element } = fixture();
    await context.loadAdminAppAccess({ id: 'target', ruolo: 'tecnico', stato: 'attivo' });
    state.failure = new Error('Database non disponibile');
    const checkbox = element('adminAppEnabled');
    checkbox.checked = true;
    await context.saveAdminAppAccess(checkbox);
    assert.equal(checkbox.checked, false);
    assert.equal(checkbox.disabled, false);
    assert.match(element('adminAppAccessStatus').textContent, /Errore.*Database/);
    assert.equal(state.alerts.length, 1);
    await context.loadAdminAppAccess({ id: 'target', ruolo: 'tecnico', stato: 'attivo' });
    assert.equal(checkbox.disabled, true);
    assert.match(element('adminAppAccessStatus').textContent, /non disponibile/);
});

test('Flag web App amministratori: permessi e idoneita dei profili salvati', async () => {
    const { state, context, element } = fixture();
    state.allowed = false;
    await context.loadAdminAppAccess({ id: 'target', ruolo: 'tecnico', stato: 'attivo' });
    assert.equal(element('adminAppAccessSection').classList.contains('hidden'), true);
    state.allowed = true;
    await context.loadAdminAppAccess({ id: 'target', ruolo: 'dipendente', stato: 'attivo' });
    assert.equal(element('adminAppEnabled').disabled, false);
    await context.loadAdminAppAccess({ id: 'target', ruolo: 'esterno', stato: 'attivo' });
    assert.equal(element('adminAppEnabled').disabled, true);
    state.grant = true;
    await context.loadAdminAppAccess({ id: 'target', ruolo: 'tecnico', stato: 'sospeso' });
    assert.equal(element('adminAppEnabled').disabled, false, 'Una precedente abilitazione puo essere revocata');
    assert.equal(element('adminAppEnabled').checked, true);
});
