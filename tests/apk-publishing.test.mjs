import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { deflateRawSync } from 'node:zlib';
import vm from 'node:vm';
import { stripTypeScriptTypes } from 'node:module';

const parserSource = await readFile(new URL('../Admin/apk-metadata.js', import.meta.url), 'utf8');
const { readApkMetadata } = await import(`data:text/javascript;base64,${Buffer.from(parserSource).toString('base64')}`);
const APP_ID = 'it.zgimpianti.dipendenti';

function chunk(type, headerSize, size) {
    const bytes = Buffer.alloc(size);
    bytes.writeUInt16LE(type, 0);
    bytes.writeUInt16LE(headerSize, 2);
    bytes.writeUInt32LE(size, 4);
    return bytes;
}

function manifest({ code = 18, name = '1.6.10', app = APP_ID, utf8 = true, reference = false } = {}) {
    const strings = ['manifest', 'versionCode', 'versionName', 'package',
        'http://schemas.android.com/apk/res/android', name, app];
    const encoded = strings.map(value => {
        const text = Buffer.from(value, utf8 ? 'utf8' : 'utf16le');
        if (utf8) return Buffer.concat([Buffer.from([value.length, text.length]), text, Buffer.alloc(1)]);
        const size = Buffer.alloc(2);
        size.writeUInt16LE(value.length);
        return Buffer.concat([size, text, Buffer.alloc(2)]);
    });
    const start = 28 + strings.length * 4;
    const poolSize = start + encoded.reduce((sum, bytes) => sum + bytes.length, 0);
    const pool = chunk(1, 28, Math.ceil(poolSize / 4) * 4);
    pool.writeUInt32LE(strings.length, 8);
    pool.writeUInt32LE(utf8 ? 0x100 : 0, 16);
    pool.writeUInt32LE(start, 20);
    let offset = start;
    encoded.forEach((bytes, index) => {
        pool.writeUInt32LE(offset - start, 28 + index * 4);
        bytes.copy(pool, offset);
        offset += bytes.length;
    });
    const resources = chunk(0x180, 8, 8 + strings.length * 4);
    resources.writeUInt32LE(0x0101021b, 12);
    resources.writeUInt32LE(0x0101021c, 16);
    const root = chunk(0x102, 16, 36 + 60);
    root.writeUInt32LE(0xffffffff, 12);
    root.writeUInt32LE(0xffffffff, 16);
    root.writeUInt32LE(0, 20);
    root.writeUInt16LE(20, 24);
    root.writeUInt16LE(20, 26);
    root.writeUInt16LE(3, 28);
    [[4, 1, 0x10, code, 0xffffffff], [4, 2, reference ? 1 : 3, 5, 5], [0xffffffff, 3, 3, 6, 6]]
        .forEach(([namespace, key, type, value, raw], index) => {
            const at = 36 + index * 20;
            root.writeUInt32LE(namespace, at);
            root.writeUInt32LE(key, at + 4);
            root.writeUInt32LE(raw, at + 8);
            root.writeUInt16LE(8, at + 12);
            root[at + 15] = type;
            root.writeUInt32LE(value, at + 16);
        });
    const xml = chunk(3, 8, 8 + pool.length + resources.length + root.length);
    return Buffer.concat([xml.subarray(0, 8), pool, resources, root]);
}

function zip(bytes, { stored = false, filename = 'AndroidManifest.xml', corrupt = false, declaredSize = bytes.length } = {}) {
    const name = Buffer.from(filename);
    const compressed = stored ? bytes : deflateRawSync(bytes);
    let crc = 0xffffffff;
    for (const byte of bytes) {
        crc ^= byte;
        for (let i = 0; i < 8; i++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
    }
    crc = (crc ^ 0xffffffff) >>> 0;
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50);
    local.writeUInt16LE(stored ? 0 : 8, 8);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(compressed.length, 18);
    local.writeUInt32LE(declaredSize, 22);
    local.writeUInt16LE(name.length, 26);
    const central = Buffer.alloc(46);
    central.writeUInt32LE(0x02014b50);
    central.writeUInt16LE(stored ? 0 : 8, 10);
    central.writeUInt32LE(corrupt ? (crc ^ 1) >>> 0 : crc, 16);
    central.writeUInt32LE(compressed.length, 20);
    central.writeUInt32LE(declaredSize, 24);
    central.writeUInt16LE(name.length, 28);
    const end = Buffer.alloc(22);
    end.writeUInt32LE(0x06054b50);
    end.writeUInt16LE(1, 8);
    end.writeUInt16LE(1, 10);
    end.writeUInt32LE(central.length + name.length, 12);
    end.writeUInt32LE(local.length + name.length + compressed.length, 16);
    return new Blob([local, name, compressed, central, name, end]);
}

test('APK versions come from binary manifest, supporting compressed/stored ZIP and UTF8/UTF16', async () => {
    for (const utf8 of [true, false]) {
        for (const stored of [true, false]) {
            assert.deepEqual(await readApkMetadata(zip(manifest({ utf8 }), { stored })), {
                applicationId: APP_ID, versionCode: 18, versionName: '1.6.10'
            });
        }
    }
    assert.equal((await readApkMetadata(zip(manifest({ code: 700, name: '2.5-beta' })))).versionCode, 700);
});

