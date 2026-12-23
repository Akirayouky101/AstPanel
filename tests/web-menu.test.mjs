import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import vm from 'node:vm';

const root = process.env.DEPLOYMENT_ROOT || fileURLToPath(new URL('../', import.meta.url));
const read = path => readFileSync(resolve(root, path), 'utf8');

test('Vercel builds and routes the existing API sources with matching case', () => {
    const config = JSON.parse(read('vercel.json'));
    for (const endpoint of ['manifest', 'admin-users', 'admin-app']) {
        assert.ok(config.builds.some(build => build.src === `Api/${endpoint}.js` && build.use === '@vercel/node'));
        assert.ok(config.routes.some(route => route.src === `/api/${endpoint}` &&
            route.dest === `/Api/${endpoint}.js`));
        assert.ok(existsSync(resolve(root, `Api/${endpoint}.js`)));
    }
    assert.ok(!config.builds.some(build => build.use === '@vercel/static' && build.src === '**/*.js'));
});

test('admin menu preserves internal communications and APK publishing destinations', () => {
    const menu = read('admin-functional.html');
    assert.match(menu, /href="\/comunicazioni-interne\.html"/);
    assert.match(menu, /href="\/Admin\/pubblica-apk\.html" data-apk-publisher/);
    assert.match(menu, /u\.ruolo\?\.toLowerCase\(\)==='tecnico'/);
    assert.match(menu, /u\.stato\?\.toLowerCase\(\)==='attivo'/);
    for (const page of ['comunicazioni-interne.html', 'Admin/pubblica-apk.html']) {
        const html = read(page);
        for (const [, path] of html.matchAll(/(?:src|href)="(\/[^"]+\.(?:js|css))"/g)) {
            assert.ok(existsSync(resolve(root, path.slice(1))), `Missing dependency: ${path}`);
        }
    }
});

for (const [role, state, permitted] of [
    ['Tecnico', 'attivo', true],
    ['Tecnico', 'inattivo', false],
    ['Titolare', 'attivo', false],
    ['Dipendente', 'attivo', false]
]) {
    test(`APK publisher enforces ${role}/${state} access`, async () => {
        const elements = new Map();
        const element = id => {
            if (!elements.has(id)) elements.set(id, {
                hidden: true, value: '', textContent: '', disabled: false,
                addEventListener() {}
            });
            return elements.get(id);
        };
        let initialize;
        const context = vm.createContext({
            window: {
                AuthHelper: {
                    requireAdmin: async () => true,
                    loadCurrentUser: async () => ({ ruolo: role, stato: state })
                },
                supabaseClient: {
                    from() {
                        return {
                            select() { return this; },
                            eq() { return this; },
                            maybeSingle: async () => ({ data: { version_code: 5, version_name: '1.4.0' } })
                        };
                    }
                }
            },
            document: {
                getElementById: element,
                addEventListener(event, callback) {
                    if (event === 'DOMContentLoaded') initialize = callback;
                }
            }
        });
        vm.runInContext(read('Admin/pubblica-apk.js'), context);
        await initialize();
        assert.equal(element('publisher').hidden, !permitted);
        assert.equal(element('access-denied').hidden, permitted);
        assert.equal(element('page-error').hidden, true);
        if (permitted) assert.equal(element('version-code').value, '6');
    });
}
