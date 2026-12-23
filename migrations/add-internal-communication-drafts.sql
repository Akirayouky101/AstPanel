BEGIN;

CREATE OR REPLACE FUNCTION public.list_internal_threads()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor();
BEGIN
    RETURN COALESCE((SELECT jsonb_agg(row_data ORDER BY updated_at DESC,id DESC) FROM (
        SELECT t.id,t.subject,t.created_by,t.updated_at,concat_ws(' ',u.nome,u.cognome) AS creator,
            NOT EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL) AS is_draft,
            (SELECT count(*) FROM public.internal_messages m WHERE m.thread_id=t.id
                AND m.published_at IS NOT NULL AND m.sender_id<>actor AND m.published_at>
                COALESCE((SELECT read_at FROM public.internal_thread_reads WHERE thread_id=t.id AND user_id=actor),'-infinity')) AS unread
        FROM public.internal_threads t JOIN public.users u ON u.id=t.created_by
        WHERE EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL)
            OR (t.created_by=actor AND EXISTS(SELECT 1 FROM public.users WHERE id=actor AND lower(ruolo)='titolare')
                AND EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id
                    AND m.sender_id=actor AND m.published_at IS NULL))
    ) row_data),'[]');
END;
$$;

CREATE OR REPLACE FUNCTION public.get_internal_draft(conversation UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE actor UUID:=public.internal_actor(); draft JSONB;
BEGIN
    IF NOT EXISTS(SELECT 1 FROM public.users WHERE id=actor AND lower(ruolo)='titolare') THEN
        RAISE EXCEPTION 'Solo il Titolare puo modificare questa bozza.' USING ERRCODE='42501';
    END IF;
    SELECT jsonb_build_object('id',m.id,'subject',t.subject,'body',m.body,
        'attachments',m.attachments,'updated_at',t.updated_at)
    INTO draft
    FROM public.internal_threads t JOIN public.internal_messages m ON m.thread_id=t.id
    WHERE t.id=conversation AND t.created_by=actor AND m.sender_id=actor AND m.published_at IS NULL
        AND NOT EXISTS(SELECT 1 FROM public.internal_messages published
            WHERE published.thread_id=t.id AND published.published_at IS NOT NULL)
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
        IF existing.published_at IS NOT NULL THEN
            IF existing.thread_id IS DISTINCT FROM COALESCE(conversation,existing.thread_id) OR existing.body<>trim(message_body) THEN
                RAISE EXCEPTION 'Il tentativo precedente contiene un testo diverso. Completa o annulla prima l invio.';
            END IF;
            RETURN jsonb_build_object('thread_id',existing.thread_id,'published',true);
        END IF;
        IF NOT EXISTS(SELECT 1 FROM public.users WHERE id=actor AND lower(ruolo)='titolare') OR
            NOT EXISTS(SELECT 1 FROM public.internal_threads t WHERE t.id=existing.thread_id AND t.created_by=actor
                AND NOT EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL)) OR
            existing.thread_id IS DISTINCT FROM COALESCE(conversation,existing.thread_id) THEN
            RAISE EXCEPTION 'Bozza non disponibile.' USING ERRCODE='42501';
        END IF;
        IF title IS NULL OR length(trim(title)) NOT BETWEEN 1 AND 180 THEN
            RAISE EXCEPTION 'Inserisci un oggetto da 1 a 180 caratteri.';
        END IF;
        UPDATE public.internal_messages SET body=trim(message_body) WHERE id=existing.id;
        UPDATE public.internal_threads SET subject=trim(title),updated_at=clock_timestamp() WHERE id=existing.thread_id;
        RETURN jsonb_build_object('thread_id',existing.thread_id,'published',false);
    END IF;
    IF thread IS NULL THEN
        IF NOT EXISTS(SELECT 1 FROM public.users WHERE id=actor AND lower(ruolo)='titolare') THEN
            RAISE EXCEPTION 'Solo il Titolare puo iniziare una comunicazione.' USING ERRCODE='42501';
        END IF;
        IF title IS NULL OR length(trim(title)) NOT BETWEEN 1 AND 180 THEN
            RAISE EXCEPTION 'Inserisci un oggetto da 1 a 180 caratteri.';
        END IF;
        INSERT INTO public.internal_threads(subject,created_by) VALUES(trim(title),actor) RETURNING id INTO thread;
    ELSIF NOT EXISTS(SELECT 1 FROM public.internal_threads t WHERE t.id=thread AND
        (EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL)
            OR (t.created_by=actor AND EXISTS(SELECT 1 FROM public.users WHERE id=actor AND lower(ruolo)='titolare')
                AND NOT EXISTS(SELECT 1 FROM public.internal_messages m WHERE m.thread_id=t.id AND m.published_at IS NOT NULL)))) THEN
        RAISE EXCEPTION 'Conversazione non disponibile.';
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
        NOT EXISTS(SELECT 1 FROM public.internal_threads t WHERE t.id=m.thread_id AND t.created_by=actor
            AND NOT EXISTS(SELECT 1 FROM public.internal_messages published
                WHERE published.thread_id=t.id AND published.published_at IS NOT NULL)) OR
        NOT EXISTS(SELECT 1 FROM public.users WHERE id=actor AND lower(ruolo)='titolare') THEN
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

DROP POLICY IF EXISTS internal_files_delete ON storage.objects;
CREATE POLICY internal_files_delete ON storage.objects FOR DELETE TO authenticated
    USING(bucket_id='internal-communications' AND public.internal_file_allowed(name,true));
DROP POLICY IF EXISTS internal_files_no_delete ON storage.objects;
CREATE POLICY internal_files_no_delete ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
    USING(bucket_id<>'internal-communications' OR public.internal_file_allowed(name,true));

REVOKE ALL ON FUNCTION public.get_internal_draft(UUID) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.save_internal_draft(UUID,JSONB) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.get_internal_draft(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_internal_draft(UUID,JSONB) TO authenticated;

COMMIT;