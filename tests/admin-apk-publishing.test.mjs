import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { publishAdminRelease, signingFingerprints } from '../scripts/publish-admin-android-release.mjs';

const app = 'it.zgimpianti.amministratori';
const metadata = { applicationId: app, versionCode: 2, versionName: '0.1.1' };
const bytes = Buffer.from('mock APK verified by the separately tested binary manifest parser');
const sha = data => createHash('sha256').update(data).digest('hex');

test('Signing fingerprints support both existing and Android build-tools 37 output', () => {
    const hash = 'a'.repeat(64);
    assert.equal(signingFingerprints(`Signer #1 certificate SHA-256 digest: ${hash}\n`), hash);
    assert.equal(signingFingerprints(`V2 Signer: certificate SHA-256 digest: ${hash}\nV3 Signer: certificate SHA-256 digest: ${hash}\n`), hash);
    assert.throws(() => signingFingerprints('Verifies\nNo certificate fingerprint'), /non verificabile/);
});

function fixture(previous) {
    const state = { release: previous, writes: [], signatures: [], corrupt: false, signatureError: false, concurrent: false };
    const options = {
        apk: bytes, supabaseUrl: 'https://local.test', secretKey: 'fixture-only',
        readMetadata: async () => ({ ...metadata }),
        verifySignature: async (apk, old) => {
            state.signatures.push([apk, old]);
            if (state.signatureError) throw new Error('Firma diversa');
        },
        async fetcher(url, options) {
            const method = options.method || 'GET';
            const parsed = new URL(url);
            if (method !== 'GET') state.writes.push({ url, method, body: options.body });
            if (parsed.pathname.includes('/storage/')) {
                if (method === 'POST') return new Response('{}', { status: 200 });
                return new Response(state.corrupt ? Buffer.from('corrupt') : bytes);
            }
            if (method === 'GET') return Response.json(state.release ? [state.release] : []);
            if (state.concurrent) return Response.json([]);
            state.release = JSON.parse(options.body);
            return Response.json([state.release]);
        }
    };
    return { state, options };
}

test('Admin publisher verifies uploaded hash then activates only administrator catalog row', async () => {
    const { state, options } = fixture();
    const result = await publishAdminRelease(options);
    assert.equal(result.application_id, app);
    assert.equal(result.version_code, 2);
    assert.equal(result.sha256, sha(bytes));
    assert.equal(state.writes.length, 2);
    assert.equal(state.writes[0].method, 'POST');
    assert.match(state.writes[0].url, /releases\/it\.zgimpianti\.amministratori\/2\//);
    assert.equal(JSON.parse(state.writes[1].body).application_id, app);
    assert.equal(state.signatures.length, 1);
});

test('Admin publisher rejects wrong application and stale versions before upload', async () => {
    const { state, options } = fixture({ version_code: 3 });
    await assert.rejects(publishAdminRelease(options), /superare 3/);
    options.readMetadata = async () => ({ ...metadata, applicationId: 'it.zgimpianti.dipendenti' });
    await assert.rejects(publishAdminRelease(options), /mai quello dipendenti/);
    assert.equal(state.writes.length, 0);
});

test('Admin publisher checks previous signing identity and uses conditional update', async () => {
    const { state, options } = fixture({ version_code: 1, apk_path: `releases/${app}/1/old.apk`, sha256: sha(bytes) });
    await publishAdminRelease(options);
    assert.deepEqual(state.signatures[0][1], bytes);
    assert.equal(state.writes[1].method, 'PATCH');
    assert.match(state.writes[1].url, /application_id=eq\.it\.zgimpianti\.amministratori&version_code=eq\.1$/);
});

test('Admin publisher never activates corrupt uploads, mismatched signatures or concurrent writes', async () => {
    const corrupt = fixture();
    corrupt.state.corrupt = true;
    await assert.rejects(publishAdminRelease(corrupt.options), /file remoto/);
    assert.equal(corrupt.state.writes.length, 1);
    const signature = fixture();
    signature.state.signatureError = true;
    await assert.rejects(publishAdminRelease(signature.options), /Firma diversa/);
    assert.equal(signature.state.writes.length, 0);
    const concurrent = fixture({ version_code: 1, apk_path: `releases/${app}/1/old.apk`, sha256: sha(bytes) });
    concurrent.state.concurrent = true;
    await assert.rejects(publishAdminRelease(concurrent.options), /altra pubblicazione/);
});
