import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
const migration = await readFile(new URL('../migrations/add-admin-app-access.sql', import.meta.url), 'utf8');
const grantMigration = await readFile(new URL('../migrations/admin-app-access-by-grant.sql', import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('App amministratori: consenso esplicito, ruoli, revoca, RLS e migrazione ripetibile', async () => {
    const db = new PGlite();
    try {
        await db.exec(`
            CREATE ROLE anon; CREATE ROLE authenticated;
            CREATE SCHEMA auth;
            CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
            GRANT USAGE ON SCHEMA auth TO anon, authenticated;
            CREATE TABLE users(id uuid PRIMARY KEY, auth_id uuid UNIQUE, ruolo text, stato text, nome text);
            GRANT ALL ON users TO anon, authenticated;
        `);
        const roles = ['tecnico', 'titolare', 'segreteria', 'admin', 'amministratore', 'dipendente', 'esterno', 'tecnico'];
        for (let n = 1; n <= roles.length; n++) {
            await db.query('INSERT INTO users VALUES($1,$1,$2,$3,$4)', [id(n), roles[n - 1], n === 8 ? 'sospeso' : 'attivo', `Utente ${n}`]);
        }
        await db.exec(migration);
        const actor = async (n, role = 'authenticated') => {
            await db.exec('RESET ROLE');
            await db.query("SELECT set_config('request.jwt.claim.sub', $1, false)", [n ? id(n) : '']);
            await db.exec(`SET ROLE ${role}`);
        };
        const bool = async name => (await db.query(`SELECT ${name}() AS allowed`)).rows[0].allowed;
        const grant = (n, enabled) => db.query('SELECT set_admin_app_access($1,$2)', [id(n), enabled]);
        for (const n of [1, 2, 3, 4, 5]) {
            await actor(n);
            assert.equal(await bool('can_manage_admin_app_access'), true);
            assert.equal(await bool('can_access_admin_app'), false, 'Nessun amministratore abilitato di default');
        }
        await actor(1);
        await grant(2, true);
        await actor(2);
        assert.equal(await bool('can_access_admin_app'), true);
        await actor(1);
        await grant(2, false);
        await actor(2);
        assert.equal(await bool('can_access_admin_app'), false, 'Revoca valida con lo stesso JWT');
        await actor(1);
        await grant(2, true);
        await assert.rejects(grant(6, true), /amministratori attivi/);
        await assert.rejects(grant(7, true), /amministratori attivi/);
        await assert.rejects(grant(8, true), /amministratori attivi/);
        await assert.rejects(grant(99, true), /non trovato/);
        await assert.rejects(grant(2, null), /obbligatoria/);
        await assert.rejects(db.exec('UPDATE admin_app_access SET enabled=false'), /permission denied/);
        for (const n of [6, 7, 8]) {
            await actor(n);
            assert.equal(await bool('can_access_admin_app'), false);
            assert.equal(await bool('can_manage_admin_app_access'), false);
            await assert.rejects(grant(1, true), /Permessi/);
            assert.equal((await db.query('SELECT * FROM admin_app_access')).rows.length, 0, 'Non legge abilitazioni altrui');
        }
        await actor(6);
        await assert.rejects(db.query("UPDATE users SET ruolo='tecnico' WHERE id=$1", [id(6)]), /Identita/);
        await assert.rejects(db.query('UPDATE users SET auth_id=$1 WHERE id=$2', [id(99), id(1)]), /Identita/);
        await assert.rejects(db.query("UPDATE users SET stato='attivo' WHERE id=$1", [id(8)]), /Identita/);
        await assert.rejects(db.exec('DELETE FROM users'), /pannello utenti/);
        await assert.rejects(db.query("INSERT INTO users VALUES($1,$1,'tecnico','attivo','No')", [id(99)]), /pannello utenti/);
        await db.query("UPDATE users SET nome='Nuovo nome' WHERE id=$1", [id(6)]);
        await actor(null, 'anon');
        assert.equal(await bool('can_access_admin_app'), false);
        await assert.rejects(grant(1, true), /permission denied/);
        await db.exec('RESET ROLE');
        await db.query("UPDATE users SET stato='sospeso' WHERE id=$1", [id(2)]);
        await actor(2);
        assert.equal(await bool('can_access_admin_app'), false, 'Sospensione blocca una precedente abilitazione');
        await db.exec('RESET ROLE');
        await db.query("UPDATE users SET stato='attivo',ruolo='dipendente' WHERE id=$1", [id(2)]);
        await actor(2);
        assert.equal(await bool('can_access_admin_app'), false, 'Cambio ruolo blocca una precedente abilitazione');
        await actor(1);
        await grant(2, false);
        await db.exec('RESET ROLE');
        await db.exec(migration);
        assert.equal((await db.query('SELECT enabled FROM admin_app_access WHERE user_id=$1', [id(2)])).rows[0].enabled, false);
        await db.exec('DELETE FROM users');
        assert.equal((await db.query('SELECT * FROM admin_app_access')).rows.length, 0, 'Eliminazione account pulisce le abilitazioni');
    } finally {
        await db.close();
    }
});

test('Flag assegna accesso completo e gestione ad altri utenti attivi senza cambiare ruolo web', async () => {
    const db = new PGlite();
    try {
        await db.exec(`
            CREATE ROLE anon; CREATE ROLE authenticated;
            CREATE SCHEMA auth;
            CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
            GRANT USAGE ON SCHEMA auth TO anon, authenticated;
            CREATE TABLE users(id uuid PRIMARY KEY, auth_id uuid UNIQUE, ruolo text, stato text, first_login boolean);
            GRANT ALL ON users TO anon, authenticated;
        `);
        for (const [n, role, status] of [[1, 'titolare', 'attivo'], [2, 'dipendente', 'attivo'],
            [3, 'dipendente', 'attivo'], [4, 'tecnico', 'sospeso'], [5, 'esterno', 'attivo']]) {
            await db.query('INSERT INTO users VALUES($1,$2,$3,$4,false)', [id(n), n === 5 ? null : id(n), role, status]);
        }
        await db.exec(migration);
        await db.exec(grantMigration);
        const actor = async n => {
            await db.exec('RESET ROLE');
            await db.query("SELECT set_config('request.jwt.claim.sub', $1, false)", [id(n)]);
            await db.exec('SET ROLE authenticated');
        };
        const grant = (n, enabled) => db.query('SELECT set_admin_app_access($1,$2)', [id(n), enabled]);
        const allowed = async () => (await db.query('SELECT can_access_admin_app() AS access, can_manage_admin_app_access() AS manage')).rows[0];
        await actor(2);
        assert.deepEqual(await allowed(), { access: false, manage: false });
        await assert.rejects(grant(2, true), /Permessi/);
        await actor(1);
        await grant(2, true);
        await assert.rejects(grant(4, true), /utenti attivi/);
        await assert.rejects(grant(5, true), /credenziali/);
        await actor(2);
        assert.deepEqual(await allowed(), { access: true, manage: true });
        assert.equal((await db.query('SELECT * FROM admin_app_access')).rows.length, 1);
        await grant(3, true);
        assert.equal((await db.query('SELECT updated_by FROM admin_app_access WHERE user_id=$1', [id(3)])).rows[0].updated_by, id(2));
        await db.exec('RESET ROLE');
        await db.query('UPDATE users SET first_login=true WHERE id=$1', [id(3)]);
        await actor(3);
        assert.deepEqual(await allowed(), { access: true, manage: false });
        await assert.rejects(grant(1, true), /Permessi/);
        await db.exec('RESET ROLE');
        await db.query('UPDATE users SET first_login=false WHERE id=$1', [id(3)]);
        await actor(3);
        await grant(2, false);
        await actor(2);
        assert.deepEqual(await allowed(), { access: false, manage: false });
        await assert.rejects(grant(2, true), /Permessi/);
        await actor(3);
        await grant(2, true);
        await db.exec('RESET ROLE');
        await db.query("UPDATE users SET stato='sospeso' WHERE id=$1", [id(2)]);
        await actor(2);
        assert.deepEqual(await allowed(), { access: false, manage: false });
        await actor(3);
        await grant(3, false);
        assert.deepEqual(await allowed(), { access: false, manage: false });
        await db.exec('RESET ROLE');
        await db.exec(grantMigration);
        assert.equal((await db.query('SELECT enabled FROM admin_app_access WHERE user_id=$1', [id(3)])).rows[0].enabled, false);
        assert.equal((await db.query('SELECT ruolo FROM users WHERE id=$1', [id(2)])).rows[0].ruolo, 'dipendente');
    } finally {
        await db.close();
    }
});
