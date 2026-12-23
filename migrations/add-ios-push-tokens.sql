BEGIN;

CREATE TABLE IF NOT EXISTS public.ios_push_tokens (
    token TEXT PRIMARY KEY CHECK (length(token) BETWEEN 20 AND 4096),
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ios_push_tokens_user_idx ON public.ios_push_tokens(user_id);
ALTER TABLE public.ios_push_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ios_push_tokens FROM anon, authenticated;
GRANT ALL ON public.ios_push_tokens TO service_role;

CREATE OR REPLACE FUNCTION public.register_ios_push_token(device_token TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE owner_id UUID;
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Accesso richiesto.' USING ERRCODE = '42501'; END IF;
    SELECT id INTO STRICT owner_id FROM public.users WHERE auth_id = auth.uid();
    IF device_token IS NULL OR length(device_token) NOT BETWEEN 20 AND 4096 THEN
        RAISE EXCEPTION 'Token dispositivo non valido.';
    END IF;
    INSERT INTO public.ios_push_tokens(token, user_id, updated_at)
    VALUES(device_token, owner_id, now())
    ON CONFLICT(token) DO UPDATE SET user_id = EXCLUDED.user_id, updated_at = EXCLUDED.updated_at;
END;
$$;

CREATE OR REPLACE FUNCTION public.unregister_ios_push_token(device_token TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Accesso richiesto.' USING ERRCODE = '42501'; END IF;
    DELETE FROM public.ios_push_tokens t
    USING public.users u
    WHERE t.token = device_token AND t.user_id = u.id AND u.auth_id = auth.uid();
END;
$$;

REVOKE ALL ON FUNCTION public.register_ios_push_token(TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.unregister_ios_push_token(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_ios_push_token(TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unregister_ios_push_token(TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.queue_clock_push(at_time TIMESTAMPTZ DEFAULT now())
RETURNS VOID LANGUAGE plpgsql SET search_path = public AS $$
DECLARE u RECORD; p RECORD; s RECORD; t RECORD; recipient UUID;
BEGIN
    IF NOT (SELECT enabled FROM public.push_settings WHERE singleton) THEN RETURN; END IF;
    UPDATE public.communications c SET stato='inviata',data_invio=now()
        WHERE c.stato='programmata' AND (to_jsonb(c)->>'data_programmata')::timestamptz<=at_time;
    FOR t IN SELECT id,(to_jsonb(tasks)->>'scadenza')::date AS due_date FROM public.tasks
        WHERE lower(stato) NOT IN ('completato','completata','annullato','annullata')
            AND (((to_jsonb(tasks)->>'scadenza')::date+time '23:59:59') AT TIME ZONE 'Europe/Rome')
                BETWEEN at_time AND at_time+interval '24 hours' LOOP
        FOR recipient IN SELECT * FROM public.push_task_recipients(t.id) LOOP
            PERFORM public.enqueue_push('deadline:'||t.id||':'||t.due_date,recipient,'task',t.id,
                jsonb_build_object('reason','deadline'),(t.due_date+time '23:59:59') AT TIME ZONE 'Europe/Rome');
        END LOOP;
    END LOOP;
    FOR u IN SELECT DISTINCT user_id FROM (
        SELECT user_id FROM public.android_push_tokens
        UNION SELECT user_id FROM public.ios_push_tokens
        UNION SELECT user_id FROM public.web_push_tokens
    ) devices LOOP
        FOR p IN SELECT * FROM public.clock_push_plan(u.user_id,at_time) LOOP
            SELECT * INTO s FROM public.clock_push_stages WHERE user_id=u.user_id AND day=p.day AND stage=p.stage;
            IF greatest(p.due_at,COALESCE(s.snoozed_until,p.due_at))<=at_time THEN
                PERFORM public.enqueue_push('clock:'||p.day||':'||p.stage||':'||COALESCE(s.revision,0),
                    u.user_id,'clock_reminder',u.user_id,jsonb_build_object('day',p.day,'stage',p.stage,
                    'revision',COALESCE(s.revision,0)), (p.day+CASE WHEN p.stage='entry' THEN time '18:00' ELSE time '23:59:59' END) AT TIME ZONE 'Europe/Rome');
            END IF;
        END LOOP;
    END LOOP;
END;
$$;

COMMIT;
