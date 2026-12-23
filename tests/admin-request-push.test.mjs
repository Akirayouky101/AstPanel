import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';
import { firebaseMessage } from '../supabase/functions/unified-push/message.ts';

const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const migration = await readFile(new URL('../migrations/admin-app-request-push.sql', import.meta.url), 'utf8');

test('Admin request push stays scoped to enabled users and revocation cancels delivery', async () => {
  const db = new PGlite();
  try {
    await db.exec(`
      CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
      CREATE SCHEMA auth;
      CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
        $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
      CREATE TABLE users(id uuid PRIMARY KEY,auth_id uuid,stato text,first_login boolean,ruolo text);
      CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY,enabled boolean);
      CREATE TABLE requests(id uuid PRIMARY KEY,stato text,user_id uuid);
      CREATE TABLE internal_messages(id uuid PRIMARY KEY,thread_id uuid,sender_id uuid,published_at timestamptz);
      CREATE TABLE push_settings(singleton boolean PRIMARY KEY,enabled boolean);
      INSERT INTO push_settings VALUES(true,true);
      CREATE TABLE push_outbox(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),event_key text,user_id uuid,kind text
        CHECK (kind IN ('request_response','task','communication','approval','clock_reminder')),entity_id uuid,
        payload jsonb DEFAULT '{}',expires_at timestamptz DEFAULT now()+interval '1 day',UNIQUE(event_key,user_id));
      CREATE FUNCTION push_job_valid(job public.push_outbox) RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
      CREATE FUNCTION enqueue_push(event_name text,recipient uuid,event_kind text,entity uuid,details jsonb DEFAULT '{}',
        expires timestamptz DEFAULT now()+interval '1 day') RETURNS void LANGUAGE sql AS $$
        INSERT INTO push_outbox(event_key,user_id,kind,entity_id,payload,expires_at)
        SELECT event_name,recipient,event_kind,entity,details,expires WHERE (SELECT enabled FROM push_settings WHERE singleton)
        ON CONFLICT(event_key,user_id) DO NOTHING $$;
      INSERT INTO users VALUES ('${id(1)}','${id(11)}','attivo',false,'titolare'),('${id(2)}','${id(12)}','attivo',false,'segreteria'),
        ('${id(3)}','${id(13)}','sospeso',false,'tecnico'),('${id(4)}','${id(14)}','attivo',true,'titolare');
      INSERT INTO admin_app_access VALUES ('${id(1)}',true),('${id(2)}',false),('${id(3)}',true),('${id(4)}',true);
    `);
    await db.exec(migration);
    await db.exec(migration);
    const token = 'synthetic-admin-token-123456789';
    await db.query("SELECT set_config('request.jwt.claim.sub',$1,false)", [id(11)]);
    await db.exec('SET ROLE authenticated');
    await db.query('SELECT register_admin_android_push_token($1)', [token]);
    await assert.rejects(db.query('SELECT * FROM admin_android_push_tokens'), /permission denied/);
    await db.exec('RESET ROLE');
    await db.query("SELECT set_config('request.jwt.claim.sub',$1,false)", [id(12)]);
    await db.exec('SET ROLE authenticated');
    await assert.rejects(db.query('SELECT register_admin_android_push_token($1)', ['synthetic-invalid-token-123456']), /non abilitata/);
    await db.query('SELECT unregister_admin_android_push_token($1)', [token]);
    await db.exec('RESET ROLE');
    assert.equal((await db.query('SELECT count(*)::int n FROM admin_android_push_tokens')).rows[0].n, 1);
    await db.query("INSERT INTO requests VALUES($1,'pendente',$2)", [id(21), id(2)]);
    const jobs = (await db.query('SELECT * FROM push_outbox')).rows;
    assert.equal(jobs.length, 1);
    assert.equal(jobs[0].user_id, id(1));
    assert.equal(jobs[0].kind, 'admin_request');
    assert.equal((await db.query('SELECT push_job_valid(q) valid FROM push_outbox q')).rows[0].valid, true);
    await db.query("UPDATE requests SET stato='approvata' WHERE id=$1", [id(21)]);
    assert.equal((await db.query('SELECT push_job_valid(q) valid FROM push_outbox q')).rows[0].valid, false);
    await db.query("UPDATE requests SET stato='pendente' WHERE id=$1", [id(21)]);
    await db.query('UPDATE admin_app_access SET enabled=false WHERE user_id=$1', [id(1)]);
    assert.equal((await db.query('SELECT count(*)::int n FROM admin_android_push_tokens')).rows[0].n, 0);
    assert.equal((await db.query('SELECT push_job_valid(q) valid FROM push_outbox q')).rows[0].valid, false);
    await db.query("UPDATE users SET stato='attivo' WHERE id=$1", [id(1)]);
    await db.query('UPDATE admin_app_access SET enabled=true WHERE user_id=$1', [id(1)]);
    await db.query('INSERT INTO internal_messages VALUES($1,$2,$3,NULL)', [id(31), id(32), id(2)]);
    assert.equal((await db.query("SELECT count(*)::int n FROM push_outbox WHERE kind='admin_internal'")).rows[0].n, 0);
    await db.query('UPDATE internal_messages SET published_at=now() WHERE id=$1', [id(31)]);
    const internal = (await db.query("SELECT * FROM push_outbox WHERE kind='admin_internal'")).rows;
    assert.equal(internal.length, 1);
    assert.equal(internal[0].user_id, id(1));
    assert.equal(internal[0].payload.message_id, id(31));
    assert.equal((await db.query("SELECT push_job_valid(q) valid FROM push_outbox q WHERE kind='admin_internal'")).rows[0].valid, true);
    await db.query("UPDATE users SET ruolo='dipendente' WHERE id=$1", [id(2)]);
    assert.equal((await db.query("SELECT push_job_valid(q) valid FROM push_outbox q WHERE kind='admin_internal'")).rows[0].valid, false);
    await db.query("UPDATE users SET ruolo='segreteria' WHERE id=$1", [id(2)]);
    await db.query('UPDATE admin_app_access SET enabled=false WHERE user_id=$1', [id(1)]);
    assert.equal((await db.query("SELECT push_job_valid(q) valid FROM push_outbox q WHERE kind='admin_internal'")).rows[0].valid, false);
    await db.query('UPDATE admin_app_access SET enabled=true WHERE user_id=$1', [id(1)]);
    await db.query("SELECT set_config('request.jwt.claim.sub',$1,false)", [id(11)]);
    await db.exec('SET ROLE authenticated');
    await db.query('SELECT register_admin_android_push_token($1)', [token]);
    await db.exec('RESET ROLE');
    await db.query("UPDATE users SET stato='sospeso' WHERE id=$1", [id(1)]);
    assert.equal((await db.query('SELECT count(*)::int n FROM admin_android_push_tokens')).rows[0].n, 0);
    assert.equal((await db.query("SELECT push_job_valid(q) valid FROM push_outbox q WHERE kind='admin_request'")).rows[0].valid, false);
  } finally { await db.close(); }
});

test('Admin internal message has no sensitive content in its push data', () => {
  const result = firebaseMessage({ id: id(1), user_id: id(2), entity_id: id(3), kind: 'admin_internal',
    payload: { reason: 'internal_thread', message_id: id(4), notification_body: 'sensitive' }, expires_at: '2027-01-01T00:00:00Z' },
  'synthetic', Date.parse('2026-12-31T23:59:00Z'));
  assert.equal(result.data.type, 'admin_internal');
  assert.equal(result.data.reason, 'internal_thread');
  assert.equal(result.data.entity_id, id(3));
  assert.equal(result.notification, undefined);
  assert.equal(result.data.notification_body, undefined);
});

test('Admin request message has a non-sensitive data-only Android payload', () => {
  const result = firebaseMessage({ id: id(1), user_id: id(2), entity_id: id(3), kind: 'admin_request', payload: {},
    expires_at: '2027-01-01T00:00:00Z' }, 'synthetic', Date.parse('2026-12-31T23:59:00Z'));
  assert.equal(result.data.type, 'admin_request');
  assert.equal(result.data.employee_id, id(2));
  assert.equal(result.data.entity_id, id(3));
  assert.equal(result.notification, undefined);
  assert.equal(result.android.ttl, '60s');
});
