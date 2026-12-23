import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
const migration = await readFile(new URL('../migrations/add-verifiche-access.sql', import.meta.url), 'utf8');
const base = await readFile(new URL('../add-schede-verifica.sql', import.meta.url), 'utf8');
const groups = await readFile(new URL('../migrations/add-gruppi-schede.sql', import.meta.url), 'utf8');
const parents = await readFile(new URL('../migrations/add-parent-gruppi.sql', import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('Verifiche: autorizzazioni reali, revoca, concorrenza e migrazione ripetibile', async () => {
    const db = new PGlite();
    try {
        await db.exec(`
            CREATE ROLE anon; CREATE ROLE authenticated;
            CREATE SCHEMA auth;
            CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
            GRANT USAGE ON SCHEMA auth TO anon, authenticated;
            GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;
            CREATE TABLE public.users (id uuid PRIMARY KEY, auth_id uuid UNIQUE, ruolo text, stato text, nome text);
            GRANT ALL ON public.users TO authenticated;
        `);
        const roles = ['tecnico', 'titolare', 'segreteria', 'dipendente', 'dipendente', 'dipendente', 'esterno'];
        for (let n = 1; n <= roles.length; n++) {
            await db.query('INSERT INTO public.users(id,auth_id,ruolo,stato) VALUES ($1,$1,$2,$3)', [id(n), roles[n - 1], n === 6 ? 'sospeso' : 'attivo']);
        }
        await db.exec(base + groups + parents);
        // Simula anche policy legacy permissive che non devono poter aggirare il nuovo vincolo.
        await db.exec('CREATE POLICY old_groups_all ON gruppi_schede FOR ALL USING(true) WITH CHECK(true); GRANT ALL ON schede_verifica, gruppi_schede TO anon;');
        await db.exec(migration);
        async function actor(n, role = 'authenticated') {
            await db.exec('RESET ROLE');
            await db.query("SELECT set_config('request.jwt.claim.sub', $1, false)", [n ? id(n) : '']);
            await db.exec(`SET ROLE ${role}`);
        }
        const bool = async name => (await db.query(`SELECT public.${name}() AS result`)).rows[0].result;
        const count = async table => (await db.query(`SELECT count(*)::int AS n FROM public.${table}`)).rows[0].n;
        const grant = async (n, enabled) => db.query('SELECT public.set_verifiche_access($1,$2)', [id(n), enabled]);
        for (const n of [1, 2, 3]) {
            await actor(n);
            assert.equal(await bool('can_manage_verifiche_access'), true);
            assert.equal(await bool('can_access_verifiche'), false, 'Nessun ruolo ottiene accesso automatico');
            await grant(4, true);
        }
        await actor(5);
        assert.equal(await bool('can_manage_verifiche_access'), false);
        await assert.rejects(db.query("UPDATE users SET ruolo='tecnico' WHERE id=$1", [id(5)]), /Identita/);
        await assert.rejects(db.query('UPDATE users SET auth_id=$1 WHERE id=$2', [id(99), id(1)]), /Identita/);
        await assert.rejects(db.query("UPDATE users SET stato='attivo' WHERE id=$1", [id(6)]), /Identita/);
        await assert.rejects(db.query('UPDATE users SET id=$1 WHERE id=$2', [id(99), id(5)]), /Identita/);
        await assert.rejects(db.query("INSERT INTO users(id,auth_id,ruolo,stato) VALUES($1,$1,'tecnico','attivo')", [id(99)]), /pannello utenti/);
        await assert.rejects(db.query('DELETE FROM users WHERE id=$1', [id(5)]), /pannello utenti/);
        await db.query("UPDATE users SET nome='Marco' WHERE id=$1", [id(5)]);
        assert.equal((await db.query('SELECT nome FROM users WHERE id=$1', [id(5)])).rows[0].nome, 'Marco', 'Aggiornamenti non autorizzativi restano invariati');
        await assert.rejects(grant(5, true), /Solo Tecnico/);
        await assert.rejects(db.query('INSERT INTO verifiche_access(user_id,enabled) VALUES($1,true)', [id(5)]), /permission denied/);
        await assert.rejects(db.query('UPDATE verifiche_access SET enabled = true'), /permission denied/);
        await actor(4);
        assert.equal(await bool('can_access_verifiche'), true);
        await db.query('INSERT INTO gruppi_schede(id,nome) VALUES($1,$2)', [id(20), 'Edificio']);
        await db.query('INSERT INTO gruppi_schede(id,nome,parent_id) VALUES($1,$2,$3)', [id(21), 'Piano', id(20)]);
        await assert.rejects(db.query('UPDATE gruppi_schede SET parent_id=$1 WHERE id=$2', [id(21), id(20)]), /sottogruppo/);
        await db.query('INSERT INTO schede_verifica(id,luogo,righe,gruppo_id) VALUES($1,$2,$3,$4)', [id(30), 'A', '[{"ubicazione":"A","esito":"OK"}]', id(21)]);
        await db.query('INSERT INTO schede_verifica(id,luogo,righe) VALUES($1,$2,$3)', [id(31), 'B', '[{"ubicazione":"B","esito":"NON OK"}]']);
        assert.equal(await count('schede_verifica'), 2);
        for (const [n, role] of [[5, 'authenticated'], [null, 'anon']]) {
            await actor(n, role);
            assert.equal(await count('schede_verifica'), 0);
            assert.equal(await count('gruppi_schede'), 0);
            await assert.rejects(db.exec("INSERT INTO schede_verifica(luogo) VALUES('vietato')"), /row-level security/);
            await assert.rejects(db.exec("INSERT INTO gruppi_schede(nome) VALUES('vietato')"), /row-level security/);
            assert.equal((await db.query("UPDATE schede_verifica SET luogo='no' RETURNING id")).rows.length, 0);
            assert.equal((await db.query('DELETE FROM gruppi_schede RETURNING id')).rows.length, 0);
        }
        await actor(1);
        await grant(6, true);
        await assert.rejects(grant(7, true), /esterno/);
        await actor(6);
        assert.equal(await bool('can_access_verifiche'), false, 'Profilo sospeso anche con abilitazione');
        await actor(4);
        let versions = (await db.query('SELECT id,updated_at::text AS version FROM schede_verifica ORDER BY id')).rows;
        await db.query('SELECT merge_verifiche_sheets($1,$2,$3,$4,false)', [id(30), id(31), versions[0].version, versions[1].version]);
        assert.equal((await db.query('SELECT jsonb_array_length(righe) AS n FROM schede_verifica WHERE id=$1', [id(30)])).rows[0].n, 2);
        await assert.rejects(db.query('SELECT merge_verifiche_sheets($1,$2,$3,$4,true)', [id(30), id(31), versions[0].version, versions[1].version]), /modificate/);
        assert.equal(await count('schede_verifica'), 2, 'Unione fallita non elimina origine');
        versions = (await db.query('SELECT id,updated_at::text AS version FROM schede_verifica ORDER BY id')).rows;
        await db.query('SELECT merge_verifiche_sheets($1,$2,$3,$4,true,true)', [id(30), id(31), versions[0].version, versions[1].version]);
        assert.equal(await count('schede_verifica'), 1);
        assert.equal((await db.query("SELECT righe->0->>'ubicazione' AS first FROM schede_verifica WHERE id=$1", [id(30)])).rows[0].first, 'B', 'Unione in testa conserva ordine');
        await actor(1);
        await grant(4, false);
        await actor(4);
        assert.equal(await bool('can_access_verifiche'), false);
        assert.equal(await count('schede_verifica'), 0, 'Revoca immediatamente efficace');
        await assert.rejects(db.query('SELECT merge_verifiche_sheets($1,$2,now(),now(),false)', [id(30), id(31)]), /non abilitato/);
        await actor(1);
        await grant(4, true);
        await db.exec('RESET ROLE');
        await db.exec(migration);
        await actor(4);
        assert.equal(await bool('can_access_verifiche'), true, 'Rieseguire la migrazione conserva le scelte');
        await db.query('DELETE FROM gruppi_schede WHERE id=$1', [id(20)]);
        assert.equal(await count('gruppi_schede'), 0);
        assert.equal((await db.query('SELECT gruppo_id FROM schede_verifica')).rows[0].gruppo_id, null);
    } finally {
        await db.close();
    }
});
