import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const root = new URL('../', import.meta.url);
const source = path => readFileSync(new URL(path, root), 'utf8');

test('Apple requests use dynamic session authorization, never recovery placeholders', () => {
    for (const path of [
        'ASTIOS/ASTPanel/Services/SupabaseService.swift',
        'ASTIOS/ZGDipendenti/Sources/EmployeeSupabaseService.swift'
    ]) {
        const headers = source(path).split('\n').filter(line => line.includes('forHTTPHeaderField: "Authorization"'));
        assert.ok(headers.length > 0, path);
        for (const header of headers) {
            assert.match(header, /setValue\("Bearer \\\((?:active\.accessToken|accessToken|session\.accessToken|token)\)"/, path);
        }
    }
});

test('Android HTTP requests carry the current session token', () => {
    for (const path of [
        'AndroidAdminApp/app/src/main/java/it/zgimpianti/amministratori/AdminRepository.kt',
        'AndroidApp/app/src/main/java/it/zgimpianti/dipendenti/data/VerificationRepository.kt'
    ]) {
        const code = source(path);
        assert.ok(code.includes('currentSessionOrNull()?.accessToken'), path);
        assert.ok(code.includes('setRequestProperty("Authorization", "Bearer $token")'), path);
        assert.ok(!code.includes('"******"'), path);
    }
});

test('Recovered Firebase and email functions parse and use runtime authorization', () => {
    for (const [path, token] of [
        ['supabase/functions/_shared/firebase.ts', 'accessToken.token'],
        ['supabase/functions/dynamic-responder/index.ts', 'RESEND_API_KEY']
    ]) {
        const code = source(path);
        assert.ok(code.includes('`Bearer ${' + token + '}`'), path);
        const result = spawnSync(process.execPath, ['--check', '--input-type=module'], {
            input: stripTypeScriptTypes(code), encoding: 'utf8'
        });
        assert.equal(result.status, 0, result.stderr);
    }
});

test('Generated iPhone project includes the image catalog and push signing configuration', () => {
    const projectPath = fileURLToPath(new URL('ASTIOS/ZGDipendenti/ZGDipendenti.xcodeproj/project.pbxproj', root));
    const result = spawnSync('plutil', ['-convert', 'json', '-o', '-', projectPath], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    const { objects, rootObject } = JSON.parse(result.stdout);
    const targets = objects[rootObject].attributes.TargetAttributes;
    assert.ok(Object.values(targets).some(target => Number(target.SystemCapabilities?.['com.apple.Push']?.enabled) === 1));
    const target = Object.values(objects).find(object =>
        object.isa === 'PBXNativeTarget' && object.name === 'ZGDipendenti');
    assert.ok(target);
    const configurations = objects[target.buildConfigurationList].buildConfigurations.map(id => objects[id]);
    assert.equal(configurations.length, 2);
    for (const configuration of configurations) {
        assert.equal(configuration.buildSettings.CODE_SIGN_ENTITLEMENTS, 'ZGDipendenti.entitlements');
    }
    const resources = Object.values(objects).filter(object => object.isa === 'PBXResourcesBuildPhase');
    assert.ok(resources.some(phase => phase.files.some(id =>
        objects[objects[id].fileRef]?.path === 'Assets.xcassets')));
});
