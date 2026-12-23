import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const source = await readFile(new URL('../verification-uppercase.js', import.meta.url), 'utf8');
const context = vm.createContext({ Event });
vm.runInContext(source, context);
const uppercase = context.VerificationUppercase;

test('La digitazione e il testo incollato conservano la posizione anche con espansioni Unicode', () => {
    const element = {
        value: 'via ßole è', selectionStart: 5, selectionEnd: 8,
        setSelectionRange(start, end) { this.selectionStart = start; this.selectionEnd = end; }
    };
    uppercase.input(element);
    assert.equal(element.value, 'VIA SSOLE È');
    assert.equal(element.selectionStart, 6);
    assert.equal(element.selectionEnd, 9);
});

test('Le composizioni IME aggiornano il modello solo dopo la conversione', () => {
    const listeners = {};
    const container = { addEventListener(type, callback, capture) { assert.equal(capture, true); listeners[type] = callback; } };
    let updated = '';
    const element = {
        value: 'città', selectionStart: 5, selectionEnd: 5,
        matches() { return true; },
        setSelectionRange(start, end) { this.selectionStart = start; this.selectionEnd = end; },
        dispatchEvent(event) { listeners.input({ target: this, isComposing: false }); updated = this.value; assert.equal(event.bubbles, true); }
    };
    uppercase.bind(container, 'input');
    let stopped = false;
    listeners.input({ target: element, isComposing: true, stopImmediatePropagation() { stopped = true; } });
    assert.equal(stopped, true);
    assert.equal(element.value, 'città');
    listeners.compositionend({ target: element });
    assert.equal(updated, 'CITTÀ');
});

test('La conversione selettiva non altera identificativi, enum e storico originale', () => {
    const original = { cliente_id: 'aB-cD', settore: 'azienda', nome: 'Già', indirizzo: 'Via Roma' };
    const converted = uppercase.fields(original, ['nome', 'indirizzo']);
    assert.equal(converted.nome, 'GIÀ');
    assert.equal(converted.indirizzo, 'VIA ROMA');
    assert.equal(converted.cliente_id, 'aB-cD');
    assert.equal(converted.settore, 'azienda');
    assert.equal(original.nome, 'Già');
});

test('Importazione rapida converte divisori e marca senza alterare il tipo interno', async () => {
    const page = await readFile(new URL('../scheda-verifica-rapida.html', import.meta.url), 'utf8');
    const start = page.indexOf('    function _parseRows(');
    const end = page.indexOf('    function esportaExcel()', start);
    assert.ok(start !== -1 && end > start);
    vm.runInContext(page.slice(start, end), context);
    const rows = context._parseRows([['---', 'Piano è'], [1, 'cucina', 'BTicino', '2', 'xy', 'ok']], 0);
    assert.equal(rows[0].tipo, 'divisore');
    assert.equal(rows[0].testo, 'PIANO È');
    assert.equal(rows[1].marca, 'BTICINO');
    assert.equal(rows[1].ubicazione, 'CUCINA');
    assert.equal(rows[1].codice, 'XY');
    assert.equal(rows[1].esito, 'OK');
});
