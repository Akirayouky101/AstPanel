import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';
import vm from 'node:vm';

const source = await readFile(new URL('../supabase/functions/dynamic-responder/index.ts', import.meta.url), 'utf8');
const javascript = stripTypeScriptTypes(source.replace(/^import .*;\r?$/gm, ''));

function setup(allowed, rpcError = null) {
    let handler;
    let emails = 0;
    const permissionCalls = [];
    const context = {
        Request, Response, Headers,
        console: { log() {}, error() {} },
        Deno: {
            env: { get: key => key === 'SUPABASE_PUBLISHABLE_KEYS' ? undefined : key === 'SUPABASE_URL' ? 'https://example.invalid' : 'synthetic-test-key' },
            serve: fn => { handler = fn; }
        },
        createClient: (_url, _key, config) => ({
            auth: { getUser: async token => ({
                data: { user: token === 'valid-test-token' ? { id: 'test-user' } : null },
                error: token === 'valid-test-token' ? null : new Error('invalid token')
            }) },
            rpc: async name => {
                assert.equal(name, 'can_access_verifiche');
                permissionCalls.push(config.global.headers.Authorization);
                return { data: allowed, error: rpcError };
            }
        }),
        fetch: async (url, options) => {
            assert.equal(url, 'https://api.resend.com/emails');
            assert.equal(JSON.parse(options.body).to[0], 'nobody@example.invalid');
            emails++;
            return new Response(JSON.stringify({ id: 'synthetic-mail-id' }), { status: 200 });
        }
    };
    vm.runInNewContext(javascript, context);
    return { call: token => handler(new Request('https://example.invalid/functions/v1/dynamic-responder', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
        body: JSON.stringify({ tipo: 'verifica', to: 'nobody@example.invalid', schede: [{ luogo: 'Test', quadro: 'Q1' }], nSchede: 1 })
    })), get emails() { return emails; }, permissionCalls };
}

test('Email Verifiche: JWT obbligatorio, nessun invio anonimo', async () => {
    const endpoint = setup(true);
    assert.equal((await endpoint.call(null)).status, 401);
    assert.equal((await endpoint.call('invalid-token')).status, 401);
    assert.equal(endpoint.emails, 0);
});

test('Email Verifiche: autorizzazione e revoca controllate prima di Resend', async () => {
    for (const [allowed, error] of [[false, null], [null, new Error('database unavailable')]]) {
        const endpoint = setup(allowed, error);
        assert.equal((await endpoint.call('valid-test-token')).status, 403);
        assert.equal(endpoint.emails, 0);
        assert.deepEqual(endpoint.permissionCalls, ['Bearer valid-test-token']);
    }
    const endpoint = setup(true);
    const result = await endpoint.call('valid-test-token');
    assert.equal(result.status, 200);
    assert.equal((await result.json()).success, true);
    assert.equal(endpoint.emails, 1);
});
