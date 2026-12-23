import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const source = await readFile(new URL('../Api/admin-app.js', import.meta.url), 'utf8');

async function fixture() {
  const queries = [];
  const state = { enabled: true, firstLogin: false };
  const backend = {
    authenticate: async () => ({ id: 'auth-synthetic' }),
    getProfile: async () => ({ id: 'synthetic', nome: 'Test', cognome: 'Admin', ruolo: 'dipendente', stato: 'attivo', first_login: state.firstLogin }),
    unwrap: ({ data, error }) => { if (error) throw error; return data; },
    sendError: (response, status, message, code) => response.status(status).json({ error: message, code }),
    supabaseAdmin: {
      from(table) {
        let single = false;
        const query = {
          select(columns) { queries.push({ table, columns }); return this; },
          order(column) {
            assert.match(column, /^[a-z_][a-z_0-9]+$/i, 'Root readAll must receive an array of complete column names');
            return this;
          },
          range(start, end) { assert.equal(end - start + 1, 500); return this; },
          eq() { return this; }, neq() { return this; }, in() { return this; }, is() { return this; },
          not() { return this; }, gt() { return this; }, gte() { return this; }, lte() { return this; },
          limit() { return this; }, maybeSingle() { single = true; return this; }, single() { single = true; return this; },
          then(resolve, reject) {
            return Promise.resolve({ data: table === 'admin_app_access' ? { enabled: state.enabled } : single ? null : [], count: 0, error: null }).then(resolve, reject);
          }
        };
        return query;
      }
    }
  };
  const key = `__warehouseRouting${crypto.randomUUID().replaceAll('-', '')}`;
  globalThis[key] = backend;
  const executable = source.replace("import { createClient } from '@supabase/supabase-js';", '')
    .replace(/import \{\s*authenticate,[\s\S]*?\} from '\.\/admin-users\.js';/, `const { ${Object.keys(backend).join(',')} } = globalThis.${key};`)
    .replace(/from '(\.\/admin-warehouse-[^']+\.js)'/g, (_match, path) => `from '${new URL(`../Api/${path.slice(2)}`, import.meta.url).href}'`);
  const { default: handler } = await import(`data:text/javascript;base64,${Buffer.from(executable).toString('base64')}`);
  delete globalThis[key];
  return {
    state, queries,
    async request(action) {
      const response = { statusCode: 0, setHeader() {}, status(status) { this.statusCode = status; return this; },
        json(body) { this.body = body; return this; } };
      await handler({ method: 'POST', headers: { authorization: 'Bearer synthetic' }, body: { action } }, response);
      return response;
    }
  };
}

for (const module of ['orders', 'products', 'kits']) {
  test(`Actual ${module} load integrates with guarded handler and paginated shared context`, async () => {
    const { state, queries, request } = await fixture();
    const result = await request(`${module}-load`);
    assert.equal(result.statusCode, 200, result.body?.error);
    assert.ok(result.body && typeof result.body === 'object');
    assert.ok(queries.length > 1, 'Module queries run only after the access grant query');
    const count = queries.length;
    state.enabled = false;
    assert.equal((await request(`${module}-load`)).body.code, 'ADMIN_APP_ACCESS_DENIED');
    assert.equal(queries.length, count + 1, 'Revoked request must not execute module queries');
    state.enabled = true;
    state.firstLogin = true;
    assert.equal((await request(`${module}-load`)).body.code, 'PASSWORD_CHANGE_REQUIRED');
  });
}
