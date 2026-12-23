import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { firebaseMessage } from '../supabase/functions/unified-push/message.ts';

const id = n => `00000000-0000-4000-8000-${String(n).padStart(12,'0')}`;
const migration = await readFile(new URL('../migrations/add-internal-communications.sql',import.meta.url),'utf8');
const draftsMigration = await readFile(new URL('../migrations/add-internal-communication-drafts.sql',import.meta.url),'utf8');
const twoWayMigration = await readFile(new URL('../migrations/add-internal-two-way-messaging.sql',import.meta.url),'utf8');
const adminPushMigration = await readFile(new URL('../migrations/admin-app-request-push.sql',import.meta.url),'utf8');
const updateMigration = await readFile(new URL('../migrations/add-android-mandatory-updates.sql',import.meta.url),'utf8');
const technicianUploadMigration = await readFile(new URL('../migrations/add-android-release-technician-publishing.sql',import.meta.url),'utf8');

test('Comunicazioni interne: ruoli, conversazioni, file privati e push bidirezionali transazionali', async () => {
    const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
    const db = new PGlite();
    try {
        await db.exec(`
            CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
            CREATE SCHEMA auth; CREATE SCHEMA storage;
            CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
            $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
            GRANT USAGE ON SCHEMA auth,storage TO authenticated;
            CREATE TABLE users(id uuid PRIMARY KEY,auth_id uuid,ruolo text,stato text,nome text,cognome text);
            CREATE TABLE push_settings(singleton boolean,enabled boolean);
            INSERT INTO push_settings VALUES(true,true);
            CREATE TABLE push_outbox(id uuid DEFAULT gen_random_uuid(),event_key text,user_id uuid,kind text,
                entity_id uuid,payload jsonb,expires_at timestamptz,UNIQUE(event_key,user_id));
            CREATE FUNCTION enqueue_push(event_name text,recipient uuid,event_kind text,entity uuid,
                details jsonb DEFAULT '{}',expires timestamptz DEFAULT now()+interval '1 day')
            RETURNS void LANGUAGE sql AS $$
                INSERT INTO push_outbox(event_key,user_id,kind,entity_id,payload,expires_at)
                VALUES(event_name,recipient,event_kind,entity,details,expires) ON CONFLICT DO NOTHING
            $$;
            CREATE FUNCTION push_job_valid(job push_outbox) RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
            CREATE TABLE storage.buckets(id text PRIMARY KEY,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
            CREATE TABLE storage.objects(id uuid DEFAULT gen_random_uuid(),bucket_id text,name text,metadata jsonb);
            ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
            GRANT SELECT,INSERT,UPDATE,DELETE ON storage.objects TO authenticated;
        `);
        await db.exec(migration);
        await db.exec(migration);
        await db.exec("CREATE POLICY legacy_broad_storage ON storage.objects FOR ALL TO authenticated USING(true) WITH CHECK(true)");
        await db.exec(draftsMigration);
        await db.exec(twoWayMigration);
        await db.exec(updateMigration);
        await db.exec(technicianUploadMigration);
        for (const [n,role,state] of [[1,'Titolare','attivo'],[2,'Segreteria','attivo'],[3,'Tecnico','attivo'],[4,'Dipendente','attivo'],[5,'Titolare','sospeso']]) {
            await db.query('INSERT INTO users VALUES($1,$1,$2,$3,$4,$5)',[id(n),role,state,`User${n}`,'Test']);
        }
        async function actor(n, role='authenticated') {
            await db.exec('RESET ROLE');
            await db.query("SELECT set_config('request.jwt.claim.sub',$1,false)",[n ? id(n) : '']);
            await db.exec(`SET ROLE ${role}`);
        }
        const rpc = async (sql,args=[]) => (await db.query(sql,args)).rows[0]?.result;
        await db.query('INSERT INTO android_app_releases VALUES($1,$2,$3,$4,$5,now())',
            ['it.zgimpianti.dipendenti',3,'1.2.0','releases/it.zgimpianti.dipendenti/3.apk','a'.repeat(64)]);
        await actor(null,'anon');
        assert.equal((await db.query('SELECT version_code FROM android_app_releases')).rows[0].version_code,3,
            'Release metadata is readable before app login');
        await assert.rejects(db.query('INSERT INTO android_app_releases VALUES($1,$2,$3,$4,$5,now())',
            ['it.zgimpianti.dipendenti',99,'99.0','releases/fake.apk','b'.repeat(64)]),/permission denied/,
            'Public clients cannot publish or replace an APK');
        for (const n of [4,5,null]) {
            await actor(n);
            await assert.rejects(db.query('SELECT list_internal_threads()'),/Accesso riservato/);
        }
        const uploadPath = 'releases/it.zgimpianti.dipendenti/4/release.apk';
        await actor(3);
        await db.query("INSERT INTO storage.objects(bucket_id,name,metadata) VALUES('android-releases',$1,'{\"size\":100}')",[uploadPath]);
        await db.query('UPDATE storage.objects SET metadata=$1 WHERE name=$2',['{"size":101}',uploadPath]);
        await actor(1);
        await assert.rejects(db.query("INSERT INTO storage.objects(bucket_id,name,metadata) VALUES('android-releases',$1,'{\"size\":100}')",['releases/it.zgimpianti.dipendenti/5/release.apk']),/row-level security/,
            'Il Titolare non puo caricare APK');
        await actor(2);
        await assert.rejects(db.query("INSERT INTO storage.objects(bucket_id,name,metadata) VALUES('android-releases',$1,'{\"size\":100}')",['releases/it.zgimpianti.dipendenti/5/release.apk']),/row-level security/,
            'La Segreteria non puo caricare APK');
        await db.exec('RESET ROLE');
        await db.query('DELETE FROM storage.objects WHERE name=$1',[uploadPath]);
        await actor(2);
        const officeDraft = await rpc('SELECT prepare_internal_message($1,NULL,$2,$3) AS result',
            [id(10),'Richiesta ufficio','Messaggio da inviare al titolare']);
        const officeThread = officeDraft.thread_id;
        assert.equal((await rpc('SELECT list_internal_threads() AS result'))[0].has_draft,true);
        await actor(1);
        assert.equal((await rpc('SELECT list_internal_threads() AS result')).some(row=>row.id===officeThread),false,
            'La bozza dell ufficio resta privata al mittente');
        await actor(2);
        await db.query('SELECT publish_internal_message($1)',[id(10)]);
        await actor(1);
        const prepared = await rpc('SELECT prepare_internal_message($1,NULL,$2,$3) AS result',[id(11),'Oggetto di prova','Messaggio con allegato']);
        const thread = prepared.thread_id;
        assert.equal(prepared.published,false);
        await actor(2);
        assert.equal((await rpc('SELECT list_internal_threads() AS result')).some(row=>row.id===prepared.thread_id),false,
            'La bozza non pubblicata resta invisibile agli altri utenti');
        await actor(1);
        const path = `${thread}/${id(11)}/photo.jpg`;
        await db.query("INSERT INTO storage.objects(bucket_id,name,metadata) VALUES('internal-communications',$1,'{\"size\":100}')",[path]);
        await actor(2);
        assert.equal((await db.query('SELECT * FROM storage.objects')).rows.length,0,'Bozza non visibile ad altro ufficio');
        await assert.rejects(db.query("INSERT INTO storage.objects(bucket_id,name,metadata) VALUES('internal-communications',$1,'{\"size\":100}')",[`${thread}/${id(11)}/forged.jpg`]),/row-level security/);
        await assert.rejects(db.query('SELECT publish_internal_message($1,$2)',[id(11),JSON.stringify([{path,name:'Foto.jpg'}])]),/Messaggio non disponibile/);
        await actor(1);
        await assert.rejects(db.query('SELECT publish_internal_message($1,$2)',[id(11),JSON.stringify([{path:`${thread}/${id(11)}/missing.jpg`,name:'Missing.jpg'}])]),/incompleto/);
        assert.equal(await rpc('SELECT publish_internal_message($1,$2) AS result',[id(11),JSON.stringify([{path,name:'Foto.jpg'}])]),thread);
        await db.exec('RESET ROLE');
        let recipients = (await db.query("SELECT user_id FROM push_outbox WHERE payload->>'message_id'=$1 ORDER BY user_id",[id(11)])).rows.map(r=>r.user_id);
        assert.deepEqual(recipients,[id(2),id(3)],'Nuovo messaggio arriva a ufficio, non al mittente');
        await actor(1);
        const retry = await rpc('SELECT prepare_internal_message($1,NULL,$2,$3) AS result',[id(11),'Oggetto di prova','Messaggio con allegato']);
        assert.equal(retry.published,true);
        await rpc('SELECT publish_internal_message($1) AS result',[id(11)]);
        await actor(2);
        const list = await rpc('SELECT list_internal_threads() AS result');
        assert.equal(list[0].unread,1);
        const messages = await rpc('SELECT get_internal_messages($1) AS result',[thread]);
        assert.equal(messages[0].attachments[0].path,path);
        assert.equal((await db.query('SELECT * FROM storage.objects')).rows.length,1,'File pubblicato leggibile solo da ufficio');
        await db.query('SELECT read_internal_thread($1,$2)',[thread,messages[0].published_at]);
        assert.equal((await rpc('SELECT list_internal_threads() AS result'))[0].unread,0);
        await db.query('SELECT prepare_internal_message($1,$2,$3,$4)',[id(12),thread,'','Risposta segreteria']);
        await db.query('SELECT save_internal_draft($1,$2)',[id(12),'[]']);
        assert.equal((await rpc('SELECT list_internal_threads() AS result')).find(row=>row.id===thread).has_draft,true,
            'L autore puo salvare una bozza di risposta');
        await actor(1);
        assert.equal((await rpc('SELECT list_internal_threads() AS result')).find(row=>row.id===thread).has_draft,false,
            'La bozza di risposta non e visibile agli altri partecipanti');
        await actor(2);
        await db.query('SELECT publish_internal_message($1)',[id(12)]);
        await actor(3);
        await db.query('SELECT prepare_internal_message($1,$2,$3,$4)',[id(13),thread,'','Risposta tecnico']);
        await db.query('SELECT publish_internal_message($1)',[id(13)]);
        await actor(1);
        assert.equal((await rpc('SELECT get_internal_messages($1) AS result',[thread])).length,3);
        await assert.rejects(db.query('UPDATE internal_messages SET body=$1',['Modificato']),/permission denied/);
        await assert.rejects(db.query('SELECT enqueue_push($1,$2,$3,$4)',['forged',id(4),'communication',thread]),/permission denied/);
        await db.exec('RESET ROLE');
        assert.equal((await db.query('SELECT count(*)::int AS n FROM push_outbox')).rows[0].n,5,
            'Le notifiche raggiungono soltanto la controparte prevista');
        const replies = (await db.query("SELECT user_id FROM push_outbox WHERE payload->>'message_id'=$1 ORDER BY user_id",[id(12)])).rows.map(r=>r.user_id);
        assert.deepEqual(replies,[id(1)],'Risposta ufficio notifica il titolare, non chi risponde o i colleghi');
        assert.equal((await db.query("SELECT payload->>'notification_title' AS title FROM push_outbox WHERE payload->>'message_id'=$1",[id(12)])).rows[0].title,
            'Comunicazione da ufficio per User1 Test');
        assert.equal((await db.query("SELECT payload->>'notification_title' AS title FROM push_outbox WHERE payload->>'message_id'=$1",[id(11)])).rows[0].title,
            'Comunicazione per ufficio da User1 Test');
        assert.ok((await db.query('SELECT push_job_valid(q) AS valid FROM push_outbox q')).rows.every(r=>r.valid));
        await db.query("UPDATE users SET stato='sospeso' WHERE id=$1",[id(3)]);
        assert.ok((await db.query('SELECT push_job_valid(q) AS valid FROM push_outbox q WHERE user_id=$1',[id(3)])).rows.every(r=>!r.valid),'Revoca verificata anche prima di inviare push');
        await actor(4);
        assert.equal((await db.query('SELECT * FROM storage.objects')).rows.length,0,'Dipendente non legge allegati');
        await assert.rejects(db.query('SELECT get_internal_messages($1)',[thread]),/Accesso riservato/);
        await actor(1);
        await assert.rejects(db.query("INSERT INTO storage.objects(bucket_id,name,metadata) VALUES('internal-communications',$1,'{\"size\":100}')",[`${thread}/${id(11)}/after-publish.jpg`]),/row-level security/,'Messaggi pubblicati e file immutabili');
        await db.query('DELETE FROM storage.objects WHERE name=$1',[path]);
        await db.exec('RESET ROLE');
        assert.equal((await db.query('SELECT count(*)::int AS n FROM storage.objects WHERE name=$1',[path])).rows[0].n,1,
            'Policy legacy permissive non permettono di cancellare allegati pubblicati');
        await db.exec(`
            ALTER TABLE users ADD COLUMN first_login boolean DEFAULT false;
            CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY,enabled boolean);
            CREATE TABLE requests(id uuid PRIMARY KEY,stato text,user_id uuid);
        `);
        await db.query('INSERT INTO admin_app_access VALUES($1,true),($2,true)', [id(1), id(2)]);
        await db.exec(adminPushMigration);
        await db.exec(adminPushMigration);
        await actor(2);
        await db.query('SELECT prepare_internal_message($1,$2,$3,$4)',[id(14),thread,'','Nuova risposta ufficio']);
        await db.query('SELECT publish_internal_message($1)',[id(14)]);
        await db.exec('RESET ROLE');
        const newJobs = (await db.query("SELECT kind,user_id,push_job_valid(q) valid FROM push_outbox q WHERE payload->>'message_id'=$1 ORDER BY kind",[id(14)])).rows;
        assert.deepEqual(newJobs.map(row => [row.kind,row.user_id,row.valid]),
            [['admin_internal',id(1),true],['communication',id(1),true]]);
        await db.query('UPDATE admin_app_access SET enabled=false WHERE user_id=$1',[id(1)]);
        const afterRevocation = (await db.query("SELECT kind,push_job_valid(q) valid FROM push_outbox q WHERE payload->>'message_id'=$1 ORDER BY kind",[id(14)])).rows;
        assert.deepEqual(afterRevocation.map(row => [row.kind,row.valid]), [['admin_internal',false],['communication',true]]);
        await db.exec(twoWayMigration);
        await assert.rejects(db.exec(adminPushMigration), /Catena push modificata/,
            'Una migrazione successiva non deve sovrascrivere silenziosamente le verifiche');
    } finally { await db.close(); }
});

test('FCM comunicazione interna: destinazione conversazione, nessun testo privato nel payload', () => {
    const message = firebaseMessage({id:id(10),user_id:id(1),entity_id:id(2),kind:'communication',
        payload:{reason:'internal_thread',notification_title:'Comunicazione per ufficio da Pietro',
            notification_body:'Apri per leggere il messaggio.'},expires_at:'2026-11-01T12:00:00Z'},'synthetic-token');
    assert.equal(message.data.reason,'internal_thread');
    assert.equal(message.data.entity_id,id(2));
    assert.equal(message.data.notification_title,'Comunicazione per ufficio da Pietro');
    assert.equal(message.data.body,undefined);
    assert.equal(message.notification,undefined);
});
