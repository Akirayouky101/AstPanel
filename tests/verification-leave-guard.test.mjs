import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import vm from 'node:vm';

const source = await readFile(new URL('../verification-leave-guard.js', import.meta.url), 'utf8');

function setup() {
    let beforeUnload;
    let confirmed = false;
    let prompts = 0;
    const window = {
        addEventListener(type, handler) { assert.equal(type, 'beforeunload'); beforeUnload = handler; },
        confirm() { prompts++; return confirmed; }
    };
    const context = vm.createContext({ window });
    vm.runInContext(source, context);
    const form = { text: '' };
    const guard = window.VerificationLeaveGuard.create(() => form);
    function unload() {
        const event = { prevented: false, returnValue: undefined, preventDefault() { this.prevented = true; } };
        beforeUnload(event);
        return event;
    }
    return { form, guard, unload, allow: () => { confirmed = true; }, prompts: () => prompts };
}

test('Avvisa solo con modifiche non salvate e rispetta la risposta alla conferma', () => {
    const { form, guard, unload, allow, prompts } = setup();
    guard.start();
    assert.equal(unload().prevented, false);
    assert.equal(guard.confirmLeave(), true);
    form.text = 'LAVORO';
    assert.equal(unload().prevented, true);
    assert.equal(unload().returnValue, 'Ci sono modifiche non salvate.');
    assert.equal(guard.confirmLeave(), false);
    assert.equal(prompts(), 1);
    allow();
    assert.equal(guard.confirmLeave(), true);
    guard.stop();
    assert.equal(unload().prevented, false);
});

test('Il salvataggio conferma solo la versione inviata, non le modifiche successive', () => {
    const { form, guard, unload } = setup();
    guard.start();
    form.text = 'PRIMA';
    const saving = guard.capture();
    form.text = 'DOPO';
    guard.markSaved(saving);
    assert.equal(unload().prevented, true);
    guard.markSaved(guard.capture());
    assert.equal(unload().prevented, false);
    form.text = 'NUOVA MODIFICA';
    assert.equal(unload().prevented, true);
});
