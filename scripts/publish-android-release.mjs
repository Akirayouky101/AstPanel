import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { basename, resolve } from 'node:path';

const [apkArgument, versionArgument, versionName] = process.argv.slice(2);
const supabaseUrl = process.env.SUPABASE_URL?.replace(/\/$/, '');
const secretKey = process.env.SUPABASE_SECRET_KEY || process.env.SUPABASE_SERVICE_ROLE_KEY;
const applicationId = process.env.ANDROID_APPLICATION_ID || 'it.zgimpianti.dipendenti';

if (!apkArgument || !versionArgument || !versionName || !supabaseUrl || !secretKey) {
    console.error('Uso: SUPABASE_URL=... SUPABASE_SECRET_KEY=... node scripts/publish-android-release.mjs <apk> <version-code> <version-name>');
    process.exit(1);
}
if (!secretKey.startsWith('sb_secret_')) {
    throw new Error('Usa la nuova Secret API key sb_secret_...; le legacy anon/service_role sono disattivate.');
}

const versionCode = Number(versionArgument);
if (!Number.isSafeInteger(versionCode) || versionCode < 1 || !/^[0-9A-Za-z._+-]{1,40}$/.test(versionName)) {
    throw new Error('Versione non valida.');
}

const apkPath = resolve(apkArgument);
const apk = await readFile(apkPath);
if (apk.length < 1 || apk.length > 157_286_400) throw new Error('Dimensione APK non valida.');
const sha256 = createHash('sha256').update(apk).digest('hex');
const objectPath = `releases/${applicationId}/${versionCode}-${basename(apkPath)}`;
const headers = { apikey: secretKey };

const upload = await fetch(`${supabaseUrl}/storage/v1/object/android-releases/${objectPath.split('/').map(encodeURIComponent).join('/')}`, {
    method: 'POST',
    headers: { ...headers, 'Content-Type': 'application/vnd.android.package-archive', 'x-upsert': 'true' },
    body: apk
});
if (!upload.ok) throw new Error(`Upload APK fallito (HTTP ${upload.status}): ${await upload.text()}`);

const release = await fetch(`${supabaseUrl}/rest/v1/android_app_releases?on_conflict=application_id`, {
    method: 'POST',
    headers: { ...headers, 'Content-Type': 'application/json', Prefer: 'resolution=merge-duplicates,return=minimal' },
    body: JSON.stringify({
        application_id: applicationId,
        version_code: versionCode,
        version_name: versionName,
        apk_path: objectPath,
        sha256
    })
});
if (!release.ok) throw new Error(`Pubblicazione release fallita (HTTP ${release.status}): ${await release.text()}`);

console.log(`Pubblicata ${applicationId} ${versionName} (versionCode ${versionCode})`);
console.log(`APK: ${objectPath}`);
console.log(`SHA-256: ${sha256}`);