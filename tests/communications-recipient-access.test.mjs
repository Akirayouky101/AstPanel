import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

test('announcements are restricted to recipients and only personal state can be changed', async t => {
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
        CREATE TABLE public.users (id uuid, auth_id uuid, stato text, ruolo text, first_login boolean);
        INSERT INTO public.users VALUES
            ('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000101', 'attivo', 'dipendente', false),
            ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000102', 'attivo', 'dipendente', false),
            ('00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000103', 'attivo', 'tecnico', false),
            ('00000000-0000-4000-8000-000000000004', '00000000-0000-4000-8000-000000000104', 'sospeso', 'tecnico', false);
        GRANT SELECT ON public.users TO authenticated;
        CREATE TABLE public.communications (
            id integer PRIMARY KEY, titolo text, stato text, tipo text, destinatari text,
            destinatari_specifici uuid[], letta_da uuid[], archiviata_da uuid[],
            eliminata_da jsonb, risposte_sondaggio jsonb, opzioni_sondaggio jsonb, updated_at timestamptz
        );
        GRANT SELECT, INSERT, UPDATE, DELETE ON public.communications TO authenticated, service_role;
        INSERT INTO public.communications VALUES
            (1, 'tutti', 'inviata', 'annuncio', 'tutti', NULL, ARRAY['00000000-0000-4000-8000-000000000002']::uuid[], '{}', '[]', '[]', NULL, now()),
            (2, 'altro', 'inviata', 'annuncio', 'specifici', ARRAY['00000000-0000-4000-8000-000000000002']::uuid[], '{}', '{}', '[]', '[]', NULL, now()),
            (3, 'bozza', 'bozza', 'annuncio', 'tutti', NULL, '{}', '{}', '[]', '[]', NULL, now()),
            (4, 'sondaggio', 'inviata', 'sondaggio', 'tutti', NULL, '{}', '{}', '[]', '[]', '{"opzioni":["Si","No"],"multipla":false}', now());
    `);
    const migration = await readFile(new URL('../migrations/communications-recipient-access.sql', import.meta.url), 'utf8');
    await db.exec(migration);
    await db.exec(migration);
    await db.exec("SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', false)");
    assert.deepEqual((await db.query('SELECT id FROM public.communications ORDER BY id')).rows.map(row => row.id), [1, 4]);
    assert.equal((await db.query('DELETE FROM public.communications WHERE id=1 RETURNING id')).rows.length, 0);
    await assert.rejects(db.exec("UPDATE public.communications SET titolo='alterato' WHERE id=1"), { code: '42501' });
    await assert.rejects(db.exec("UPDATE public.communications SET letta_da='{}' WHERE id=1"), { code: '42501' });
    await db.exec("UPDATE public.communications SET letta_da=letta_da || '00000000-0000-4000-8000-000000000001'::uuid WHERE id=1");
    await db.exec(`UPDATE public.communications SET eliminata_da='[{"user_id":"00000000-0000-4000-8000-000000000001","deleted_at":"2026-01-01"}]' WHERE id=1`);
    await assert.rejects(db.exec(`UPDATE public.communications SET eliminata_da='[{"user_id":"00000000-0000-4000-8000-000000000002"}]' WHERE id=1`), { code: '42501' });
    await assert.rejects(db.exec(`UPDATE public.communications SET risposte_sondaggio='[{"user_id":"00000000-0000-4000-8000-000000000001","risposta":["Non prevista"]}]' WHERE id=4`), { code: '22023' });
    await db.exec(`UPDATE public.communications SET risposte_sondaggio='[{"user_id":"00000000-0000-4000-8000-000000000001","risposta":["Si"]}]' WHERE id=4`);
    await db.exec("SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000103', false)");
    assert.equal((await db.query('SELECT id FROM public.communications')).rows.length, 4);
    await db.exec("UPDATE public.communications SET titolo='ufficio' WHERE id=1");
    await db.exec("SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000104', false)");
    assert.equal((await db.query('SELECT id FROM public.communications')).rows.length, 0);
});