test('APK parsing explicitly rejects malformed files, missing versions, resource references and oversized manifests', async () => {
    for (const [blob, error] of [
        [new Blob(['not an APK']), /dimensione/],
        [zip(manifest(), { filename: 'fake.xml' }), /assente/],
        [zip(manifest(), { corrupt: true }), /corrotto/],
        [zip(manifest(), { declaredSize: 10 }), /troppo grande/],
        [zip(manifest(), { declaredSize: 4194305 }), /non supportato/],
        [zip(manifest({ code: 0 })), /mancanti/],
        [zip(manifest({ name: '' })), /mancanti/],
        [zip(manifest({ reference: true })), /risorse/],
        [zip(Buffer.alloc(8)), /binario/]
    ]) await assert.rejects(readApkMetadata(blob), error);
});

function publisherHarness() {
    const listeners = {};
    const elements = new Map();
    const element = id => {
        if (!elements.has(id)) elements.set(id, {
            value: '', files: [], hidden: true, disabled: true, textContent: '',
            addEventListener(name, handler) { listeners[`${id}:${name}`] = handler; },
            querySelector() { return element(`${id}:span`); },
            reset() { element('apk-file').files = []; },
            classList: { add() {}, remove() {} }
        });
        return elements.get(id);
    };
    const uploads = [];
    const payloads = [];
    let current = 15;
    const database = {
        from() {
            const query = {
                select() { return query; }, eq() { return query; },
                async maybeSingle() { return { data: { version_code: current, version_name: 'old' } }; }
            };
            return query;
        },
        storage: { from: () => ({ upload: async (...args) => { uploads.push(args); return {}; } }) },
        functions: { invoke: async (_, options) => {
            payloads.push(options.body);
            current = options.body.version_code;
            return { data: { published: true } };
        } }
    };
    return { listeners, element, uploads, payloads, database, setCurrent(value) { current = value; } };
}

test('Publisher auto-fills real metadata, ignores edited inputs and blocks older/wrong-package APKs', async () => {
    const source = (await readFile(new URL('../Admin/pubblica-apk.js', import.meta.url), 'utf8')).replace(/^import .*;\n/gm, '');
    const h = publisherHarness();
    let ready;
    vm.runInNewContext(source, {
        readApkMetadata, crypto: globalThis.crypto, Uint8Array, Number, Error,
        document: { getElementById: h.element, addEventListener: (_, handler) => { ready = handler; } },
        window: { supabaseClient: h.database, AuthHelper: {
            requireAdmin: async () => true,
            loadCurrentUser: async () => ({ ruolo: 'Tecnico', stato: 'attivo' })
        } }
    });
    await ready();
    const select = async file => {
        h.element('apk-file').files = [file];
        await h.listeners['apk-file:change']();
    };
    await select(zip(manifest({ code: 15 })));
    assert.equal(h.element('publish').disabled, true);
    assert.match(h.element('page-error').textContent, /più recente/);
    await select(zip(manifest({ app: 'wrong.app' })));
    assert.equal(h.element('publish').disabled, true);
    assert.match(h.element('page-error').textContent, /non è ZG/);
    await select(zip(manifest()));
    assert.equal(h.element('version-code').value, '18');
    assert.equal(h.element('version-name').value, '1.6.10');
    assert.equal(h.element('publish').disabled, false);
    h.element('version-code').value = '99';
    h.element('version-name').value = 'fake';
    await h.listeners['release-form:submit']({ preventDefault() {} });
    assert.equal(h.payloads[0].version_code, 18);
    assert.equal(h.payloads[0].version_name, '1.6.10');
    assert.equal(h.element('publish').disabled, true);
    await select(zip(manifest({ code: 19 })));
    h.setCurrent(20);
    await h.listeners['release-form:submit']({ preventDefault() {} });
    assert.equal(h.uploads.length, 1, 'refresh current release before uploading');
});

test('Server rejects APK/version mismatch before publication', async () => {
    const source = (await readFile(new URL('../supabase/functions/publish-android-release/index.ts', import.meta.url), 'utf8'))
        .replace(/^import .*;\n/gm, '');
    const apk = zip(manifest());
    const hash = Buffer.from(await crypto.subtle.digest('SHA-256', await apk.arrayBuffer())).toString('hex');
    const published = [];
    const db = {
        auth: { getUser: async () => ({ data: { user: { id: 'auth-id' } } }) },
        from(table) {
            const query = {
                select() { return query; }, eq() { return query; },
                maybeSingle: async () => ({ data: table === 'users' ? { ruolo: 'Tecnico', stato: 'attivo' } : { version_code: 15 } }),
                upsert: async row => { published.push(row); return {}; }
            };
            return query;
        },
        storage: { from: () => ({ download: async () => ({ data: apk }) }) }
    };
    let handler;
    vm.runInNewContext(stripTypeScriptTypes(source), {
        Deno: { env: { get: name => name.endsWith('_KEYS') ? '{"default":"test-only"}' : 'test-only' },
            serve: value => { handler = value; } },
        createClient: () => db, readApkMetadata, Response, Uint8Array, crypto: globalThis.crypto,
        console: { error() {} }
    });
    const request = (code, name) => new Request('https://example.invalid', {
        method: 'POST', headers: { Authorization: 'Bearer test-only' },
        body: JSON.stringify({ application_id: APP_ID, version_code: code, version_name: name,
            apk_path: `releases/${APP_ID}/${code}/release.apk`, sha256: hash })
    });
    assert.equal((await handler(request(19, '1.6.10'))).status, 400);
    assert.equal((await handler(request(18, 'fake'))).status, 400);
    assert.equal(published.length, 0);
    assert.equal((await handler(request(18, '1.6.10'))).status, 200);
    assert.equal(published.length, 1);
});
