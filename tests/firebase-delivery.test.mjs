import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
import test from 'node:test';
import { firebaseMessage } from '../supabase/functions/unified-push/message.ts';

test('Dispatcher: autenticazione, dispositivi multipli, retry senza duplicare e annullamenti', async () => {
    const source = (await readFile(new URL('../supabase/functions/unified-push/index.ts', import.meta.url), 'utf8'))
        .replace(/^import .*;\n/gm, '');
    const javascript = (await import('node:module')).stripTypeScriptTypes(source);
    const job = { id: 'job', user_id: 'owner', kind: 'task', entity_id: 'task', payload: {},
        expires_at: new Date(Date.now() + 3600_000).toISOString(), lease_id: 'lease',
        sent_tokens: [], attempts: 1, status: 'sending' };
    const tables = {
        push_outbox: [job],
        android_push_tokens: [{ token: 'bad', user_id: 'owner' }, { token: 'good', user_id: 'owner' }],
        ios_push_tokens: [],
        admin_android_push_tokens: [{ token: 'admin-only', user_id: 'owner' }],
        web_push_tokens: [{ token: 'expired', user_id: 'owner' }]
    };
    let valid = true;
    const calls = [];
    const db = {
        rpc: async name => ({ data: name === 'claim_push_jobs' ? [{ ...job }] : valid }),
        from(table) {
            const filters = [];
            let update, deleting = false;
            const run = () => {
                const rows = tables[table].filter(row => filters.every(([key, value]) => row[key] === value));
                if (update) rows.forEach(row => Object.assign(row, update));
                if (deleting) tables[table] = tables[table].filter(row => !rows.includes(row));
                return { data: rows };
            };
            const query = {
                select: () => query,
                eq: (key, value) => { filters.push([key, value]); return query; },
                update: values => { update = values; return query; },
                delete: () => { deleting = true; return query; },
                maybeSingle: async () => ({ data: run().data[0] ?? null }),
                then: (resolve, reject) => Promise.resolve(run()).then(resolve, reject)
            };
            return query;
        }
    };
    let handler;
    let failFirst = true;
    vm.runInNewContext(javascript, {
        Deno: { serve: value => { handler = value; } }, createClient: () => db,
        requiredEnv: () => 'expected-secret',
        sameSecret: async (a, b) => a === b,
        firebaseSender: async () => async message => {
            calls.push(message.token);
            if (message.token === 'bad' && failFirst) throw new Error('Synthetic FCM failure');
            return message.token === 'expired' ? 'unregistered' : 'sent';
        },
        firebaseMessage, Request, Response, Date, console: { warn() {}, error() {} }
    });
    assert.equal((await handler(new Request('https://local.test', { method: 'POST' }))).status, 401);
    assert.deepEqual(calls, []);
    const request = () => new Request('https://local.test', { method: 'POST', headers: { 'x-request-push-secret': 'expected-secret' } });
    assert.equal((await handler(request())).status, 502);
    assert.deepEqual(calls, ['bad', 'good', 'expired'], 'Un dispositivo guasto non blocca gli altri');
    assert.equal(job.status, 'pending');
    assert.deepEqual(Array.from(job.sent_tokens), ['good', 'expired']);
    assert.equal(tables.web_push_tokens.length, 0, 'Token scaduti rimossi');
    calls.length = 0;
    failFirst = false;
    job.status = 'sending';
    job.attempts++;
    assert.equal((await handler(request())).status, 200);
    assert.deepEqual(calls, ['bad'], 'Ritenta solo il dispositivo fallito');
    assert.equal(job.status, 'sent');
    calls.length = 0;
    job.status = 'sending';
    job.sent_tokens = [];
    valid = false;
    await handler(request());
    assert.equal(job.status, 'cancelled');
    assert.deepEqual(calls, [], 'Timbrature/destinatari aggiornati prima della consegna annullano il job');
    valid = true;
    job.kind = 'admin_request';
    job.status = 'sending';
    job.sent_tokens = [];
    await handler(request());
    assert.deepEqual(calls, ['admin-only'], 'Richieste amministratori mai inviate ai dispositivi dipendenti, iOS o web');
});

