import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const project = fileURLToPath(new URL('../ASTIOS/ZGDipendenti/ZGDipendenti.xcodeproj/project.pbxproj', import.meta.url));
const plist = JSON.parse(execFileSync('/usr/bin/plutil', ['-convert', 'json', '-o', '-', project], { encoding: 'utf8' }));
const attributes = plist.objects[plist.rootObject].attributes.TargetAttributes;
const target = Object.keys(attributes).find(id => plist.objects[id]?.name === 'ZGDipendenti');
assert.ok(target, 'Missing ZGDipendenti target attributes');
const capabilities = attributes[target].SystemCapabilities;

if (typeof capabilities === 'string') {
    // XcodeGen 2.45.x serializes nested target attributes as a Swift dictionary string.
    const text = readFileSync(project, 'utf8');
    const expression = /^\s*SystemCapabilities = "(?:\\.|[^"\\])*";$/gm;
    assert.equal([...text.matchAll(expression)].length, 1, 'Expected one generated capability dictionary');
    writeFileSync(project, text.replace(expression, [
        '\t\t\t\t\t\tSystemCapabilities = {',
        '\t\t\t\t\t\t\tcom.apple.Push = {',
        '\t\t\t\t\t\t\t\tenabled = 1;',
        '\t\t\t\t\t\t\t};',
        '\t\t\t\t\t\t};'
    ].join('\n')));
} else {
    assert.equal(Number(capabilities?.['com.apple.Push']?.enabled), 1, 'Missing Push capability');
}
