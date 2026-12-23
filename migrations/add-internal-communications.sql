BEGIN;

CREATE TABLE IF NOT EXISTS public.internal_threads (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    subject TEXT NOT NULL CHECK(length(trim(subject)) BETWEEN 1 AND 180),
    created_by UUID NOT NULL REFERENCES public.users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.internal_messages (
    id UUID PRIMARY KEY,
    thread_id UUID NOT NULL REFERENCES public.internal_threads(id) ON DELETE CASCADE,
    sender_id UUID NOT NULL REFERENCES public.users(id),
    body TEXT NOT NULL CHECK(length(trim(body)) BETWEEN 1 AND 10000),
    attachments JSONB NOT NULL DEFAULT '[]',
    published_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS internal_messages_thread_idx ON public.internal_messages(thread_id,published_at);
CREATE TABLE IF NOT EXISTS public.internal_thread_reads (
    thread_id UUID NOT NULL REFERENCES public.internal_threads(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    read_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY(thread_id,user_id)
);
ALTER TABLE public.internal_threads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.internal_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.internal_thread_reads ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.internal_threads,public.internal_messages,public.internal_thread_reads FROM anon,authenticated;
GRANT ALL ON public.internal_threads,public.internal_messages,public.internal_thread_reads TO service_role;

CREATE OR REPLACE FUNCTION public.internal_office_user(employee UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public AS $$
    SELECT EXISTS(SELECT 1 FROM public.users WHERE id=employee AND lower(stato)='attivo'
        AND lower(ruolo) IN ('titolare','segreteria','tecnico'));
$$;
CREATE OR REPLACE FUNCTION public.internal_actor()
RETURNS UUID LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE employee UUID;
BEGIN
    SELECT id INTO employee FROM public.users WHERE auth_id=auth.uid();
    IF employee IS NULL OR NOT public.internal_office_user(employee) THEN
        RAISE EXCEPTION 'Accesso riservato a Titolare, Segreteria e Tecnico.' USING ERRCODE='42501';
    END IF;
    RETURN employee;
END;
$$;

CREATE OR REPLACE FUNCTION public.list_internal_threads()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor();
BEGIN
    RETURN COALESCE((SELECT jsonb_agg(row_data ORDER BY updated_at DESC,id DESC) FROM (
        SELECT t.id,t.subject,t.created_by,t.updated_at,concat_ws(' ',u.nome,u.cognome) AS creator,
            (SELECT count(*) FROM public.internal_messages m WHERE m.thread_id=t.id
                AND m.published_at IS NOT NULL AND m.sender_id<>actor AND m.published_at>
                COALESCE((SELECT read_at FROM public.internal_thread_reads WHERE thread_id=t.id AND user_id=actor),'-infinity')) AS unread
        FROM public.internal_threads t JOIN public.users u ON u.id=t.created_by
        WHERE EXISTS(SELECT 1 FROM public.internal_messages WHERE thread_id=t.id AND published_at IS NOT NULL)
    ) row_data),'[]');
END;
$$;
CREATE OR REPLACE FUNCTION public.get_internal_messages(conversation UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor();
BEGIN
    IF NOT EXISTS(SELECT 1 FROM public.internal_threads WHERE id=conversation) THEN
        RAISE EXCEPTION 'Conversazione non trovata.';
    END IF;
    RETURN COALESCE((SELECT jsonb_agg(row_data ORDER BY published_at,id) FROM (
        SELECT m.id,m.thread_id,m.sender_id,m.body,m.attachments,m.published_at,
            concat_ws(' ',u.nome,u.cognome) AS sender
        FROM public.internal_messages m JOIN public.users u ON u.id=m.sender_id
        WHERE m.thread_id=conversation AND m.published_at IS NOT NULL
    ) row_data),'[]');
END;
$$;
CREATE OR REPLACE FUNCTION public.read_internal_thread(conversation UUID, through_time TIMESTAMPTZ)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor();
BEGIN
    IF through_time IS NULL OR through_time>now() OR NOT EXISTS(SELECT 1 FROM public.internal_messages
        WHERE thread_id=conversation AND published_at=through_time) THEN
        RAISE EXCEPTION 'Messaggio non trovato. Aggiorna la conversazione.';
    END IF;
    INSERT INTO public.internal_thread_reads VALUES(conversation,actor,through_time)
    ON CONFLICT(thread_id,user_id) DO UPDATE SET read_at=greatest(internal_thread_reads.read_at,EXCLUDED.read_at);
END;
$$;

-- Client-generated message IDs make network retries idempotent.
CREATE OR REPLACE FUNCTION public.prepare_internal_message(message_id UUID, conversation UUID, title TEXT, message_body TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor(); existing public.internal_messages; thread UUID:=conversation;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(message_id::text,0));
    SELECT * INTO existing FROM public.internal_messages WHERE id=message_id;
    IF FOUND THEN
        IF existing.sender_id<>actor THEN RAISE EXCEPTION 'Messaggio non disponibile.' USING ERRCODE='42501'; END IF;
        IF existing.thread_id IS DISTINCT FROM COALESCE(conversation,existing.thread_id) OR existing.body<>trim(message_body) THEN
            RAISE EXCEPTION 'Il tentativo precedente contiene un testo diverso. Completa o annulla prima l invio.';
        END IF;
        RETURN jsonb_build_object('thread_id',existing.thread_id,'published',existing.published_at IS NOT NULL);
    END IF;
    IF message_id IS NULL OR message_body IS NULL OR length(trim(message_body)) NOT BETWEEN 1 AND 10000 THEN
        RAISE EXCEPTION 'Scrivi un messaggio da 1 a 10000 caratteri.';
    END IF;
    IF thread IS NULL THEN
        IF NOT EXISTS(SELECT 1 FROM public.users WHERE id=actor AND lower(ruolo)='titolare') THEN
            RAISE EXCEPTION 'Solo il Titolare puo iniziare una comunicazione.' USING ERRCODE='42501';
        END IF;
        INSERT INTO public.internal_threads(subject,created_by) VALUES(trim(title),actor) RETURNING id INTO thread;
    ELSIF NOT EXISTS(SELECT 1 FROM public.internal_threads t WHERE t.id=thread AND
        EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL)) THEN
        RAISE EXCEPTION 'Conversazione non disponibile.';
    END IF;
    INSERT INTO public.internal_messages(id,thread_id,sender_id,body) VALUES(message_id,thread,actor,trim(message_body));
    RETURN jsonb_build_object('thread_id',thread,'published',false);
END;
$$;

INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES('internal-communications','internal-communications',false,10485760,
    ARRAY['image/jpeg','image/png','image/webp','image/gif','application/pdf','text/plain',
    'application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'])
ON CONFLICT(id) DO UPDATE SET public=false,file_size_limit=EXCLUDED.file_size_limit,allowed_mime_types=EXCLUDED.allowed_mime_types;

CREATE OR REPLACE FUNCTION public.internal_file_allowed(object_name TEXT, writing BOOLEAN)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID; m public.internal_messages;
BEGIN
    SELECT id INTO actor FROM public.users WHERE auth_id=auth.uid();
    IF NOT public.internal_office_user(actor) THEN RETURN false; END IF;
    SELECT * INTO m FROM public.internal_messages WHERE id::text=split_part(object_name,'/',2)
        AND thread_id::text=split_part(object_name,'/',1);
    IF NOT FOUND OR array_length(string_to_array(object_name,'/'),1)<>3 THEN RETURN false; END IF;
    IF writing THEN RETURN m.sender_id=actor AND m.published_at IS NULL; END IF;
    RETURN (m.published_at IS NULL AND m.sender_id=actor) OR
        (m.published_at IS NOT NULL AND EXISTS(SELECT 1 FROM jsonb_array_elements(m.attachments) a WHERE a->>'path'=object_name));
END;
$$;
DROP POLICY IF EXISTS internal_files_read ON storage.objects;
CREATE POLICY internal_files_read ON storage.objects FOR SELECT TO authenticated
    USING(bucket_id='internal-communications' AND public.internal_file_allowed(name,false));
DROP POLICY IF EXISTS internal_files_insert ON storage.objects;
CREATE POLICY internal_files_insert ON storage.objects FOR INSERT TO authenticated
    WITH CHECK(bucket_id='internal-communications' AND public.internal_file_allowed(name,true));
DROP POLICY IF EXISTS internal_files_update ON storage.objects;
CREATE POLICY internal_files_update ON storage.objects FOR UPDATE TO authenticated
    USING(bucket_id='internal-communications' AND public.internal_file_allowed(name,true))
    WITH CHECK(bucket_id='internal-communications' AND public.internal_file_allowed(name,true));
-- Restrictive guards also protect this bucket when older installations have broad storage policies.
DROP POLICY IF EXISTS internal_files_guard ON storage.objects;
CREATE POLICY internal_files_guard ON storage.objects AS RESTRICTIVE FOR ALL TO authenticated
    USING(bucket_id<>'internal-communications' OR public.internal_file_allowed(name,false))
    WITH CHECK(bucket_id<>'internal-communications' OR public.internal_file_allowed(name,true));
DROP POLICY IF EXISTS internal_files_no_delete ON storage.objects;
CREATE POLICY internal_files_no_delete ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
    USING(bucket_id<>'internal-communications');

CREATE OR REPLACE FUNCTION public.publish_internal_message(message_id UUID, files JSONB DEFAULT '[]')
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor(); m public.internal_messages; item JSONB; recipient UUID; object_size BIGINT;
BEGIN
    SELECT * INTO m FROM public.internal_messages WHERE id=message_id FOR UPDATE;
    IF NOT FOUND OR m.sender_id<>actor THEN RAISE EXCEPTION 'Messaggio non disponibile.' USING ERRCODE='42501'; END IF;
    IF m.published_at IS NOT NULL THEN RETURN m.thread_id; END IF;
    IF files IS NULL OR jsonb_typeof(files)<>'array' OR jsonb_array_length(files)>5 THEN
        RAISE EXCEPTION 'Massimo 5 allegati per messaggio.';
    END IF;
    IF (SELECT count(DISTINCT value->>'path') FROM jsonb_array_elements(files))<>jsonb_array_length(files) THEN
        RAISE EXCEPTION 'Allegati duplicati.';
    END IF;
    FOR item IN SELECT * FROM jsonb_array_elements(files) LOOP
        IF COALESCE(length(trim(item->>'name')),0) NOT BETWEEN 1 AND 200 OR
            split_part(item->>'path','/',1)<>m.thread_id::text OR split_part(item->>'path','/',2)<>m.id::text OR
            NOT public.internal_file_allowed(item->>'path',true) THEN RAISE EXCEPTION 'Allegato non valido.'; END IF;
        SELECT (metadata->>'size')::bigint INTO object_size FROM storage.objects
            WHERE bucket_id='internal-communications' AND name=item->>'path';
        IF NOT FOUND OR object_size IS NULL OR object_size NOT BETWEEN 1 AND 10485760 THEN
            RAISE EXCEPTION 'Caricamento allegato incompleto. Riprova.';
        END IF;
    END LOOP;
    UPDATE public.internal_messages SET attachments=files,published_at=clock_timestamp() WHERE id=m.id;
    UPDATE public.internal_threads SET updated_at=clock_timestamp() WHERE id=m.thread_id;
    FOR recipient IN SELECT id FROM public.users WHERE public.internal_office_user(id) AND id<>actor LOOP
        PERFORM public.enqueue_push('internal:'||m.id,recipient,'communication',m.thread_id,
            jsonb_build_object('reason','internal_thread','message_id',m.id));
    END LOOP;
    RETURN m.thread_id;
END;
$$;

-- Keep the existing validator unchanged for every other notification.
DO $$
BEGIN
    IF to_regprocedure('public.push_job_valid_before_internal(public.push_outbox)') IS NULL THEN
        ALTER FUNCTION public.push_job_valid(public.push_outbox) RENAME TO push_job_valid_before_internal;
    END IF;
END;
$$;
CREATE OR REPLACE FUNCTION public.push_job_valid(job public.push_outbox)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SET search_path=public AS $$
BEGIN
    IF job.kind='communication' AND job.payload->>'reason'='internal_thread' THEN
        RETURN job.expires_at>now() AND (SELECT enabled FROM public.push_settings WHERE singleton)
            AND public.internal_office_user(job.user_id) AND EXISTS(SELECT 1 FROM public.internal_messages
                WHERE id::text=job.payload->>'message_id' AND thread_id=job.entity_id
                AND published_at IS NOT NULL AND sender_id<>job.user_id);
    END IF;
    RETURN public.push_job_valid_before_internal(job);
END;
$$;

DO $$
DECLARE fn RECORD;
BEGIN
    FOR fn IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
        WHERE n.nspname='public' AND p.proname IN ('internal_office_user','internal_actor','list_internal_threads',
            'get_internal_messages','read_internal_thread','prepare_internal_message','publish_internal_message',
            'internal_file_allowed','push_job_valid','push_job_valid_before_internal') LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated',fn.signature);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role',fn.signature);
    END LOOP;
END;
$$;
GRANT EXECUTE ON FUNCTION public.internal_file_allowed(TEXT,BOOLEAN) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_internal_threads() TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_internal_messages(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.read_internal_thread(UUID,TIMESTAMPTZ) TO authenticated;
GRANT EXECUTE ON FUNCTION public.prepare_internal_message(UUID,UUID,TEXT,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.publish_internal_message(UUID,JSONB) TO authenticated;
COMMIT;
