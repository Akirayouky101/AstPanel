(function () {
    'use strict';
    const db = window.supabaseClient;
    let sdk;
    let messaging;
    let registration;
    let state;
    let sequence = Promise.resolve();
    const TOKEN = 'zg_fcm_web_token';
    const OWNER = 'zg_fcm_web_owner';
    const DISABLED = 'zg_fcm_web_disabled';
    const TOKENS = 'zg_fcm_web_tokens';
    const PROMPTED = 'zg_fcm_web_prompted';
    let uiBusy = false;
    let clockReminder = null;

    function serialize(action) {
        const next = sequence.then(action);
        sequence = next.catch(error => console.error('[Firebase] Operazione notifiche non riuscita:', error.message));
        return next;
    }

    async function rpc(name, args) {
        const result = await db.rpc(name, args);
        if (result.error) throw new Error(result.error.message);
        return result.data;
    }

    function loadScript(src) {
        return new Promise((resolve, reject) => {
            const script = document.createElement('script');
            script.src = src;
            script.onload = resolve;
            script.onerror = () => reject(new Error('Impossibile caricare Firebase. Controlla la connessione.'));
            document.head.appendChild(script);
        });
    }

    async function loadSdk() {
        if (!sdk) sdk = (async () => {
            await loadScript('/firebase-config.js');
            const version = window.ZGFirebaseConfig.sdkVersion;
            await loadScript(`https://www.gstatic.com/firebasejs/${version}/firebase-app-compat.js`);
            await loadScript(`https://www.gstatic.com/firebasejs/${version}/firebase-messaging-compat.js`);
            if (!await firebase.messaging.isSupported()) throw new Error('Notifiche push non supportate da questo browser.');
            if (!firebase.apps.length) firebase.initializeApp(window.ZGFirebaseConfig.firebase);
            messaging = firebase.messaging();
            messaging.onMessage(payload => {
                if (payload.data?.employee_id !== state?.employee_id) return;
                window.dispatchEvent(new CustomEvent('zgFirebaseNotification', { detail: payload.data }));
                if (payload.data.type === 'clock_reminder') showClockActions(payload.data);
                else if (payload.data.reason === 'internal_thread') {
                    const title = payload.data.notification_title || 'Comunicazione interna';
                    const body = payload.data.notification_body || 'Hai un nuovo messaggio nelle Comunicazioni Interne.';
                    window.ZGPwa?.showToast(title);
                    if (registration && Notification.permission === 'granted') {
                        const data = payload.data;
                        registration.showNotification(title, {
                            body, requireInteraction: true, vibrate: [180, 100, 180],
                            icon: '/Admin/icons/icon-192x192.png', tag: data.event_id,
                            data: { ...data, zgFirebase:true, url:`/comunicazioni-interne.html?thread=${encodeURIComponent(data.entity_id)}` }
                        }).catch(reportError);
                    }
                }
                else window.ZGPwa?.showToast('Hai un nuovo aggiornamento. Apri la sezione corrispondente.');
            });
        })();
        try { await sdk; } catch (error) { sdk = null; throw error; }
    }

    async function workerOwner(owner) {
        const reg = registration || await navigator.serviceWorker.getRegistration(location.href);
        if (!reg) throw new Error('Service worker notifiche non disponibile.');
        await Promise.all([reg].map(reg => {
            const worker = reg.active;
            if (!worker) return;
            return new Promise((resolve, reject) => {
                const channel = new MessageChannel();
                const timeout = setTimeout(() => reject(new Error('Aggiornamento notifiche in corso. Riprova tra pochi secondi.')), 5000);
                channel.port1.onmessage = event => {
                    clearTimeout(timeout);
                    channel.port1.close();
                    event.data?.ok ? resolve() : reject(new Error('Impossibile aggiornare il destinatario delle notifiche.'));
                };
                worker.postMessage({ type: 'ZG_FIREBASE_OWNER', owner }, [channel.port2]);
            });
        }));
        if (!owner) {
            const registrations = await navigator.serviceWorker.getRegistrations();
            const notifications = await Promise.all(registrations.map(item => item.getNotifications()));
            notifications.flat().filter(item => item.data?.zgFirebase).forEach(item => item.close());
        }
    }

    async function register() {
        if (!state?.enabled) return false;
        await loadSdk();
        if (Notification.permission !== 'granted') return false;
        registration = await navigator.serviceWorker.getRegistration(location.href);
        if (!registration) registration = await navigator.serviceWorker.register('/sw.js', { scope: '/' });
        await registration.update();
        if (registration.installing || registration.waiting) {
            await new Promise((resolve, reject) => {
                const worker = registration.installing || registration.waiting;
                const timeout = setTimeout(() => reject(new Error('Service worker in aggiornamento. Riprova.')), 10000);
                worker.addEventListener('statechange', () => {
                    if (worker.state === 'activated') { clearTimeout(timeout); resolve(); }
                });
                worker.postMessage({ type: 'SKIP_WAITING' });
            });
        }
        // Retire only the legacy subscription in this scope, after the controlled cutover.
        const old = await registration.pushManager.getSubscription();
        if (old) {
            const bytes = new Uint8Array(old.options.applicationServerKey || []);
            const key = btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
            if (key !== window.ZGFirebaseConfig.vapidKey) await old.unsubscribe();
        }
        const token = await messaging.getToken({
            vapidKey: window.ZGFirebaseConfig.vapidKey, serviceWorkerRegistration: registration
        });
        if (!token) throw new Error('Firebase non ha restituito un token notifiche.');
        await rpc('register_web_push_token', { device_token: token });
        const tokens = new Set(JSON.parse(localStorage.getItem(TOKENS) || '[]'));
        tokens.add(token);
        localStorage.setItem(TOKENS, JSON.stringify([...tokens]));
        localStorage.setItem(TOKEN, token);
        localStorage.setItem(OWNER, state.employee_id);
        await workerOwner(state.employee_id);
        return true;
    }

    async function unregister() {
        const token = localStorage.getItem(TOKEN);
        const tokens = new Set(JSON.parse(localStorage.getItem(TOKENS) || '[]'));
        if (token) tokens.add(token);
        for (const value of tokens) await rpc('unregister_web_push_token', { device_token: value });
        if ('serviceWorker' in navigator && token) await workerOwner(null);
        localStorage.removeItem(TOKEN);
        localStorage.removeItem(OWNER);
        localStorage.removeItem(TOKENS);
        if (messaging) await messaging.deleteToken();
    }

    async function refresh() {
        const session = await db.auth.getSession();
        if (session.error) throw session.error;
        if (!session.data.session) {
            state = null;
            document.getElementById('zg-notifications-dialog')?.close();
            document.getElementById('zg-notifications-launcher')?.remove();
            document.getElementById('zg-notifications-toolbar')?.remove();
            clearBackgroundError();
            return;
        }
        const result = await db.rpc('push_client_state');
        // Older databases stay on the existing notification system until the migration is applied.
        if (result.error?.code === 'PGRST202') {
            state = { enabled: false };
            clearBackgroundError();
            return;
        }
        if (result.error) throw result.error;
        state = result.data;
        if (!state.enabled || !('Notification' in window) || !('serviceWorker' in navigator)) {
            clearBackgroundError();
            return;
        }
        addClockControls();
        if (Notification.permission === 'granted' && !localStorage.getItem(DISABLED)) {
            await register();
            updateNotificationControls();
        }
        clearBackgroundError();
    }

    async function enable() {
        const granted = await Notification.requestPermission();
        if (granted !== 'granted') throw new Error('Abilita le notifiche nelle impostazioni del browser.');
        localStorage.removeItem(DISABLED);
        return serialize(async () => { await refresh(); return register(); });
    }

    async function clockAction(action, stage, minutes) {
        await rpc('clock_push_action', { action_name: action, stage_name: stage || null, minutes: minutes || null });
        clockReminder = null;
        if (action === 'mute_today') {
            state.muted = true;
        }
        updateNotificationControls();
    }

    function addNotificationStyle() {
        if (!document.getElementById('zg-notifications-style')) {
            const style = document.createElement('link');
            style.id = 'zg-notifications-style';
            style.rel = 'stylesheet';
            style.href = '/firebase-notifications.css';
            document.head.appendChild(style);
        }
    }

    function addClockControls() {
        if (document.getElementById('loginForm')) return;
        addNotificationStyle();
        if (!document.getElementById('zg-notifications-dialog')) {
            const dialog = document.createElement('dialog');
            dialog.id = 'zg-notifications-dialog';
            dialog.setAttribute('aria-labelledby', 'zg-notifications-title');
            dialog.setAttribute('aria-describedby', 'zg-notifications-description');
            dialog.innerHTML = `
                <div class="zg-notifications-heading">
                    <span class="zg-notifications-icon" aria-hidden="true">${bellIcon()}</span>
                    <button type="button" class="zg-notifications-close" aria-label="Chiudi impostazioni notifiche" autofocus>&times;</button>
                </div>
                <div class="zg-notifications-intro">
                    <p class="zg-notifications-eyebrow">LE TUE PREFERENZE</p>
                    <h2 id="zg-notifications-title">Notifiche e promemoria</h2>
                    <p id="zg-notifications-description">Tutti gli aggiornamenti importanti, con i tuoi tempi.</p>
                </div>
                <div class="zg-notifications-section">
                    <div class="zg-notifications-section-heading">
                        <h3>Notifiche su questo browser</h3>
                        <span id="zg-notifications-status" role="status"></span>
                    </div>
                    <p>Risposte alle richieste, lavorazioni e comunicazioni dell'ufficio.</p>
                    <p id="zg-notifications-permission" class="zg-notifications-hint"></p>
                    <button type="button" id="zg-firebase-enable" class="zg-notifications-primary"></button>
                </div>
                <div class="zg-notifications-section">
                    <div class="zg-notifications-section-heading">
                        <h3>Promemoria timbrature</h3>
                        <span id="zg-clock-status" role="status"></span>
                    </div>
                    <p>Ingresso, pausa e uscita, dal luned&#236; al venerd&#236;.</p>
                    <p class="zg-notifications-hint">La sospensione vale su tutti i tuoi dispositivi. Domani i promemoria si riattivano automaticamente.</p>
                    <button type="button" id="zg-clock-mute" class="zg-notifications-secondary">Non ricordare pi&#249; per oggi</button>
                </div>
                <section id="zg-clock-push-actions" class="zg-notifications-section zg-notifications-reminder" hidden aria-labelledby="zg-clock-title">
                    <p class="zg-notifications-eyebrow">PROMEMORIA TURNO</p>
                    <h3 id="zg-clock-title">Controlla la timbratura</h3>
                    <p>Apri gli orari per registrare il turno oppure scegli quando ricevere un nuovo avviso.</p>
                    <a class="zg-notifications-primary" href="/orari-dipendente.html">Apri timbrature</a>
                    <div class="zg-notifications-snooze" aria-label="Rimanda il promemoria">
                        <button type="button" data-zg-snooze="15">15 minuti</button>
                        <button type="button" data-zg-snooze="30">30 minuti</button>
                        <button type="button" data-zg-snooze="60">60 minuti</button>
                    </div>
                </section>
                <p id="zg-notifications-feedback" role="status" aria-live="polite" hidden></p>
                <div class="zg-notifications-footer">
                    <span>Puoi modificare queste preferenze in qualsiasi momento.</span>
                    <button type="button" class="zg-notifications-done">Fine</button>
                </div>`;
            dialog.querySelector('.zg-notifications-close').onclick = () => dialog.close();
            dialog.querySelector('.zg-notifications-done').onclick = () => dialog.close();
            dialog.addEventListener('cancel', event => {
                event.preventDefault();
                dialog.close();
            });
            dialog.addEventListener('click', event => {
                if (event.target !== dialog) return;
                const bounds = dialog.getBoundingClientRect();
                if (event.clientX < bounds.left || event.clientX > bounds.right ||
                    event.clientY < bounds.top || event.clientY > bounds.bottom) dialog.close();
            });
            dialog.addEventListener('close', () => {
                (document.getElementById('zg-notifications-launcher') || document.getElementById('btnPush'))?.focus();
            });
            document.body.appendChild(dialog);
            document.getElementById('zg-firebase-enable').onclick = () => runNotificationAction(async () => {
                if (localStorage.getItem(TOKEN) && !localStorage.getItem(DISABLED)) {
                    await window.ZGFirebase.disable();
                    return 'Notifiche disattivate su questo browser.';
                }
                await enable();
                return 'Notifiche attivate su questo browser.';
            });
            document.getElementById('zg-clock-mute').onclick = () => runNotificationAction(async () => {
                await clockAction('mute_today');
                return 'Promemoria sospesi per oggi su tutti i tuoi dispositivi.';
            });
            dialog.querySelectorAll('[data-zg-snooze]').forEach(button => {
                button.onclick = () => runNotificationAction(async () => {
                    if (!clockReminder || Date.parse(clockReminder.expires_at) <= Date.now()) {
                        clockReminder = null;
                        throw new Error('Questo promemoria non e piu attuale. Apri le timbrature per controllare il turno.');
                    }
                    await clockAction('snooze', clockReminder.stage, Number(button.dataset.zgSnooze));
                    return `Promemoria rimandato di ${button.dataset.zgSnooze} minuti.`;
                });
            });
        }
        const existingButton = document.getElementById('btnPush');
        if (existingButton) {
            existingButton.onclick = openNotificationSettings;
            existingButton.setAttribute('aria-haspopup', 'dialog');
            existingButton.setAttribute('aria-controls', 'zg-notifications-dialog');
        } else if (!document.getElementById('zg-notifications-launcher')) {
            const button = document.createElement('button');
            button.type = 'button';
            button.id = 'zg-notifications-launcher';
            button.setAttribute('aria-label', 'Notifiche e promemoria');
            button.setAttribute('aria-haspopup', 'dialog');
            button.setAttribute('aria-controls', 'zg-notifications-dialog');
            button.innerHTML = `${bellIcon()}<span>Notifiche</span>`;
            button.onclick = openNotificationSettings;
            document.body.appendChild(button);
        }
        const launcher = document.getElementById('zg-notifications-launcher');
        if (launcher) {
            let host = notificationHost();
            if (!host) {
                host = document.getElementById('zg-notifications-toolbar');
                if (!host) {
                    host = document.createElement('div');
                    host.id = 'zg-notifications-toolbar';
                    document.body.prepend(host);
                }
            }
            if (launcher.parentElement !== host) host.appendChild(launcher);
            if (host.id !== 'zg-notifications-toolbar') document.getElementById('zg-notifications-toolbar')?.remove();
        }
        updateNotificationControls();
    }

    function visible(element) {
        return Boolean(element) && (typeof element.getClientRects !== 'function' || element.getClientRects().length > 0);
    }

    function notificationHost() {
        const mobile = document.querySelector('[data-zg-notifications-host="mobile"]');
        // Mobile header is fixed on top of the page: never leave the bell behind it.
        if (window.innerWidth <= 768 && visible(mobile)) return mobile;
        const desktop = document.querySelector('[data-zg-notifications-host="desktop"]');
        if (visible(desktop)) return desktop;
        if (visible(mobile)) return mobile;
        const header = document.querySelector('header > div') || document.querySelector('header');
        return visible(header) ? header : null;
    }

    function bellIcon() {
        return '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9"/><path d="M10 21h4"/></svg>';
    }

    function openNotificationSettings() {
        addClockControls();
        const dialog = document.getElementById('zg-notifications-dialog');
        if (!dialog || !state?.enabled) return;
        if (!dialog.open) dialog.showModal();
    }

    function updateNotificationControls() {
        const dialog = document.getElementById('zg-notifications-dialog');
        if (!dialog) return;
        const active = Boolean(localStorage.getItem(TOKEN)) && !localStorage.getItem(DISABLED) && Notification.permission === 'granted';
        const status = document.getElementById('zg-notifications-status');
        status.textContent = active ? 'Attive' : 'Disattivate';
        status.dataset.active = String(active);
        const enableButton = document.getElementById('zg-firebase-enable');
        enableButton.textContent = active ? 'Disattiva su questo browser' : 'Attiva notifiche';
        enableButton.disabled = uiBusy;
        const permission = document.getElementById('zg-notifications-permission');
        permission.textContent = Notification.permission === 'denied'
            ? 'Il browser ha bloccato le notifiche. Consenti le notifiche nelle impostazioni del sito e riprova.'
            : 'Questa preferenza riguarda solo il browser che stai usando.';
        const muted = Boolean(state?.muted);
        const clockStatus = document.getElementById('zg-clock-status');
        clockStatus.textContent = muted ? 'Sospesi per oggi' : 'Attivi';
        clockStatus.dataset.active = String(!muted);
        const mute = document.getElementById('zg-clock-mute');
        mute.textContent = muted ? 'Promemoria sospesi per oggi' : 'Non ricordare pi\u00f9 per oggi';
        mute.disabled = uiBusy || muted;
        document.getElementById('zg-clock-push-actions').hidden = !clockReminder || muted;
        dialog.querySelectorAll('[data-zg-snooze]').forEach(button => { button.disabled = uiBusy; });
        dialog.setAttribute('aria-busy', String(uiBusy));
    }

    async function runNotificationAction(action) {
        if (uiBusy) return;
        uiBusy = true;
        const feedback = document.getElementById('zg-notifications-feedback');
        feedback.hidden = false;
        feedback.dataset.error = 'false';
        feedback.textContent = 'Salvataggio in corso...';
        updateNotificationControls();
        try {
            feedback.textContent = await action();
        } catch (error) {
            console.error('[Firebase]', error.message);
            feedback.dataset.error = 'true';
            feedback.textContent = error.message;
        } finally {
            uiBusy = false;
            updateNotificationControls();
        }
    }

    function showClockActions(data) {
        if (!Number.isFinite(Date.parse(data.expires_at)) || Date.parse(data.expires_at) <= Date.now() || state?.muted) return;
        clockReminder = data;
        openNotificationSettings();
    }

    function reportError(error) {
        console.error('[Firebase]', error.message);
        addNotificationStyle();
        let notice = document.getElementById('zg-notifications-background-error');
        if (!notice) {
            notice = document.createElement('p');
            notice.id = 'zg-notifications-background-error';
            notice.setAttribute('role', 'status');
            notice.setAttribute('aria-live', 'polite');
            document.body.prepend(notice);
        }
        const message = `Notifiche temporaneamente non disponibili: ${error.message}`;
        if (notice.textContent !== message) notice.textContent = message;
    }

    function clearBackgroundError() {
        document.getElementById('zg-notifications-background-error')?.remove();
    }

    window.ZGFirebase = {
        ready: () => serialize(refresh),
        enabled: () => Boolean(state?.enabled),
        enable,
        disable: () => serialize(async () => {
            await unregister();
            localStorage.setItem(DISABLED, '1');
            updateNotificationControls();
        }),
        active: () => Boolean(localStorage.getItem(TOKEN)),
        openSettings: openNotificationSettings,
        clockAction
    };
    const signOut = db.auth.signOut.bind(db.auth);
    db.auth.signOut = async (...args) => {
        try { await serialize(unregister); } catch (error) { return { error }; }
        return signOut(...args);
    };
    db.auth.onAuthStateChange(() => {
        setTimeout(() => serialize(refresh).catch(reportError), 0);
    });
    window.addEventListener('focus', () => serialize(refresh).catch(reportError));
    const placeControls = () => {
        if (state?.enabled) addClockControls();
    };
    window.addEventListener('zgNotificationHostReady', placeControls);
    window.addEventListener('resize', placeControls);
    navigator.serviceWorker?.addEventListener('message', event => {
        if (event.data?.type === 'ZG_CLOCK_PUSH' && event.data.data?.employee_id === state?.employee_id) {
            showClockActions(event.data.data);
        }
    });
    const domReady = document.readyState === 'loading'
        ? new Promise(resolve => document.addEventListener('DOMContentLoaded', resolve, { once: true }))
        : Promise.resolve();
    domReady.then(() => serialize(refresh)).then(() => {
        const params = new URLSearchParams(location.search);
        if (params.get('push_stage') && state?.enabled) showClockActions({
            stage: params.get('push_stage'), expires_at: params.get('push_expires')
        });
        else promptIfDisabled();
    }).catch(reportError);

    // Ask once per browser session, so navigating between pages does not reopen the dialog.
    function promptIfDisabled() {
        if (!state?.enabled || !('Notification' in window) || document.getElementById('loginForm')) return;
        const active = Boolean(localStorage.getItem(TOKEN)) && !localStorage.getItem(DISABLED) && Notification.permission === 'granted';
        if (active || sessionStorage.getItem(PROMPTED)) return;
        sessionStorage.setItem(PROMPTED, '1');
        openNotificationSettings();
    }
})();