test('Service worker: destinatario, scadenza, dedup dopo chiusura e click', async () => {
    const source = await readFile(new URL('../firebase-sw.js', import.meta.url), 'utf8');
    const settings = new Map();
    const handlers = new Map();
    const notifications = [];
    const opened = [];
    let background;
    const indexedDB = {
        open() {
            const request = {};
            const db = {
                close() {}, createObjectStore() {},
                transaction() {
                    const tx = {
                        objectStore: () => ({
                            get(key) { const req = { result: settings.get(key) }; queueMicrotask(() => tx.oncomplete()); return req; },
                            put(value, key) { settings.set(key, value); const req = { result: key }; queueMicrotask(() => tx.oncomplete()); return req; }
                        })
                    };
                    return tx;
                }
            };
            request.result = db;
            queueMicrotask(() => { request.onupgradeneeded?.(); request.onsuccess(); });
            return request;
        }
    };
    vm.runInNewContext(source, {
        importScripts() {}, indexedDB, URL, Date,
        self: {
            ZGFirebaseConfig: { sdkVersion: 'test', firebase: {} },
            location: { origin: 'https://local.test' },
            addEventListener: (type, handler) => handlers.set(type, handler),
            registration: {
                showNotification: async (title, options) => notifications.push({ title, ...options }),
                getNotifications: async () => []
            },
            clients: { matchAll: async () => [], openWindow: async url => opened.push(url) }
        },
        firebase: { initializeApp() {}, messaging: () => ({ onBackgroundMessage: fn => { background = fn; } }) }
    });

    test('Client web: consenso, token autenticato, revoca prima del logout e disattivazione persistente', async () => {
        const source = await readFile(new URL('../firebase-web.js', import.meta.url), 'utf8');
        const storage = new Map();
        const elements = new Map();
        const calls = [];
        let loggedIn = true;
        let failRevoke = false;
        let failClock = false;
        let failWorkerUpdate = false;
        let logouts = 0;
        let alerts = 0;
        const listeners = new Map();
        let desktopHost, mobileHost;
        const makeElement = () => ({
            style: {}, dataset: {}, disabled: false, hidden: false,
            setAttribute() {}, addEventListener() {}, focus() {},
            close() { this.open = false; },
            showModal() { this.open = true; },
            querySelector: () => makeElement(),
            querySelectorAll: () => [],
            appendChild(element) {
                element.parentElement = this;
                if (element.id) elements.set(element.id, element);
            },
            set innerHTML(html) {
                for (const match of html.matchAll(/id="([^"]+)"/g)) {
                    if (!elements.has(match[1])) {
                        const element = makeElement();
                        element.id = match[1];
                        elements.set(match[1], element);
                    }
                }
            },
            remove() { elements.delete(this.id); }
        });
        const document = {
            getElementById: id => elements.get(id),
            querySelector: selector => selector === '[data-zg-notifications-host="desktop"]' ? desktopHost
                : selector === '[data-zg-notifications-host="mobile"]' ? mobileHost : null,
            createElement: makeElement,
            head: { appendChild: element => { if (element.id) elements.set(element.id, element); queueMicrotask(() => element.onload?.()); } },
            body: {
                appendChild: element => { if (element.id) elements.set(element.id, element); },
                prepend: element => { if (element.id) elements.set(element.id, element); }
            }
        };
        const db = {
            auth: {
                getSession: async () => ({ data: { session: loggedIn ? { user: { id: 'auth-user' } } : null } }),
                onAuthStateChange() {},
                signOut: async () => { logouts++; loggedIn = false; return { error: null }; }
            },
            rpc: async (name, args) => {
                calls.push({ name, args });
                if (name === 'push_client_state') return { data: { enabled: true, employee_id: 'employee', muted: false } };
                if (name === 'unregister_web_push_token' && failRevoke) return { error: { message: 'Synthetic revoke failure' } };
                if (name === 'clock_push_action' && failClock) return { error: { message: 'Synthetic clock failure' } };
                return { data: null };
            }
        };
        const registration = {
            update: async () => {
                if (failWorkerUpdate) throw new Error('Service worker notifiche non pronto.');
            },
            pushManager: { getSubscription: async () => null },
            active: { postMessage: (data, ports) => ports[0].postMessage({ ok: true }) },
            getNotifications: async () => []
        };
        const navigator = { serviceWorker: {
            getRegistration: async () => registration, getRegistrations: async () => [registration], addEventListener() {}
        } };
        const Notification = { permission: 'default', requestPermission: async () => { Notification.permission = 'granted'; return 'granted'; } };
        const messaging = () => ({
            onMessage() {},
            getToken: async () => 'synthetic-firebase-web-token',
            deleteToken: async () => {}
        });
        messaging.isSupported = async () => true;
        const window = {
            supabaseClient: db, innerWidth: 1280,
            addEventListener: (name, handler) => listeners.set(name, handler),
            alert() { alerts++; }, dispatchEvent() {},
            Notification,
            ZGFirebaseConfig: { sdkVersion: 'test', firebase: {}, vapidKey: 'public-key' }
        };
        const localStorage = {
            getItem: key => storage.get(key) ?? null,
            setItem: (key, value) => storage.set(key, value),
            removeItem: key => storage.delete(key)
        };
        class MessageChannel {
            constructor() {
                this.port1 = { close() {}, onmessage: null };
                this.port2 = { postMessage: data => queueMicrotask(() => this.port1.onmessage({ data })) };
            }
        }
        vm.runInNewContext(source, {
            window, document, navigator, Notification, localStorage, MessageChannel,
            sessionStorage: { getItem: () => '1' },
            firebase: { apps: [], initializeApp() {}, messaging },
            location: { href: 'https://local.test/pannello-utente.html', search: '' },
            URL, URLSearchParams, Date, setTimeout, clearTimeout,
            console: { error() {} }
        });
        await window.ZGFirebase.ready();
        assert.equal(window.ZGFirebase.enabled(), true);
        assert.ok(elements.has('zg-firebase-enable'));
        assert.ok(elements.has('zg-notifications-launcher'));
        const launcher = elements.get('zg-notifications-launcher');
        desktopHost = makeElement();
        listeners.get('zgNotificationHostReady')();
        assert.equal(launcher.parentElement, desktopHost, 'Campanella nel pannello, non fuori dal contenuto');
        assert.equal(elements.has('zg-notifications-toolbar'), false, 'Toolbar provvisoria rimossa');
        window.innerWidth = 390;
        mobileHost = makeElement();
        listeners.get('zgNotificationHostReady')();
        assert.equal(launcher.parentElement, mobileHost, 'Header mobile creato dopo Firebase: campanella trasferita');
        window.innerWidth = 1280;
        listeners.get('resize')();
        assert.equal(launcher.parentElement, desktopHost, 'Ritorno desktop senza duplicare la campanella');
        elements.set('loginForm', makeElement());
        elements.delete('zg-notifications-launcher');
        await window.ZGFirebase.ready();
        assert.equal(elements.has('zg-notifications-launcher'), false, 'Nessuna campanella durante il login');
        elements.delete('loginForm');
        await window.ZGFirebase.ready();
        assert.equal(elements.get('zg-notifications-launcher').parentElement, desktopHost);
        window.ZGFirebase.openSettings();
        assert.equal(elements.get('zg-notifications-dialog').open, true);
        assert.equal(elements.get('zg-notifications-status').textContent, 'Disattivate');
        assert.equal(calls.some(call => call.name === 'register_web_push_token'), false, 'Nessun consenso implicito');
        await window.ZGFirebase.enable();
        assert.equal(window.ZGFirebase.active(), true);
        assert.equal(elements.get('zg-notifications-status').textContent, 'Attive');
        elements.get('zg-notifications-dialog').close();
        failWorkerUpdate = true;
        for (let attempt = 0; attempt < 3; attempt++) {
            listeners.get('focus')();
            await assert.rejects(window.ZGFirebase.ready(), /notifiche non pronto/);
        }
        assert.equal(alerts, 0, 'Il controllo al focus non apre alert che riattivano il focus');
        assert.equal(elements.get('zg-notifications-dialog').open, false, 'Nessuna modal automatica per errori in background');
        assert.equal(elements.get('zg-notifications-background-error').textContent,
            'Notifiche temporaneamente non disponibili: Service worker notifiche non pronto.');
        failWorkerUpdate = false;
        await window.ZGFirebase.ready();
        assert.equal(elements.has('zg-notifications-background-error'), false, 'Il controllo riuscito rimuove l’avviso');
        window.ZGFirebase.openSettings();
        failClock = true;
        await elements.get('zg-clock-mute').onclick();
        assert.equal(elements.get('zg-notifications-feedback').dataset.error, 'true');
        assert.equal(elements.get('zg-notifications-feedback').textContent, 'Synthetic clock failure');
        assert.equal(elements.get('zg-clock-mute').disabled, false, 'Errore: azione riprovabile');
        failClock = false;
        const mute = elements.get('zg-clock-mute').onclick();
        const duplicate = elements.get('zg-clock-mute').onclick();
        await Promise.all([mute, duplicate]);
        assert.equal(calls.filter(call => call.name === 'clock_push_action').length, 2, 'Niente doppio invio durante salvataggio');
        assert.equal(elements.get('zg-clock-mute').disabled, true);
        assert.equal(elements.get('zg-clock-status').textContent, 'Sospesi per oggi');
        const registrationCall = calls.find(call => call.name === 'register_web_push_token');
        assert.deepEqual(Object.keys(registrationCall.args), ['device_token'], 'Il client non sceglie il proprietario del token');
        failRevoke = true;
        assert.ok((await db.auth.signOut()).error);
        assert.equal(logouts, 0, 'Un errore revoca non finge un logout riuscito');
        assert.equal(window.ZGFirebase.active(), true);
        failRevoke = false;
        await window.ZGFirebase.disable();
        const count = calls.filter(call => call.name === 'register_web_push_token').length;
        await window.ZGFirebase.ready();
        assert.equal(window.ZGFirebase.active(), false);
        assert.equal(calls.filter(call => call.name === 'register_web_push_token').length, count, 'Focus/refresh non riattivano le notifiche disabilitate');
        await window.ZGFirebase.enable();
        assert.equal((await db.auth.signOut()).error, null);
        assert.equal(logouts, 1);
        assert.equal(window.ZGFirebase.active(), false);
        await window.ZGFirebase.ready();
        assert.equal(elements.has('zg-notifications-launcher'), false, 'Campanella rimossa dopo logout');
    });

    test('Pagina APK: errore notifiche iniziale e cambio sessione non bloccano il modulo o duplicano avvisi', async () => {
        const source = await readFile(new URL('../firebase-web.js', import.meta.url), 'utf8');
        const elements = new Map();
        const listeners = new Map();
        const errors = [];
        const notices = [];
        let authChanged;
        let failure = { message: 'Le notifiche non sono pronte.' };
        let alerts = 0;
        let announcements = 0;
        const publish = { disabled: false };
        elements.set('publish', publish);
        const element = () => ({
            setAttribute() {},
            remove() { elements.delete(this.id); },
            get textContent() { return this.text; },
            set textContent(value) { this.text = value; announcements++; }
        });
        const db = {
            auth: {
                getSession: async () => ({ data: { session: { user: { id: 'technician' } } } }),
                onAuthStateChange: handler => { authChanged = handler; },
                signOut: async () => ({ error: null })
            },
            rpc: async () => failure ? { error: failure } : { data: { enabled: false } }
        };
        const window = {
            supabaseClient: db,
            addEventListener: (name, handler) => listeners.set(name, handler),
            alert() { alerts++; },
            ZGPwa: { showToast() { throw new Error('Nessun toast ripetuto in background'); } }
        };
        vm.runInNewContext(source, {
            window,
            document: {
                readyState: 'complete',
                getElementById: id => elements.get(id),
                createElement: element,
                head: { appendChild: node => elements.set(node.id, node) },
                body: { prepend: node => { notices.push(node); elements.set(node.id, node); } }
            },
            navigator: {}, URLSearchParams,
            location: { href: 'https://local.test/Admin/pubblica-apk.html', search: '' },
            setTimeout, console: { error: (...args) => errors.push(args) }
        });
        await assert.rejects(window.ZGFirebase.ready(), error => /notifiche non sono pronte/.test(error.message));
        for (let attempt = 0; attempt < 3; attempt++) {
            listeners.get('focus')();
            authChanged();
            await new Promise(resolve => setTimeout(resolve, 0));
            await assert.rejects(window.ZGFirebase.ready(), error => /notifiche non sono pronte/.test(error.message));
        }
        assert.equal(alerts, 0);
        assert.equal(notices.length, 1);
        assert.equal(announcements, 1, 'Lo stesso errore non riannuncia continuamente il messaggio');
        assert.equal(publish.disabled, false, 'Pubblicazione APK indipendente dalle notifiche');
        assert.ok(errors.length > 0, 'Gli errori restano registrati, non vengono ignorati');
        failure = { message: 'Connessione notifiche non disponibile.' };
        listeners.get('focus')();
        await assert.rejects(window.ZGFirebase.ready(), error => /Connessione notifiche/.test(error.message));
        assert.equal(notices.length, 1, 'Un errore diverso aggiorna lo stesso avviso');
        assert.equal(announcements, 2);
        failure = null;
        await window.ZGFirebase.ready();
        assert.equal(elements.has('zg-notifications-background-error'), false);
    });
    let completion;
    handlers.get('message')({
        data: { type: 'ZG_FIREBASE_OWNER', owner: 'owner' }, ports: [{ postMessage() {} }],
        waitUntil: promise => { completion = promise; }
    });
    await completion;
    const data = { type: 'clock_reminder', employee_id: 'owner', entity_id: 'owner', event_id: 'event',
        stage: 'entry', day: '2026-10-26', expires_at: new Date(Date.now() + 3600_000).toISOString() };
    await background({ data: { ...data, employee_id: 'other' } });
    await background({ data: { ...data, expires_at: '2000-01-01T00:00:00Z' } });
    assert.equal(notifications.length, 0);
    await background({ data });
    await background({ data });
    assert.equal(notifications.length, 1, 'Il retry non ripropone una notifica gia vista');
    handlers.get('notificationclick')({
        notification: { data: notifications[0].data, close() {} },
        stopImmediatePropagation() {}, waitUntil: promise => { completion = promise; }
    });
    await completion;
    assert.equal(new URL(opened[0]).pathname, '/orari-dipendente.html');
    assert.equal(new URL(opened[0]).searchParams.get('push_stage'), 'entry');
    settings.set('employee', null);
    await background({ data: { ...data, event_id: 'event-after-logout' } });
    assert.equal(notifications.length, 1, 'Nessuna consegna dopo logout');
    settings.set('employee', 'owner');
    await background({ data:{...data,type:'communication',reason:'internal_thread',entity_id:'thread-test',event_id:'internal-test'} });
    assert.equal(notifications[1].title,'Comunicazione interna');
    assert.equal(new URL(notifications[1].data.url).pathname,'/comunicazioni-interne.html');
    assert.equal(new URL(notifications[1].data.url).searchParams.get('thread'),'thread-test');
});

