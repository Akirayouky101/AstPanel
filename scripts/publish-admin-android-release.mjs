import { createHash } from 'node:crypto';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { readFile, readdir, mkdtemp, writeFile, rm, rmdir } from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { readApkMetadata } from '../Admin/apk-metadata.js';

const APPLICATION_ID = 'it.zgimpianti.amministratori';
const DEFAULT_URL = 'https://hrqhckksrunniqnzqogk.supabase.co';
const run = promisify(execFile);

export async function publishAdminRelease({ apk, supabaseUrl, secretKey, fetcher = fetch, verifySignature, readMetadata = readApkMetadata }) {
    const metadata = await readMetadata(new Blob([apk]));
    if (metadata.applicationId !== APPLICATION_ID) throw new Error('Pubblicare solo APK ZG Amministratori, mai quello dipendenti.');
    const sha256 = createHash('sha256').update(apk).digest('hex');
    const base = supabaseUrl.replace(/\/$/, '');
    if (new URL(base).protocol !== 'https:') throw new Error('Pubblicazione consentita solo tramite HTTPS.');
    const headers = { apikey: secretKey };
    const catalogUrl = `${base}/rest/v1/android_app_releases?application_id=eq.${APPLICATION_ID}`;
    async function request(url, options = {}) {
        const response = await fetcher(url, { ...options, signal: AbortSignal.timeout(120_000),
            redirect: 'error', headers: { ...headers, ...options.headers } });
        if (!response.ok) throw new Error(`Pubblicazione non riuscita (HTTP ${response.status}).`);
        return response;
    }
    const rows = await (await request(`${catalogUrl}&select=*`)).json();
    const previous = rows[0];
    if (previous && metadata.versionCode <= previous.version_code) {
        throw new Error(`Il version code deve superare ${previous.version_code}. Nessun file caricato.`);
    }
    let previousApk;
    if (previous) {
        if (!previous.apk_path.startsWith(`releases/${APPLICATION_ID}/`) || previous.apk_path.includes('..')) {
            throw new Error('Percorso della release precedente non valido.');
        }
        previousApk = Buffer.from(await (await request(`${base}/storage/v1/object/public/android-releases/${previous.apk_path}`)).arrayBuffer());
        if (createHash('sha256').update(previousApk).digest('hex') !== previous.sha256) throw new Error('Integrita della release precedente non valida.');
    }
    await verifySignature(apk, previousApk);
    const objectPath = `releases/${APPLICATION_ID}/${metadata.versionCode}/${sha256}.apk`;
    const objectUrl = `${base}/storage/v1/object/android-releases/${objectPath}`;
    await request(objectUrl, {
        method: 'POST', headers: { 'Content-Type': 'application/vnd.android.package-archive', 'x-upsert': 'false' }, body: apk
    });
    const uploaded = Buffer.from(await (await request(`${base}/storage/v1/object/public/android-releases/${objectPath}`)).arrayBuffer());
    if (createHash('sha256').update(uploaded).digest('hex') !== sha256) {
        throw new Error('Verifica del file remoto fallita. La release non e stata attivata.');
    }
    const release = {
        application_id: APPLICATION_ID, version_code: metadata.versionCode, version_name: metadata.versionName,
        apk_path: objectPath, sha256, published_at: new Date().toISOString()
    };
    // Compare-and-swap: una pubblicazione concorrente non puo essere sovrascritta.
    const result = await request(previous ? `${catalogUrl}&version_code=eq.${previous.version_code}` : `${base}/rest/v1/android_app_releases`, {
        method: previous ? 'PATCH' : 'POST',
        headers: { 'Content-Type': 'application/json', Prefer: 'return=representation' },
        body: JSON.stringify(release)
    });
    const saved = await result.json();
    if (saved.length !== 1 || saved[0].sha256 !== sha256) throw new Error('Release modificata da un’altra pubblicazione. Ripetere il controllo.');
    const confirmed = await (await request(`${catalogUrl}&select=version_code,sha256`)).json();
    if (confirmed[0]?.version_code !== metadata.versionCode || confirmed[0]?.sha256 !== sha256) {
        throw new Error('Conferma finale della release non riuscita.');
    }
    return release;
}

export function signingFingerprints(output) {
    const fingerprints = [...output.matchAll(/^(?:Signer #\d+|V[1-4](?:\.\d+)? Signer:) certificate SHA-256 digest: ([a-f0-9]{64})\r?$/gmi)]
        .map(match => match[1].toLowerCase());
    if (!fingerprints.length) throw new Error('Firma APK non verificabile.');
    return [...new Set(fingerprints)].sort().join(',');
}

async function signatureVerifier() {
    const sdk = process.env.ANDROID_HOME || join(homedir(), 'Library/Android/sdk');
    const versions = (await readdir(join(sdk, 'build-tools'))).sort((a, b) => b.localeCompare(a, undefined, { numeric: true }));
    if (!versions.length) throw new Error('Android build-tools non trovati.');
    const signer = join(sdk, 'build-tools', versions[0], 'apksigner');
    return async (apk, previous) => {
        const directory = await mkdtemp(join(tmpdir(), 'zg-admin-signature-'));
        try {
            async function digest(bytes, name) {
                const file = join(directory, name);
                await writeFile(file, bytes);
                const { stdout } = await run(signer, ['verify', '--verbose', '--print-certs', file], { timeout: 30_000 });
                return signingFingerprints(stdout);
            }
            const current = await digest(apk, 'current.apk');
            if (previous && current !== await digest(previous, 'previous.apk')) {
                throw new Error('Firma diversa dalla release precedente: Android non potrebbe aggiornarla.');
            }
        } finally {
            await rm(join(directory, 'current.apk'), { force: true });
            await rm(join(directory, 'previous.apk'), { force: true });
            await rmdir(directory);
        }
    };
}

async function main() {
    const [apkPath] = process.argv.slice(2);
    if (!apkPath) throw new Error('Uso: node scripts/publish-admin-android-release.mjs <APK>');
    const secretKey = process.env.SUPABASE_SECRET_KEY;
    if (!secretKey?.startsWith('sb_secret_') || secretKey.includes('...')) {
        throw new Error('Configurare una chiave server Supabase valida in SUPABASE_SECRET_KEY (mai nel codice o in chat). Le chiavi mascherate della CLI non sono utilizzabili.');
    }
    const release = await publishAdminRelease({
        apk: await readFile(resolve(apkPath)), secretKey,
        supabaseUrl: process.env.SUPABASE_URL || DEFAULT_URL, verifySignature: await signatureVerifier()
    });
    console.log(`Pubblicata ZG Amministratori ${release.version_name} (code ${release.version_code}).`);
    console.log(`SHA-256: ${release.sha256}`);
    console.log('Canale dipendenti non modificato.');
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
    main().catch(error => {
        console.error(error.message);
        process.exitCode = 1;
    });
}
