import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

test('private attachments are readable only by the intended recipients and office', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(`
        CREATE ROLE anon;
        CREATE ROLE authenticated;
        CREATE ROLE service_role BYPASSRLS;
        CREATE SCHEMA auth;
        CREATE SCHEMA storage;
        CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
        GRANT USAGE ON SCHEMA public, auth, storage TO anon, authenticated, service_role;
        CREATE TABLE public.users (id uuid, auth_id uuid, stato text, ruolo text, first_login boolean);
        INSERT INTO public.users VALUES
            ('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000101', 'attivo', 'dipendente', false),
            ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000102', 'attivo', 'dipendente', false),
            ('00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000103', 'attivo', 'tecnico', false);
        GRANT SELECT ON public.users TO authenticated;
        CREATE TABLE public.communications (
            id integer, titolo text, stato text, tipo text, destinatari text, destinatari_specifici uuid[],
            letta_da uuid[], archiviata_da uuid[], eliminata_da jsonb, risposte_sondaggio jsonb,
            opzioni_sondaggio jsonb, updated_at timestamptz, allegati jsonb
        );
        GRANT SELECT, INSERT, UPDATE, DELETE ON public.communications TO authenticated;
        INSERT INTO public.communications VALUES
            (1, 'privato', 'inviata', 'annuncio', 'specifici',
                ARRAY['00000000-0000-4000-8000-000000000001']::uuid[], '{}', '{}', '[]', '[]', NULL, now(),
                to_jsonb('[{"path":"communications/private.pdf"}]'::text)),
            (2, 'bozza', 'bozza', 'annuncio', 'tutti', NULL, '{}', '{}', '[]', '[]', NULL, now(),
                '[{"path":"communications/draft.pdf"}]');
        CREATE TABLE storage.buckets (id text, public boolean);
        INSERT INTO storage.buckets VALUES ('communications-attachments', true);
        CREATE TABLE storage.objects (bucket_id text, name text);
        ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
        CREATE POLICY legacy_read ON storage.objects FOR SELECT USING (true);
        GRANT SELECT ON storage.objects TO anon, authenticated;
        INSERT INTO storage.objects VALUES
            ('communications-attachments', 'communications/private.pdf'),
            ('communications-attachments', 'communications/draft.pdf'),
            ('communications-attachments', 'communications/orphan.pdf'),
            ('other-bucket', 'unrelated');
    `);
    await db.exec(await readFile(new URL('../migrations/communications-recipient-access.sql', import.meta.url), 'utf8'));
    const migration = await readFile(new URL('../migrations/communications-private-attachments.sql', import.meta.url), 'utf8');
    await db.exec(migration);
    await db.exec(migration);
    assert.equal((await db.query("SELECT public FROM storage.buckets WHERE id='communications-attachments'")).rows[0].public, false);
    await db.exec('SET ROLE anon');
    assert.deepEqual((await db.query('SELECT name FROM storage.objects ORDER BY name')).rows.map(row => row.name), ['unrelated']);
    await db.exec("RESET ROLE; SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', false)");
    assert.deepEqual((await db.query('SELECT name FROM storage.objects ORDER BY name')).rows.map(row => row.name), ['communications/private.pdf', 'unrelated']);
    await db.exec("SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', false)");
    assert.deepEqual((await db.query('SELECT name FROM storage.objects ORDER BY name')).rows.map(row => row.name), ['unrelated']);
    await db.exec("SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000103', false)");
    assert.equal((await db.query('SELECT name FROM storage.objects')).rows.length, 4);
});
