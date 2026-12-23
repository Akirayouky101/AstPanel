import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const root = new URL('../', import.meta.url);
const dashboard = await readFile(new URL('admin-functional.html', root), 'utf8');
const css = await readFile(new URL('panel-layout.css', root), 'utf8');

test('le pagine amministrative della Dashboard caricano il layout prima degli script e offrono il ritorno', async () => {
    const separateApps = new Set(['Admin/index.html', 'pannello-utente.html', 'magazzino-operatore.html']);
    const targets = new Set([...dashboard.matchAll(/href="\/([^"]+\.html)"/g)].map(match => match[1]).concat([
        'Admin/gestione-lavorazioni.html', 'Admin/gestione-utenti.html'
    ]));
    for (const target of targets) {
        if (separateApps.has(target)) continue;
        const html = await readFile(new URL(target, root), 'utf8');
        const stylesheet = html.indexOf('href="/panel-layout.css"');
        assert.ok(stylesheet > 0 && stylesheet < html.indexOf('<script'), target);
        if (target === 'gestione-lavorazioni.html') continue;
        assert.match(html, /<nav class="panel-topbar"[^>]*><a href="\/admin-functional\.html">[^<]*<span[^>]*>←<\/span> Torna alla Dashboard<\/a><\/nav>/, target);
    }
});

test('il pulsante Tutte le lavorazioni apre direttamente la pagina completa', async () => {
    for (const target of ['admin-functional.html', 'admin-dashboard-v2.html']) {
        const html = await readFile(new URL(target, root), 'utf8');
        assert.match(html, /<a href="\/gestione-lavorazioni\.html\?vista=tutte"[^>]*>\s*<i[^>]*><\/i>\s*Tutte le lavorazioni\s*<\/a>/, target);
    }
});

test('i menu delle dashboard raggruppano i moduli senza duplicare le scorciatoie generiche', async () => {
    const v2 = await readFile(new URL('admin-dashboard-v2.html', root), 'utf8');
    const menus = [
        [
            dashboard.slice(dashboard.indexOf('<!-- Operatività -->'), dashboard.indexOf('<!-- Commerciale -->')),
            dashboard.slice(dashboard.indexOf('<!-- Commerciale -->'), dashboard.indexOf('<!-- Acquisti e magazzino -->')),
            dashboard.slice(dashboard.indexOf('<!-- Acquisti e magazzino -->'), dashboard.indexOf('<!-- Anagrafica -->'))
        ],
        [
            v2.slice(v2.indexOf('<!-- OPERATIVITÀ -->'), v2.indexOf('<!-- COMMERCIALE -->')),
            v2.slice(v2.indexOf('<!-- COMMERCIALE -->'), v2.indexOf('<!-- ACQUISTI E MAGAZZINO -->')),
            v2.slice(v2.indexOf('<!-- ACQUISTI E MAGAZZINO -->'), v2.indexOf('<!-- ANAGRAFICA -->'))
        ]
    ];
    for (const [operativo, commerciale, acquisti] of menus) {
        assert.match(operativo, /Operatività/);
        for (const page of ['gestione-lavorazioni.html', 'calendario-admin.html', 'gestione-richieste.html']) {
            assert.ok(operativo.includes(`href="/${page}"`), page);
        }
        for (const page of ['gestione-clienti.html', 'gestione-preventivi.html']) {
            assert.ok(commerciale.includes(`href="/${page}"`), page);
        }
        assert.match(acquisti, /Acquisti e magazzino/);
        for (const page of ['magazzino-prodotti.html', 'Admin/gestione-ordini-fornitori.html', 'Admin/gestione-resi-fornitori.html']) {
            assert.ok(acquisti.includes(`href="/${page}"`), page);
        }
    }
    assert.ok(menus[0][2].includes('href="/gestione-ordini-interni.html"'));
    for (const html of [dashboard, v2]) {
        for (const page of ['calendario-admin.html', 'comunicazioni.html']) {
            assert.equal([...html.matchAll(new RegExp(`href="/${page.replace('.', '\\.')}"`, 'g'))].length, 1, page);
        }
        for (const url of ['/gestione-lavorazioni.html?vista=scadute', '/calendario-admin.html?vista=oggi', '/gestione-richieste.html?vista=in_attesa']) {
            assert.ok(html.includes(`href="${url}"`), url);
        }
    }
    assert.match(dashboard, /onclick="openAllTasksModal\(\)"/);
});

