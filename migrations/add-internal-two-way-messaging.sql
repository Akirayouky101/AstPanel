BEGIN;

CREATE OR REPLACE FUNCTION public.list_internal_threads()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor();
BEGIN
    RETURN COALESCE((SELECT jsonb_agg(row_data ORDER BY updated_at DESC,id DESC) FROM (
        SELECT t.id,t.subject,t.created_by,t.updated_at,concat_ws(' ',u.nome,u.cognome) AS creator,
            NOT EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL) AS is_draft,
            EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id
                AND m.sender_id=actor AND m.published_at IS NULL) AS has_draft,
            (SELECT count(*) FROM public.internal_messages m WHERE m.thread_id=t.id
                AND m.published_at IS NOT NULL AND m.sender_id<>actor AND m.published_at>
                COALESCE((SELECT read_at FROM public.internal_thread_reads WHERE thread_id=t.id AND user_id=actor),'-infinity')) AS unread
        FROM public.internal_threads t JOIN public.users u ON u.id=t.created_by
        WHERE EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL)
            OR EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id
                AND m.sender_id=actor AND m.published_at IS NULL)
    ) row_data),'[]');
END;
$$;

CREATE OR REPLACE FUNCTION public.get_internal_draft(conversation UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor(); draft JSONB;
BEGIN
    SELECT jsonb_build_object('id',m.id,'subject',t.subject,'body',m.body,'attachments',m.attachments,
        'is_new_thread',NOT EXISTS(SELECT 1 FROM public.internal_messages published
            WHERE published.thread_id=t.id AND published.published_at IS NOT NULL))
    INTO draft
    FROM public.internal_threads t JOIN public.internal_messages m ON m.thread_id=t.id
    WHERE t.id=conversation AND m.sender_id=actor AND m.published_at IS NULL
        AND (EXISTS(SELECT 1 FROM public.internal_messages published
                WHERE published.thread_id=t.id AND published.published_at IS NOT NULL)
            OR t.created_by=actor)
    ORDER BY m.created_at DESC LIMIT 1;
    RETURN draft;
END;
$$;

CREATE OR REPLACE FUNCTION public.prepare_internal_message(message_id UUID, conversation UUID, title TEXT, message_body TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor(); existing public.internal_messages; thread UUID:=conversation;
BEGIN
    IF message_id IS NULL OR message_body IS NULL OR length(trim(message_body)) NOT BETWEEN 1 AND 10000 THEN
        RAISE EXCEPTION 'Scrivi un messaggio da 1 a 10000 caratteri.';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(message_id::text,0));
    SELECT * INTO existing FROM public.internal_messages WHERE id=message_id FOR UPDATE;
    IF FOUND THEN
        IF existing.sender_id<>actor THEN RAISE EXCEPTION 'Messaggio non disponibile.' USING ERRCODE='42501'; END IF;
        IF existing.thread_id IS DISTINCT FROM COALESCE(conversation,existing.thread_id) THEN
            RAISE EXCEPTION 'La bozza appartiene a un altra conversazione.';
        END IF;
        IF existing.published_at IS NOT NULL THEN
            IF existing.body<>trim(message_body) THEN
                RAISE EXCEPTION 'Il tentativo precedente e gia stato inviato con un testo diverso.';
            END IF;
            RETURN jsonb_build_object('thread_id',existing.thread_id,'published',true);
        END IF;
        IF NOT EXISTS(SELECT 1 FROM public.internal_threads t WHERE t.id=existing.thread_id AND
            (EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL)
                OR t.created_by=actor)) THEN
            RAISE EXCEPTION 'Bozza non disponibile.' USING ERRCODE='42501';
        END IF;
        IF NOT EXISTS(SELECT 1 FROM public.internal_messages m
            WHERE m.thread_id=existing.thread_id AND m.published_at IS NOT NULL) THEN
            IF title IS NULL OR length(trim(title)) NOT BETWEEN 1 AND 180 THEN
                RAISE EXCEPTION 'Inserisci un oggetto da 1 a 180 caratteri.';
            END IF;
            UPDATE public.internal_threads SET subject=trim(title) WHERE id=existing.thread_id;
        END IF;
        UPDATE public.internal_messages SET body=trim(message_body) WHERE id=existing.id;
        UPDATE public.internal_threads SET updated_at=clock_timestamp() WHERE id=existing.thread_id;
        RETURN jsonb_build_object('thread_id',existing.thread_id,'published',false);
    END IF;
    IF thread IS NULL THEN
        IF title IS NULL OR length(trim(title)) NOT BETWEEN 1 AND 180 THEN
            RAISE EXCEPTION 'Inserisci un oggetto da 1 a 180 caratteri.';
        END IF;
        INSERT INTO public.internal_threads(subject,created_by) VALUES(trim(title),actor) RETURNING id INTO thread;
    ELSIF NOT EXISTS(SELECT 1 FROM public.internal_threads t WHERE t.id=thread AND
        EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL)) THEN
        RAISE EXCEPTION 'Conversazione non disponibile.';
    ELSIF EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=thread
        AND m.sender_id=actor AND m.published_at IS NULL) THEN
        RAISE EXCEPTION 'Hai gia una bozza in questa conversazione. Aprila per continuare.';
    END IF;
    INSERT INTO public.internal_messages(id,thread_id,sender_id,body) VALUES(message_id,thread,actor,trim(message_body));
    UPDATE public.internal_threads SET updated_at=clock_timestamp() WHERE id=thread;
    RETURN jsonb_build_object('thread_id',thread,'published',false);
