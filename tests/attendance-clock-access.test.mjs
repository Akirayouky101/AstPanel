import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const sql = name => readFile(new URL(`../${name}`, import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

test('clock operations use server time and attendance is isolated from other users', async t => {
    const db = new PGlite();
    t.after(() => db.close());
    await db.exec(await sql('tests/attendance-schema.sql'));
    await db.exec(`
        CREATE ROLE anon;
        CREATE ROLE service_role BYPASSRLS;
        CREATE SCHEMA auth;
        CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
        GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
        ALTER TABLE users ADD COLUMN auth_id uuid, ADD COLUMN first_login boolean DEFAULT false, ADD COLUMN foto_profilo text;
        ALTER TABLE timbrature ADD COLUMN approved_by uuid, ADD COLUMN approved_at timestamptz,
            ADD COLUMN rejection_reason text, ADD COLUMN posizione_gps jsonb,
            ADD COLUMN posizione_gps_uscita jsonb, ADD COLUMN latitudine_uscita numeric, ADD COLUMN longitudine_uscita numeric;
        CREATE TABLE timbrature_modifiche(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
            timbratura_id uuid REFERENCES timbrature ON DELETE CASCADE,
            campo_modificato text, motivo text, modificato_da uuid);
        CREATE FUNCTION public.get_timbratura_modifiche(timbratura_uuid uuid)
            RETURNS SETOF public.timbrature_modifiche LANGUAGE sql SECURITY DEFINER
            AS $$ SELECT * FROM public.timbrature_modifiche WHERE timbratura_id=timbratura_uuid $$;
        INSERT INTO users(id,nome,cognome,ruolo,stato,auth_id) VALUES
            ('${id(1)}','First','Employee','dipendente','attivo','${id(101)}'),
            ('${id(2)}','Other','Employee','dipendente','attivo','${id(102)}'),
            ('${id(3)}','Office','User','tecnico','attivo','${id(103)}'),
            ('${id(4)}','Former','User','dipendente','sospeso','${id(104)}');
        GRANT SELECT ON users TO authenticated;
        GRANT ALL ON timbrature, timbrature_modifiche TO anon, authenticated, service_role;
        CREATE POLICY permissive_read ON timbrature FOR SELECT TO authenticated USING (true);
        CREATE POLICY permissive_update ON timbrature FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
    `);
    await db.exec(await sql('migrations/add-attendance-intervals.sql'));
    await db.exec(await sql('migrations/add-manual-attendance-breaks.sql'));
    await db.exec(`
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,ora_uscita,calcolo_versione,stato)
        VALUES ('${id(11)}','${id(2)}','2026-01-02','08:00','17:00',2,'approved');
        INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato,motivo,modificato_da)
        VALUES ('${id(11)}','ora_ingresso','rettifica','${id(3)}');
    `);
    const migration = await sql('migrations/attendance-clock-access.sql');
    await db.exec(migration);
    await db.exec(migration);
    await db.exec(`SET ROLE anon`);
    await assert.rejects(db.exec(`SELECT * FROM timbrature`), { code: '42501' });
    await assert.rejects(db.exec(`SELECT * FROM get_timbratura_modifiche('${id(11)}')`), { code: '42501' });
    await db.exec(`RESET ROLE; SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub','${id(101)}',false);`);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature WHERE user_id=$1', [id(2)])).rows[0].n, 0);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature_giornaliere WHERE user_id=$1', [id(2)])).rows[0].n, 0);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM get_timbratura_modifiche($1)', [id(11)])).rows[0].n, 0);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM get_email_report_data(2026,1)')).rows[0].n, 0);
    await assert.rejects(db.query(`INSERT INTO timbrature(user_id,data,ora_ingresso,tipo,stato) VALUES ($1,'2020-01-01','08:00','normale','approved')`, [id(2)]), { code: '42501' });
    await assert.rejects(db.query(`INSERT INTO timbrature(user_id,data,ora_ingresso,ora_uscita,tipo,stato) VALUES ($1,'2020-01-01','08:00','17:00','normale','approved')`, [id(1)]), { code: '42501' });
    await assert.rejects(db.query(`UPDATE timbrature SET ora_ingresso='08:00' WHERE user_id=$1`, [id(1)]), { code: '42501' });
    await assert.rejects(db.exec(`DELETE FROM timbrature`), { code: '42501' });
    await assert.rejects(db.exec(`INSERT INTO timbrature_modifiche(timbratura_id) VALUES ('${id(11)}')`), { code: '42501' });
    assert.deepEqual((await db.query('SELECT id,auth_id,auth.uid() AS caller,stato FROM users WHERE id=$1', [id(1)])).rows[0],
        { id: id(1), auth_id: id(101), caller: id(101), stato: 'attivo' });
    await db.exec('BEGIN');
    const inserted = (await db.query(`INSERT INTO timbrature(user_id,data,ora_ingresso,ora_uscita,ore_lavorate,tipo,stato)
        VALUES ($1,'2000-01-01','08:00',NULL,NULL,'normale','approved')
        RETURNING id, ingresso_at, updated_at::text AS version`, [id(1)])).rows[0];
    assert.ok(Math.abs(Date.now() - new Date(inserted.ingresso_at).getTime()) < 60_000);
    const updated = (await db.query(`UPDATE timbrature SET pausa_inizio_at='2001-01-01', updated_at=$2
        WHERE id=$1 RETURNING pausa_inizio_at, updated_at`, [inserted.id, inserted.version])).rows[0];
    assert.ok(new Date(updated.pausa_inizio_at).getTime() > new Date('2001-01-01').getTime());
    assert.notEqual(new Date(updated.updated_at).toISOString(), new Date('2001-01-01').toISOString());
    assert.ok(new Date(updated.updated_at).getTime() >= new Date(inserted.version).getTime());
    assert.equal((await db.query('SELECT updated_at = $2::timestamptz AS stale FROM timbrature WHERE id=$1',
        [inserted.id, inserted.version])).rows[0].stale, false);
    await db.exec('COMMIT');
    await assert.rejects(db.query(`UPDATE timbrature SET pausa_inizio_at=now(),uscita_at=now() WHERE id=$1`, [inserted.id]), { code: '42501' });
    await assert.rejects(db.query(`UPDATE timbrature SET uscita_at=now() WHERE id=$1`, [inserted.id]), { code: '42501' });
    await db.query(`UPDATE timbrature SET pausa_fine_at='2001-01-01' WHERE id=$1`, [inserted.id]);
    await db.query(`UPDATE timbrature SET uscita_at='2001-01-01' WHERE id=$1`, [inserted.id]);
    await assert.rejects(db.query(`UPDATE timbrature SET uscita_at=now() WHERE id=$1`, [inserted.id]), { code: '42501' });
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(103)}',false)`);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM get_timbratura_modifiche($1)', [id(11)])).rows[0].n, 1);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM get_email_report_data(2026,1)')).rows[0].n, 1);
    await assert.rejects(db.query(`UPDATE timbrature SET ora_ingresso='10:00' WHERE id=$1`, [id(11)]), { code: '42501' });
    await db.exec(`SELECT set_config('request.jwt.claim.sub','${id(104)}',false)`);
    assert.equal((await db.query('SELECT count(*)::int AS n FROM timbrature')).rows[0].n, 0);
    await db.exec(`RESET ROLE; SET ROLE service_role`);
    await assert.rejects(db.query(`UPDATE timbrature SET ora_ingresso='10:00' WHERE id=$1`, [id(11)]), { code: '42501' });
    await assert.rejects(db.query(`DELETE FROM timbrature WHERE id=$1`, [id(11)]), { code: '42501' });
    await assert.rejects(db.query(`INSERT INTO timbrature(user_id,data,ora_ingresso,stato)
        VALUES ($1,'2026-11-25','09:00','approved')`, [id(1)]), { code: '42501' });
    await assert.rejects(db.query(`INSERT INTO timbrature_modifiche(timbratura_id,campo_modificato)
        VALUES ($1,'ora_ingresso')`, [id(11)]), { code: '42501' });
    await assert.rejects(db.query(`UPDATE timbrature_modifiche SET motivo='alterato' WHERE timbratura_id=$1`,
        [id(11)]), { code: '42501' });
    await assert.rejects(db.query(`DELETE FROM timbrature_modifiche WHERE timbratura_id=$1`,
        [id(11)]), { code: '42501' });
    await assert.rejects(db.exec('TRUNCATE timbrature_modifiche'), { code: '42501' });
    await assert.rejects(db.exec('TRUNCATE timbrature CASCADE'), { code: '42501' });
    await db.exec(`
        RESET ROLE;
        ALTER TABLE timbrature DISABLE TRIGGER trigger_attendance_interval;
        INSERT INTO timbrature(id,user_id,data,ora_ingresso,pausa_inizio,calcolo_versione,stato)
        VALUES ('${id(12)}','${id(2)}', ((now() - interval '2 hours') AT TIME ZONE 'Europe/Rome')::date,
            ((now() - interval '2 hours') AT TIME ZONE 'Europe/Rome')::time,
            ((now() - interval '1 hour') AT TIME ZONE 'Europe/Rome')::time,2,'pending');
        ALTER TABLE timbrature ENABLE TRIGGER trigger_attendance_interval;
        SET ROLE authenticated;
        SELECT set_config('request.jwt.claim.sub','${id(102)}',false);
    `);
    await db.query(`UPDATE timbrature SET pausa_fine_at=now() WHERE id=$1`, [id(12)]);
    await db.query(`UPDATE timbrature SET uscita_at=now() WHERE id=$1`, [id(12)]);
});
