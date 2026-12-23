import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

test('employees cannot change identities, roles, or another user photo', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(`
        CREATE ROLE anon;
        CREATE ROLE authenticated;
        CREATE ROLE service_role BYPASSRLS;
        CREATE SCHEMA auth;
        CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
        GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
        CREATE TABLE public.users (
            id uuid PRIMARY KEY, auth_id uuid, ruolo text, stato text, foto_profilo text
        );
        INSERT INTO public.users VALUES
            ('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000101', 'dipendente', 'attivo', NULL),
            ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000102', 'tecnico', 'attivo', NULL),
            ('00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000103', 'dipendente', 'sospeso', NULL);
        ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
        CREATE POLICY users_select_all ON public.users FOR SELECT USING (auth.uid() IS NOT NULL);
        CREATE POLICY users_update_admin ON public.users FOR UPDATE USING (true) WITH CHECK (true);
        CREATE POLICY other_permissive_update ON public.users FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
        GRANT ALL ON public.users TO anon, authenticated, service_role;
        GRANT UPDATE (ruolo), INSERT (id, auth_id, ruolo, stato) ON public.users TO authenticated;
    `);
    const migration = await readFile(new URL('../migrations/attendance-protect-user-identity.sql', import.meta.url), 'utf8');
    await db.exec(migration);
    await db.exec(migration);
    await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', false);`);
    const own = await db.query(`UPDATE users SET foto_profilo='own' WHERE id='00000000-0000-4000-8000-000000000001' RETURNING id`);
    assert.equal(own.rows.length, 1);
    const other = await db.query(`UPDATE users SET foto_profilo='other' WHERE id='00000000-0000-4000-8000-000000000002' RETURNING id`);
    assert.equal(other.rows.length, 0);
    await assert.rejects(db.exec(`UPDATE users SET ruolo='titolare' WHERE id='00000000-0000-4000-8000-000000000001'`), { code: '42501' });
    await assert.rejects(db.exec(`UPDATE users SET auth_id='00000000-0000-4000-8000-000000000101' WHERE id='00000000-0000-4000-8000-000000000002'`), { code: '42501' });
    await assert.rejects(db.exec(`INSERT INTO users (id, auth_id, ruolo, stato) VALUES ('00000000-0000-4000-8000-000000000004', '00000000-0000-4000-8000-000000000101', 'titolare', 'attivo')`), { code: '42501' });
    await assert.rejects(db.exec(`DELETE FROM users WHERE id='00000000-0000-4000-8000-000000000002'`), { code: '42501' });
    await assert.rejects(db.exec('TRUNCATE users'), { code: '42501' });
    await db.exec(`SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000103', false)`);
    assert.equal((await db.query(`UPDATE users SET foto_profilo='inactive' RETURNING id`)).rows.length, 0);
    await db.exec('RESET ROLE; SET ROLE anon');
    await assert.rejects(db.exec(`UPDATE users SET foto_profilo='anon'`), { code: '42501' });
    await db.exec('RESET ROLE; SET ROLE service_role');
    await db.exec(`UPDATE users SET ruolo='segreteria' WHERE id='00000000-0000-4000-8000-000000000002'`);
    await db.exec('RESET ROLE');
    assert.equal((await db.query(`SELECT ruolo FROM users WHERE id='00000000-0000-4000-8000-000000000002'`)).rows[0].ruolo, 'segreteria');
});