test('le tre viste delle lavorazioni espongono il ritorno nella barra inferiore', async () => {
    const html = await readFile(new URL('gestione-lavorazioni.html', root), 'utf8');
    assert.doesNotMatch(html, /<nav class="panel-topbar"/);
    const list = html.slice(html.indexOf('<div id="task-list-page">'), html.indexOf('<main id="task-detail-page"'));
    const detail = html.slice(html.indexOf('                modal.innerHTML = `'), html.indexOf('                modal.querySelector(\'h1\')'));
    const edit = html.slice(html.indexOf('<div class="edit-only edit-actions panel-actionbar">'), html.indexOf('<!-- MODALE SELEZIONE ORDINE -->'));
    for (const section of [list, detail, edit]) {
        assert.match(section, /class="[^"]*\bpanel-actionbar(?: task-footer)?"[\s\S]*?<a class="panel-actionbar-link" href="\/admin-functional\.html">← Torna alla Dashboard<\/a>/);
    }
    for (const section of [detail, edit]) {
        assert.match(section, /class="[^"]*\bpanel-actionbar(?: task-footer)?"[^>]*>\s*<button[^>]*onclick="returnToTaskList\(\)"[^>]*>← Torna alle lavorazioni<\/button>\s*<a class="panel-actionbar-link"/);
    }
    assert.ok(detail.indexOf('<header class="detail-hero') < detail.indexOf('Torna alle lavorazioni'));
    assert.ok(edit.indexOf('Torna alle lavorazioni') < edit.indexOf('Torna alla Dashboard'));
    assert.ok(detail.indexOf('Torna alle lavorazioni') < detail.indexOf('Torna alla Dashboard'));
    assert.ok(detail.indexOf('Torna alla Dashboard') < detail.indexOf('id="edit-task-btn"'));
    assert.ok(edit.indexOf('Torna alla Dashboard') < edit.indexOf('Annulla'));
    assert.ok(edit.indexOf('Annulla') < edit.indexOf('Salva modifiche'));
});

test('dettaglio e modifica non riservano spazio ai contenitori delle altre viste', async () => {
    const html = await readFile(new URL('gestione-lavorazioni.html', root), 'utf8');
    assert.match(html, /html\.task-detail-active\s+\.task-mobile-nav,\s*html\.task-edit-active\s+\.task-main\s*\{\s*display:\s*none/);
});

test('la barra notifiche è nascosta nelle pagine interne, non nella Dashboard', async () => {
    assert.match(css, /#zg-notifications-toolbar,\s*#zg-notifications-launcher,\s*\[data-zg-notifications-host\]\s*\{\s*display:\s*none\s*!important/);
    assert.doesNotMatch(css, /#zg-notifications-(?:dialog|background-error)\s*[{,]/);
    assert.doesNotMatch(dashboard, /href="\/panel-layout\.css"/);
    assert.match(dashboard, /data-zg-notifications-host="desktop"/);
    const condomini = await readFile(new URL('Admin/gestione-condomini.html', root), 'utf8');
    assert.ok(condomini.indexOf('href="/panel-layout.css"') < condomini.indexOf('<script'));
});

test('il menu precedente resta raggiungibile dalla Dashboard e i filtri del calendario restano accessibili', async () => {
    for (const target of ['gestione-squadre.html', 'archivio-lavorazioni.html', 'note.html', 'qr-builder.html']) {
        assert.ok(dashboard.includes(`href="/${target}"`), target);
    }
    assert.match(dashboard, /data-apk-publisher class="hidden/);
    assert.match(dashboard, /data-verifiche-link hidden/);
    assert.match(css, /body > #sidebar, body > \.panel-navigation, \.panel-legacy-shell > #sidebar\s*\{\s*display:\s*none\s*!important/);
    assert.match(css, /#calendarSidebar\.mobile-open\s*\{\s*display:\s*flex\s*!important/);
    const calendar = await readFile(new URL('calendario-admin.html', root), 'utf8');
    assert.match(calendar, /onclick="toggleCalendarMenu\(\)"[^>]*>Calendari e filtri<\/button>/);
    assert.ok(calendar.includes('id="sidebarEmployees"'));
});
