import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const employee = new URL('../AndroidApp/app/src/main/', import.meta.url);
const admin = new URL('../AndroidAdminApp/app/src/main/', import.meta.url);

test('administrator intro preserves employee animation, timing and seasonal artwork', async () => {
    const [original, actual] = await Promise.all([
        readFile(new URL('java/it/zgimpianti/dipendenti/AppIntro.kt', employee), 'utf8'),
        readFile(new URL('java/it/zgimpianti/amministratori/AppIntro.kt', admin), 'utf8')
    ]);
    assert.equal(actual, original
        .replace('package it.zgimpianti.dipendenti', 'package it.zgimpianti.amministratori')
        .replaceAll('EmployeeColors', 'AdminColors')
        .replace('ZG DIPENDENTI', 'ZG AMMINISTRATORI'));
    for (const name of ['zg_official_logo.png', 'zg_official_logo_transparent.png', 'autumn_intro.png']) {
        const [expected, image] = await Promise.all([
            readFile(new URL(`res/drawable-nodpi/${name}`, employee)),
            readFile(new URL(`res/drawable-nodpi/${name}`, admin))
        ]);
        assert.deepEqual(image, expected, name);
    }
});

test('administrator seasonal palette stays identical to employee palette', async () => {
    const [original, actual] = await Promise.all([
        readFile(new URL('java/it/zgimpianti/dipendenti/EmployeeDesign.kt', employee), 'utf8'),
        readFile(new URL('java/it/zgimpianti/amministratori/AdminDesign.kt', admin), 'utf8')
    ]);
    const employeeColors = original.match(/internal object EmployeeColors \{[\s\S]*?\n\}/);
    const adminColors = actual.match(/internal object AdminColors \{[\s\S]*?\n\}/);
    assert.ok(employeeColors);
    assert.ok(adminColors);
    assert.equal(adminColors[0], employeeColors[0].replace('EmployeeColors', 'AdminColors'));
});
