/* Imported by each existing worker so offline caches/scopes remain unchanged. */
importScripts('/firebase-config.js');

function firebaseOwner(value, write = false, key = 'employee') {
    return new Promise((resolve, reject) => {
        const opening = indexedDB.open('zg-firebase-owner', 1);
        opening.onupgradeneeded = () => opening.result.createObjectStore('settings');
        opening.onerror = () => reject(opening.error);
        opening.onsuccess = () => {
            const db = opening.result;
            const tx = db.transaction('settings', write ? 'readwrite' : 'readonly');
            const store = tx.objectStore('settings');
            const request = write ? store.put(value, key) : store.get(key);
            tx.oncomplete = () => { const result = request.result; db.close(); resolve(result); };
            tx.onerror = () => { db.close(); reject(tx.error); };
        };
    });
}

self.addEventListener('message', event => {
    if (event.data?.type !== 'ZG_FIREBASE_OWNER') return;
    event.waitUntil(firebaseOwner(event.data.owner, true)
        .then(async () => {
            if (!event.data.owner) {
                const notifications = await self.registration.getNotifications();
                notifications.filter(n => n.data?.zgFirebase).forEach(n => n.close());
            }
            event.ports[0]?.postMessage({ ok: true });
        })
        .catch(() => event.ports[0]?.postMessage({ ok: false })));
});

// Register before Firebase so its default click handler cannot override our scoped navigation.
self.addEventListener('notificationclick', event => {
    if (!event.notification.data?.zgFirebase) return;
    event.stopImmediatePropagation();
    event.notification.close();
    const data = event.notification.data;
    event.waitUntil((async () => {
        if (await firebaseOwner() !== data.employee_id) return;
        const url = new URL(data.url, self.location.origin);
        if (url.origin !== self.location.origin) return;
        const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
        const existing = windows.find(client => new URL(client.url).pathname === url.pathname);
        if (existing) {
            await existing.focus();
            if (data.type === 'clock_reminder') existing.postMessage({ type: 'ZG_CLOCK_PUSH', data });
            if (data.reason === 'internal_thread') existing.postMessage({ type:'ZG_INTERNAL_PUSH', data });
            return;
        }
        await self.clients.openWindow(url.href);
    })());
});

importScripts(`https://www.gstatic.com/firebasejs/${self.ZGFirebaseConfig.sdkVersion}/firebase-app-compat.js`);
importScripts(`https://www.gstatic.com/firebasejs/${self.ZGFirebaseConfig.sdkVersion}/firebase-messaging-compat.js`);
firebase.initializeApp(self.ZGFirebaseConfig.firebase);
firebase.messaging().onBackgroundMessage(async payload => {
    const data = payload.data;
    if (!data || !data.employee_id || await firebaseOwner() !== data.employee_id ||
        !Number.isFinite(Date.parse(data.expires_at)) || Date.parse(data.expires_at) <= Date.now()) return;
    if (data.event_id && await firebaseOwner(null, false, `seen:${data.event_id}`)) return;
    const content = data.type === 'communication' && data.reason === 'internal_thread'
        ? [data.notification_title || 'Comunicazione interna', data.notification_body || 'Hai un nuovo messaggio nella conversazione con l ufficio.', `/comunicazioni-interne.html?thread=${encodeURIComponent(data.entity_id)}`]
        : {
        request_response: ['Risposta alla tua richiesta', "L'ufficio ha aggiornato una tua richiesta.", '/pannello-utente.html?section=requests'],
        task: ['Aggiornamento lavorazioni', 'Controlla le lavorazioni assegnate.', '/giornaliero-dipendente.html'],
        communication: ['Nuova comunicazione', 'Hai una nuova comunicazione da leggere.', '/pannello-utente.html?section=communications'],
        approval: ['Aggiornamento preventivo', "E disponibile un aggiornamento dell'approvazione.", '/Admin/richiesta-preventivi-fornitori.html'],
        clock_reminder: ['Promemoria timbratura', 'Controlla ingresso, pausa o uscita.', '/orari-dipendente.html']
    }[data.type];
    if (!content) return;
    const url = new URL(content[2], self.location.origin);
    if (data.type === 'clock_reminder') {
        url.searchParams.set('push_stage', data.stage);
        url.searchParams.set('push_expires', data.expires_at);
    }
    await self.registration.showNotification(content[0], {
        body: content[1], icon: '/Admin/icons/icon-192x192.png', badge: '/Admin/icons/icon-192x192.png',
        tag: data.event_id, requireInteraction: data.reason === 'internal_thread',
        vibrate: data.reason === 'internal_thread' ? [180, 100, 180] : undefined,
        data: { ...data, zgFirebase: true, url: url.href }
    });
    if (data.event_id) await firebaseOwner(true, true, `seen:${data.event_id}`);
});
