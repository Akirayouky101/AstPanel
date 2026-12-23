import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

test('only active office roles can write announcement attachments', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(`
        CREATE ROLE anon;
        CREATE ROLE authenticated;
        CREATE SCHEMA auth;
        CREATE SCHEMA storage;
        CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
        GRANT USAGE ON SCHEMA public, auth, storage TO anon, authenticated;
        CREATE TABLE public.users (auth_id uuid, stato text, ruolo text, first_login boolean);
        INSERT INTO public.users VALUES
            ('00000000-0000-4000-8000-000000000101', 'attivo', 'dipendente', false),
            ('00000000-0000-4000-8000-000000000102', 'attivo', 'tecnico', false),
            ('00000000-0000-4000-8000-000000000103', 'sospeso', 'titolare', false),
            ('00000000-0000-4000-8000-000000000104', 'attivo', 'tecnico', true);
        GRANT SELECT ON public.users TO anon, authenticated;
        CREATE TABLE storage.objects (bucket_id text, name text);
        ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
        CREATE POLICY legacy_all ON storage.objects FOR ALL USING (true) WITH CHECK (true);
        GRANT SELECT, INSERT, UPDATE, DELETE ON storage.objects TO anon, authenticated;
        INSERT INTO storage.objects VALUES ('communications-attachments', 'existing');
    `);
    const migration = await readFile(new URL('../migrations/communications-storage-write-access.sql', import.meta.url), 'utf8');
    await db.exec(migration);
    await db.exec(migration);
    await db.exec('SET ROLE anon');
    await assert.rejects(db.exec("INSERT INTO storage.objects VALUES ('communications-attachments', 'anon')"), { code: '42501' });
    assert.equal((await db.query("DELETE FROM storage.objects WHERE name='existing' RETURNING name")).rows.length, 0);
    assert.equal((await db.query("UPDATE storage.objects SET name='changed' WHERE name='existing' RETURNING name")).rows.length, 0);
    await db.exec('RESET ROLE; SET ROLE authenticated');
    for (const id of ['101', '103', '104']) {
        await db.exec(`SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000${id}', false)`);
        await assert.rejects(db.exec("INSERT INTO storage.objects VALUES ('communications-attachments', 'denied')"), { code: '42501' });
        assert.equal((await db.query("DELETE FROM storage.objects WHERE name='existing' RETURNING name")).rows.length, 0);
    }
    await db.exec("SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', false)");
    await db.exec("INSERT INTO storage.objects VALUES ('communications-attachments', 'allowed')");
    assert.equal((await db.query("DELETE FROM storage.objects WHERE name='allowed' RETURNING name")).rows.length, 1);
    await db.exec("SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', false)");
    await db.exec("INSERT INTO storage.objects VALUES ('other-bucket', 'unrelated')");
    await assert.rejects(db.exec("UPDATE storage.objects SET bucket_id='communications-attachments' WHERE name='unrelated'"), { code: '42501' });
});