test('Pagina APK: errore notifiche iniziale e cambio sessione non bloccano il modulo o duplicano avvisi', async () => {
    const source = await readFile(new URL('../firebase-web.js', import.meta.url), 'utf8');
    const elements = new Map();
    const listeners = new Map();
    const errors = [];
    const notices = [];
    let authChanged;
    let failure = { message: 'Le notifiche non sono pronte.' };
    let alerts = 0;
    let announcements = 0;
    const publish = { disabled: false };
    elements.set('publish', publish);
    const element = () => ({
        setAttribute() {},
        remove() { elements.delete(this.id); },
        get textContent() { return this.text; },
        set textContent(value) { this.text = value; announcements++; }
    });
    const db = {
        auth: {
            getSession: async () => ({ data: { session: { user: { id: 'technician' } } } }),
            onAuthStateChange: handler => { authChanged = handler; },
            signOut: async () => ({ error: null })
        },
        rpc: async () => failure ? { error: failure } : { data: { enabled: false } }
    };
    const window = {
        supabaseClient: db,
        addEventListener: (name, handler) => listeners.set(name, handler),
        alert() { alerts++; },
        ZGPwa: { showToast() { throw new Error('Nessun toast ripetuto in background'); } }
    };
    vm.runInNewContext(source, {
        window,
        document: {
            readyState: 'complete',
            getElementById: id => elements.get(id),
            createElement: element,
            head: { appendChild: node => elements.set(node.id, node) },
            body: { prepend: node => { notices.push(node); elements.set(node.id, node); } }
        },
        navigator: {}, URLSearchParams,
        location: { href: 'https://local.test/Admin/pubblica-apk.html', search: '' },
        setTimeout, console: { error: (...args) => errors.push(args) }
    });
    await assert.rejects(window.ZGFirebase.ready(), error => /notifiche non sono pronte/.test(error.message));
    for (let attempt = 0; attempt < 3; attempt++) {
        listeners.get('focus')();
        authChanged();
        await new Promise(resolve => setTimeout(resolve, 0));
        await assert.rejects(window.ZGFirebase.ready(), error => /notifiche non sono pronte/.test(error.message));
    }
    assert.equal(alerts, 0);
    assert.equal(notices.length, 1);
    assert.equal(announcements, 1, 'Lo stesso errore non riannuncia continuamente il messaggio');
    assert.equal(publish.disabled, false, 'Pubblicazione APK indipendente dalle notifiche');
    assert.ok(errors.length > 0, 'Gli errori restano registrati, non vengono ignorati');
    failure = { message: 'Connessione notifiche non disponibile.' };
    listeners.get('focus')();
    await assert.rejects(window.ZGFirebase.ready(), error => /Connessione notifiche/.test(error.message));
    assert.equal(notices.length, 1, 'Un errore diverso aggiorna lo stesso avviso');
    assert.equal(announcements, 2);
    failure = null;
    await window.ZGFirebase.ready();
    assert.equal(elements.has('zg-notifications-background-error'), false);
});

