import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';

const read = name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');

test('i vecchi accessi al calendario esterno non espongono importazione o chiamate remote', async () => {
    const [page, menu, service, modules] = await Promise.all([
        read('richieste-google-cal.html'), read('admin-functional.html'),
        read('integrations/google-calendar-service.js'), read('ASTIOS/ASTPanel/Models/AdminModels.swift')
    ]);
    assert.match(page, /url=\/calendario-admin\.html/);
    assert.doesNotMatch(page, /googleapis|gcal_conversioni|<script/i);
    assert.doesNotMatch(menu, /richieste-google-cal\.html/i);
    assert.doesNotMatch(modules, /Richieste Google Cal/);
    const window = {};
    runInNewContext(service, { window });
    assert.equal(await window.GoogleCalendarService.init(), false);
    await assert.rejects(window.GoogleCalendarService.syncTask({}), /disattivata/);
    assert.equal(window.GoogleCalendarService.isConfigured, false);
});

test('le notifiche email e WhatsApp non invocano il calendario esterno', async () => {
    const calls = [];
    const channel = name => ({
        init: async () => { calls.push(`${name}:init`); return true; },
        sendTaskConfirmation: async () => { calls.push(`${name}:confirm`); return { success: true }; },
        sendStatusUpdate: async () => { calls.push(`${name}:status`); },
        sendTaskCompletion: async () => { calls.push(`${name}:completion`); }
    });
    const window = {
        EmailService: channel('email'),
        WhatsAppService: channel('whatsapp'),
        get GoogleCalendarService() { throw new Error('calendario esterno invocato'); }
    };
    const document = { addEventListener() {} };
    runInNewContext(await read('integrations/notification-orchestrator.js'), {
        window, document, console: { log() {} }
    });
    const orchestrator = window.NotificationOrchestrator;
    await orchestrator.init();
    const client = { email: 'test@example.invalid', whatsapp_number: 'test', whatsapp_notifications_enabled: true };
    const task = { google_calendar_event_id: 'historical' };
    await orchestrator.sendTaskConfirmation(task, client);
    await orchestrator.sendStatusUpdate(task, client, 'in_corso');
    await orchestrator.sendTaskCompletion(task, client);
    assert.deepEqual(calls, ['email:init', 'whatsapp:init', 'email:confirm', 'whatsapp:confirm',
        'email:status', 'whatsapp:status', 'email:completion', 'whatsapp:completion']);
});

test('il preventivo apre il calendario senza creare task o movimenti', async () => {
    const html = await read('gestione-preventivi.html');
    const match = html.match(/async function creaLavorazione\(preventivoId\) \{[\s\S]*?\n        \}/);
    assert.ok(match);
    const context = { preventivi: [{ id: 'p1' }], window: { location: {} } };
    await runInNewContext(`(${match[0]})('p1')`, context);
    assert.equal(context.window.location.href, '/calendario-admin.html?preventivo_id=p1');
});

test('il vecchio backup web viene reindirizzato senza modificare il file storico', async () => {
    const config = JSON.parse(await read('vercel.json'));
    const path = '/gestione-lavorazioni-BACKUP.html';
    const route = config.routes.find(item => new RegExp(`^${item.src}$`).test(path));
    assert.equal(route.status, 302);
    assert.equal(route.headers.Location, '/calendario-admin.html');
});

test('la diagnostica non crea né cancella lavorazioni di prova', async () => {
    const page = await read('test-database-permissions.html');
    assert.match(page, /Test di scrittura disabilitato/);
    assert.doesNotMatch(page, /\.from\(['"]tasks['"]\)\s*\.insert/);
    assert.doesNotMatch(page, /\.from\(['"]tasks['"]\)\s*\.delete/);
});
