import { readApkMetadata } from './apk-metadata.js';

(function () {
    'use strict';

    const APP_ID = 'it.zgimpianti.dipendenti';
    const MAX_APK_BYTES = 157286400;
    const $ = id => document.getElementById(id);
    let currentVersionCode = 0;
    let selectedApk = null;
    let selectionRevision = 0;
    let publishing = false;

    function showError(message) {
        $('page-error').textContent = message;
        $('page-error').hidden = false;
    }

    function hideError() {
        $('page-error').hidden = true;
        $('page-error').textContent = '';
    }

    function showSelectedFile(file) {
        $('file-name').textContent = file.name;
        $('file-size').textContent = `${(file.size / 1048576).toFixed(1)} MB`;
        $('file-meta').hidden = false;
        if (window.lucide) window.lucide.createIcons();
    }

    async function loadCurrentRelease() {
        const { data, error } = await window.supabaseClient.from('android_app_releases')
            .select('version_code,version_name,published_at').eq('application_id', APP_ID).maybeSingle();
        if (error) throw new Error(error.message);
        currentVersionCode = data?.version_code || 0;
        $('current-release').textContent = data
            ? `${data.version_name} · code ${data.version_code}`
            : 'Nessuna release pubblicata';
    }

    function validateMetadata(metadata) {
        if (metadata.applicationId !== APP_ID) throw new Error('Questo APK non è ZG Dipendenti.');
        if (metadata.versionCode <= currentVersionCode) {
            throw new Error(`L'APK contiene il codice ${metadata.versionCode}, ma la release pubblicata è ${currentVersionCode}. Seleziona un APK più recente.`);
        }
    }

    async function selectApk(file) {
        const revision = ++selectionRevision;
        selectedApk = null;
        $('publish').disabled = true;
        $('version-code').value = '';
        $('version-name').value = '';
        $('file-meta').hidden = true;
        hideError();
        if (!file) { $('status').textContent = ''; return; }
        showSelectedFile(file);
        $('status').textContent = 'Lettura automatica della versione APK...';
        try {
            if (file.size < 1 || file.size > MAX_APK_BYTES) throw new Error('Il file deve essere inferiore a 150 MB.');
            const metadata = await readApkMetadata(file);
            if (revision !== selectionRevision) return;
            validateMetadata(metadata);
            selectedApk = { file, metadata };
            $('version-code').value = String(metadata.versionCode);
            $('version-name').value = metadata.versionName;
            $('status').textContent = `Versione ${metadata.versionName} · code ${metadata.versionCode} letta dal pacchetto.`;
            $('publish').disabled = false;
        } catch (error) {
            if (revision !== selectionRevision) return;
            showError(error.message || 'Impossibile leggere la versione APK.');
            $('status').textContent = '';
        }
    }

    async function publish(event) {
        event.preventDefault();
        hideError();
        if (publishing) return;
        const file = $('apk-file').files[0];
        const button = $('publish');
        publishing = true;
        $('apk-file').disabled = true;
        button.disabled = true;
        try {
            if (!selectedApk || selectedApk.file !== file) throw new Error('Seleziona un APK valido e attendi la lettura della versione.');
            await loadCurrentRelease();
            const { versionCode, versionName } = selectedApk.metadata;
            validateMetadata(selectedApk.metadata);

            button.disabled = true;
            button.querySelector('span').textContent = 'Pubblicazione in corso...';
            $('status').textContent = 'Calcolo checksum e caricamento APK...';
            const digest = await crypto.subtle.digest('SHA-256', await file.arrayBuffer());
            const sha256 = Array.from(new Uint8Array(digest), value => value.toString(16).padStart(2, '0')).join('');
            const apkPath = `releases/${APP_ID}/${versionCode}/release.apk`;
            const { error: uploadError } = await window.supabaseClient.storage.from('android-releases')
                .upload(apkPath, file, { upsert: true, contentType: 'application/vnd.android.package-archive' });
            if (uploadError) throw new Error(`Caricamento APK non riuscito: ${uploadError.message}`);

            $('status').textContent = 'Verifica release e pubblicazione...';
            const { data, error } = await window.supabaseClient.functions.invoke('publish-android-release', {
                body: {
                    application_id: APP_ID,
                    version_code: versionCode,
                    version_name: versionName,
                    apk_path: apkPath,
                    sha256
                }
            });
            if (error) throw new Error(error.message || 'Pubblicazione non riuscita.');
            if (!data?.published) throw new Error(data?.error || 'Il server non ha confermato la pubblicazione.');

            $('status').textContent = `Versione ${versionName} pubblicata correttamente.`;
            $('release-form').reset();
            selectedApk = null;
            selectionRevision++;
            $('version-code').value = '';
            $('version-name').value = '';
            $('file-meta').hidden = true;
            button.disabled = true;
            await loadCurrentRelease();
        } catch (error) {
            showError(error.message || 'Pubblicazione non riuscita.');
            $('status').textContent = '';
        } finally {
            publishing = false;
            $('apk-file').disabled = false;
            button.querySelector('span').textContent = 'Pubblica aggiornamento';
            button.disabled = !selectedApk || selectedApk.metadata.versionCode <= currentVersionCode;
        }
    }

    document.addEventListener('DOMContentLoaded', async () => {
        try {
            if (!await window.AuthHelper?.requireAdmin?.()) return;
            const profile = await window.AuthHelper.loadCurrentUser();
            if (!profile || profile.ruolo?.toLowerCase() !== 'tecnico' || profile.stato?.toLowerCase() !== 'attivo') {
                $('access-denied').hidden = false;
                return;
            }
            $('publisher').hidden = false;
            await loadCurrentRelease();
            $('release-form').addEventListener('submit', publish);
            const zone = $('drop-zone');
            $('apk-file').addEventListener('change', () => selectApk($('apk-file').files[0]));
            zone.addEventListener('dragover', event => {
                event.preventDefault();
                zone.classList.add('is-dragging');
            });
            zone.addEventListener('dragleave', () => zone.classList.remove('is-dragging'));
            zone.addEventListener('drop', event => {
                event.preventDefault();
                zone.classList.remove('is-dragging');
                if (publishing) return;
                const file = event.dataTransfer?.files?.[0];
                if (!file) return;
                const transfer = new DataTransfer();
                transfer.items.add(file);
                $('apk-file').files = transfer.files;
                selectApk(file);
            });
            window.lucide?.createIcons();
        } catch (error) {
            showError(error.message || 'Impossibile inizializzare il pubblicatore APK.');
        }
    });
})();