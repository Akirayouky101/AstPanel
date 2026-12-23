import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

test('anonymous access is revoked without changing authenticated announcement operations', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(`
        CREATE ROLE anon;
        CREATE ROLE authenticated;
        CREATE ROLE service_role BYPASSRLS;
        CREATE TABLE public.communications (id integer PRIMARY KEY, titolo text);
        GRANT ALL ON public.communications TO anon, authenticated, service_role;
        GRANT SELECT (titolo), UPDATE (titolo) ON public.communications TO PUBLIC, anon;
        INSERT INTO public.communications VALUES (1, 'Test');
    `);
    const migration = await readFile(new URL('../migrations/communications-anonymous-access.sql', import.meta.url), 'utf8');
    await db.exec(migration);
    await db.exec(migration);
    await db.exec('SET ROLE anon');
    await assert.rejects(db.exec('SELECT titolo FROM public.communications'), { code: '42501' });
    await assert.rejects(db.exec("UPDATE public.communications SET titolo='x'"), { code: '42501' });
    await assert.rejects(db.exec('TRUNCATE public.communications'), { code: '42501' });
    await db.exec('RESET ROLE; SET ROLE authenticated');
    assert.equal((await db.query('SELECT titolo FROM public.communications')).rows[0].titolo, 'Test');
    await db.exec("INSERT INTO public.communications VALUES (2, 'Altro')");
    await db.exec("UPDATE public.communications SET titolo='Nuovo' WHERE id=2");
    await db.exec('DELETE FROM public.communications WHERE id=2');
    await assert.rejects(db.exec('TRUNCATE public.communications'), { code: '42501' });
    await db.exec('RESET ROLE; SET ROLE service_role');
    assert.equal((await db.query('SELECT count(*)::int AS count FROM public.communications')).rows[0].count, 1);
});