test('Client web: consenso, token autenticato, revoca prima del logout e disattivazione persistente', async () => {
    const source = await readFile(new URL('../firebase-web.js', import.meta.url), 'utf8');
    const storage = new Map();
    const elements = new Map();
    const calls = [];
    let loggedIn = true;
    let failRevoke = false;
    let logouts = 0;
    const document = {
        getElementById: id => elements.get(id),
        createElement: () => ({ style: {}, appendChild() {}, remove() { elements.delete(this.id); } }),
        head: { appendChild: element => queueMicrotask(() => element.onload()) },
        body: { appendChild: element => { if (element.id) elements.set(element.id, element); } }
    };
    const db = {
        auth: {
            getSession: async () => ({ data: { session: loggedIn ? { user: { id: 'auth-user' } } : null } }),
            onAuthStateChange() {},
            signOut: async () => { logouts++; loggedIn = false; return { error: null }; }
        },
        rpc: async (name, args) => {
            calls.push({ name, args });
            if (name === 'push_client_state') return { data: { enabled: true, employee_id: 'employee', muted: false } };
            if (name === 'unregister_web_push_token' && failRevoke) return { error: { message: 'Synthetic revoke failure' } };
            return { data: null };
        }
    };
    const registration = {
        update: async () => {},
        pushManager: { getSubscription: async () => null },
        active: { postMessage: (data, ports) => ports[0].postMessage({ ok: true }) },
        getNotifications: async () => []
    };
    const navigator = { serviceWorker: {
        getRegistration: async () => registration, getRegistrations: async () => [registration], addEventListener() {}
    } };
    const Notification = { permission: 'default', requestPermission: async () => { Notification.permission = 'granted'; return 'granted'; } };
    const messaging = () => ({
        onMessage() {},
        getToken: async () => 'synthetic-firebase-web-token',
        deleteToken: async () => {}
    });
    messaging.isSupported = async () => true;
    const window = {
        supabaseClient: db, addEventListener() {}, alert() {}, dispatchEvent() {},
        Notification,
        ZGFirebaseConfig: { sdkVersion: 'test', firebase: {}, vapidKey: 'public-key' }
    };
    const localStorage = {
        getItem: key => storage.get(key) ?? null,
        setItem: (key, value) => storage.set(key, value),
        removeItem: key => storage.delete(key)
    };
    class MessageChannel {
        constructor() {
            this.port1 = { close() {}, onmessage: null };
            this.port2 = { postMessage: data => queueMicrotask(() => this.port1.onmessage({ data })) };
        }
    }
    vm.runInNewContext(source, {
        window, document, navigator, Notification, localStorage, MessageChannel,
        firebase: { apps: [], initializeApp() {}, messaging },
        location: { href: 'https://local.test/pannello-utente.html', search: '' },
        URL, URLSearchParams, Date, setTimeout, clearTimeout,
        console: { error() {} }
    });
    await window.ZGFirebase.ready();
    assert.equal(window.ZGFirebase.enabled(), true);
    assert.ok(elements.has('zg-firebase-enable'));
    assert.equal(calls.some(call => call.name === 'register_web_push_token'), false, 'Nessun consenso implicito');
    await window.ZGFirebase.enable();
    assert.equal(window.ZGFirebase.active(), true);
    const registrationCall = calls.find(call => call.name === 'register_web_push_token');
    assert.deepEqual(Object.keys(registrationCall.args), ['device_token'], 'Il client non sceglie il proprietario del token');
    failRevoke = true;
    assert.ok((await db.auth.signOut()).error);
    assert.equal(logouts, 0, 'Un errore revoca non finge un logout riuscito');
    assert.equal(window.ZGFirebase.active(), true);
    failRevoke = false;
    await window.ZGFirebase.disable();
    const count = calls.filter(call => call.name === 'register_web_push_token').length;
    await window.ZGFirebase.ready();
    assert.equal(window.ZGFirebase.active(), false);
    assert.equal(calls.filter(call => call.name === 'register_web_push_token').length, count, 'Focus/refresh non riattivano le notifiche disabilitate');
    await window.ZGFirebase.enable();
    assert.equal((await db.auth.signOut()).error, null);
    assert.equal(logouts, 1);
    assert.equal(window.ZGFirebase.active(), false);
});