END;
$$;

CREATE OR REPLACE FUNCTION public.save_internal_draft(message_id UUID, files JSONB DEFAULT '[]')
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor(); m public.internal_messages; item JSONB; object_size BIGINT;
BEGIN
    SELECT * INTO m FROM public.internal_messages WHERE id=message_id FOR UPDATE;
    IF NOT FOUND OR m.sender_id<>actor OR m.published_at IS NOT NULL OR
        NOT EXISTS(SELECT 1 FROM public.internal_threads t WHERE t.id=m.thread_id AND
            (EXISTS(SELECT 1 FROM public.internal_messages published
                    WHERE published.thread_id=t.id AND published.published_at IS NOT NULL)
                OR t.created_by=actor)) THEN
        RAISE EXCEPTION 'Bozza non disponibile.' USING ERRCODE='42501';
    END IF;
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
    UPDATE public.internal_messages SET attachments=files WHERE id=m.id;
    UPDATE public.internal_threads SET updated_at=clock_timestamp() WHERE id=m.thread_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.publish_internal_message(message_id UUID, files JSONB DEFAULT '[]')
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE
    actor UUID:=public.internal_actor(); m public.internal_messages; item JSONB;
    recipient RECORD; object_size BIGINT; sender_name TEXT; sender_role TEXT;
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
    SELECT concat_ws(' ',nome,cognome),lower(ruolo) INTO sender_name,sender_role
    FROM public.users WHERE id=actor;
    UPDATE public.internal_messages SET attachments=files,published_at=clock_timestamp() WHERE id=m.id;
    UPDATE public.internal_threads SET updated_at=clock_timestamp() WHERE id=m.thread_id;
    FOR recipient IN SELECT u.id,concat_ws(' ',u.nome,u.cognome) AS display_name
        FROM public.users u WHERE public.internal_office_user(u.id) AND u.id<>actor AND
            ((sender_role='titolare' AND lower(u.ruolo) IN ('titolare','segreteria','tecnico')) OR
                (sender_role IN ('segreteria','tecnico') AND lower(u.ruolo)='titolare'))
    LOOP
        PERFORM public.enqueue_push('internal:'||m.id,recipient.id,'communication',m.thread_id,
            jsonb_build_object('reason','internal_thread','message_id',m.id,
                'notification_title',CASE WHEN sender_role='titolare'
                    THEN 'Comunicazione per ufficio da '||COALESCE(NULLIF(sender_name,''),'Titolare')
                    ELSE 'Comunicazione da ufficio per '||COALESCE(NULLIF(recipient.display_name,''),'Titolare') END,
                'notification_body','Apri per leggere il messaggio.'));
    END LOOP;
    RETURN m.thread_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.push_job_valid(job public.push_outbox)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SET search_path=public AS $$
DECLARE sender_role TEXT; sender_name TEXT; recipient_name TEXT;
BEGIN
    IF job.kind='communication' AND job.payload->>'reason'='internal_thread' THEN
        SELECT lower(sender.ruolo),concat_ws(' ',sender.nome,sender.cognome),concat_ws(' ',recipient.nome,recipient.cognome)
        INTO sender_role,sender_name,recipient_name
        FROM public.internal_messages m JOIN public.users sender ON sender.id=m.sender_id
            JOIN public.users recipient ON recipient.id=job.user_id
        WHERE m.id::text=job.payload->>'message_id' AND m.thread_id=job.entity_id
            AND m.published_at IS NOT NULL AND m.sender_id<>job.user_id
            AND public.internal_office_user(sender.id) AND public.internal_office_user(recipient.id);
        RETURN FOUND AND job.expires_at>now() AND (SELECT enabled FROM public.push_settings WHERE singleton)
            AND ((sender_role='titolare' AND lower((SELECT ruolo FROM public.users WHERE id=job.user_id)) IN ('titolare','segreteria','tecnico')) OR
                (sender_role IN ('segreteria','tecnico') AND lower((SELECT ruolo FROM public.users WHERE id=job.user_id))='titolare'))
            AND job.payload->>'notification_title'=CASE WHEN sender_role='titolare'
                THEN 'Comunicazione per ufficio da '||COALESCE(NULLIF(sender_name,''),'Titolare')
                ELSE 'Comunicazione da ufficio per '||COALESCE(NULLIF(recipient_name,''),'Titolare') END;
    END IF;
    RETURN public.push_job_valid_before_internal(job);
END;
$$;

COMMIT;