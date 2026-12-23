BEGIN;

CREATE TABLE IF NOT EXISTS public.push_settings (
    singleton BOOLEAN PRIMARY KEY DEFAULT true CHECK (singleton),
    enabled BOOLEAN NOT NULL DEFAULT false
);
INSERT INTO public.push_settings(singleton) VALUES(true) ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS public.web_push_tokens (
    token TEXT PRIMARY KEY CHECK (length(token) BETWEEN 20 AND 4096),
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS web_push_tokens_user_idx ON public.web_push_tokens(user_id);

CREATE TABLE IF NOT EXISTS public.push_outbox (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    event_key TEXT NOT NULL,
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN ('request_response','task','communication','approval','clock_reminder')),
    entity_id UUID NOT NULL,
    payload JSONB NOT NULL DEFAULT '{}',
    expires_at TIMESTAMPTZ NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','sending','sent','cancelled','failed')),
    attempts INTEGER NOT NULL DEFAULT 0,
    retry_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    lease_id UUID,
    sent_tokens TEXT[] NOT NULL DEFAULT '{}',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE(event_key,user_id)
);
CREATE INDEX IF NOT EXISTS push_outbox_pending_idx ON public.push_outbox(status,retry_at);

CREATE TABLE IF NOT EXISTS public.clock_push_days (
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    day DATE NOT NULL,
    muted BOOLEAN NOT NULL DEFAULT false,
    PRIMARY KEY(user_id,day)
);
CREATE TABLE IF NOT EXISTS public.clock_push_stages (
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    day DATE NOT NULL,
    stage TEXT NOT NULL CHECK (stage IN ('entry','break_start','break_end','end_day')),
    revision INTEGER NOT NULL DEFAULT 0,
    snoozed_until TIMESTAMPTZ,
    PRIMARY KEY(user_id,day,stage)
);

ALTER TABLE public.push_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.web_push_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.push_outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clock_push_days ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clock_push_stages ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.push_settings, public.web_push_tokens, public.push_outbox,
    public.clock_push_days, public.clock_push_stages FROM anon, authenticated;
GRANT ALL ON public.push_settings, public.web_push_tokens, public.push_outbox,
    public.clock_push_days, public.clock_push_stages TO service_role;

CREATE OR REPLACE FUNCTION public.push_client_state()
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE owner_id UUID; today DATE := (now() AT TIME ZONE 'Europe/Rome')::date;
BEGIN
    SELECT id INTO STRICT owner_id FROM public.users WHERE auth_id = auth.uid();
    RETURN jsonb_build_object('enabled',(SELECT enabled FROM public.push_settings WHERE singleton),
        'employee_id',owner_id,
        'muted',COALESCE((SELECT muted FROM public.clock_push_days WHERE user_id=owner_id AND day=today),false));
END;
$$;

CREATE OR REPLACE FUNCTION public.register_web_push_token(device_token TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE owner_id UUID;
BEGIN
    SELECT id INTO STRICT owner_id FROM public.users WHERE auth_id = auth.uid();
    IF device_token IS NULL OR length(device_token) NOT BETWEEN 20 AND 4096 THEN
        RAISE EXCEPTION 'Token dispositivo non valido.';
    END IF;
    INSERT INTO public.web_push_tokens(token,user_id) VALUES(device_token,owner_id)
    ON CONFLICT(token) DO UPDATE SET user_id=EXCLUDED.user_id,updated_at=now();
END;
$$;
CREATE OR REPLACE FUNCTION public.unregister_web_push_token(device_token TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Accesso richiesto.' USING ERRCODE='42501'; END IF;
    DELETE FROM public.web_push_tokens t USING public.users u
    WHERE t.token=device_token AND t.user_id=u.id AND u.auth_id=auth.uid();
END;
$$;

CREATE OR REPLACE FUNCTION public.push_is_office(role_name TEXT)
RETURNS BOOLEAN LANGUAGE sql IMMUTABLE AS $$
    SELECT lower(role_name) IN ('admin','amministratore','titolare','segreteria','superadmin','superuser');
$$;

CREATE OR REPLACE FUNCTION public.push_task_recipients(task_id UUID)
RETURNS SETOF UUID LANGUAGE sql STABLE SET search_path = public AS $$
    SELECT u.id FROM public.users u WHERE lower(u.stato)='attivo' AND EXISTS (
        SELECT 1 FROM public.tasks t WHERE t.id=task_id AND (
            t.assigned_user_id=u.id OR EXISTS (
                SELECT 1 FROM public.team_members m WHERE m.team_id=t.assigned_team_id AND m.user_id=u.id
            ) OR EXISTS (
                SELECT 1 FROM public.task_assignments a WHERE a.task_id=t.id AND a.user_id=u.id
            )
        )
    );
$$;

CREATE OR REPLACE FUNCTION public.push_communication_recipient(row_data JSONB, recipient UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SET search_path = public AS $$
    SELECT EXISTS(SELECT 1 FROM public.users u WHERE u.id=recipient AND lower(u.stato)='attivo' AND
        CASE row_data->>'destinatari'
            WHEN 'tutti' THEN true
            WHEN 'dipendenti' THEN true
            WHEN 'admin' THEN public.push_is_office(u.ruolo) OR lower(u.ruolo)='tecnico'
            WHEN 'specifici' THEN COALESCE(row_data->'destinatari_specifici',row_data->'utenti_specifici','[]'::jsonb) ? u.id::text
            ELSE false
        END);
$$;

CREATE OR REPLACE FUNCTION public.enqueue_push(event_name TEXT, recipient UUID, event_kind TEXT,
    entity UUID, details JSONB DEFAULT '{}', expires TIMESTAMPTZ DEFAULT now()+interval '1 day')
RETURNS VOID LANGUAGE sql SET search_path = public AS $$
    INSERT INTO public.push_outbox(event_key,user_id,kind,entity_id,payload,expires_at)
    SELECT event_name,recipient,event_kind,entity,details,expires
    WHERE (SELECT enabled FROM public.push_settings WHERE singleton)
        AND EXISTS(SELECT 1 FROM public.users WHERE id=recipient AND lower(stato)='attivo')
    ON CONFLICT(event_key,user_id) DO NOTHING;
$$;

-- Times are wall-clock times in Rome, independent of the server/device timezone.
CREATE OR REPLACE FUNCTION public.clock_push_plan(employee UUID, at_time TIMESTAMPTZ DEFAULT now())
RETURNS TABLE(stage TEXT,due_at TIMESTAMPTZ,day DATE) LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE
    local_now TIMESTAMP := at_time AT TIME ZONE 'Europe/Rome';
    workday DATE := local_now::date;
    row_data public.timbrature%ROWTYPE;
    lunch INTEGER;
    start_at TIMESTAMP;
    pause_start TIMESTAMP;
    pause_end TIMESTAMP;
    previous_work INTERVAL := interval '0';
    previous_break BOOLEAN := false;
BEGIN
    IF extract(isodow FROM workday)>5 THEN RETURN; END IF;
    IF EXISTS(SELECT 1 FROM public.clock_push_days d WHERE d.user_id=employee AND d.day=workday AND d.muted) THEN RETURN; END IF;
    SELECT greatest(COALESCE(u.pausa_pranzo_minuti,60),0) INTO lunch FROM public.users u
        WHERE u.id=employee AND lower(u.stato)='attivo';
    IF NOT FOUND THEN RETURN; END IF;
    IF EXISTS(SELECT 1 FROM public.timbrature t WHERE t.user_id=employee AND t.data=workday
        AND lower(t.tipo) IN ('ferie','malattia') AND lower(t.stato)='approved') OR
        EXISTS(SELECT 1 FROM public.requests r WHERE r.user_id=employee AND lower(r.tipo) IN ('ferie','malattia')
            AND lower(r.stato) IN ('approvata','approvato','approved')
            AND r.data_inizio<=workday AND COALESCE(r.data_fine,r.data_inizio)>=workday) THEN RETURN; END IF;
    SELECT * INTO row_data FROM public.timbrature t WHERE t.user_id=employee AND t.data=workday
        AND lower(t.stato)<>'rejected' AND t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL
        ORDER BY t.ora_ingresso LIMIT 1;
    IF NOT FOUND THEN
        IF local_now::time>='18:00' OR EXISTS(SELECT 1 FROM public.timbrature t WHERE t.user_id=employee
            AND t.data=workday AND t.ora_ingresso IS NOT NULL AND lower(t.stato)<>'rejected') THEN RETURN; END IF;
        RETURN QUERY SELECT 'entry'::text,(workday+time '08:00') AT TIME ZONE 'Europe/Rome',workday;
        RETURN;
    END IF;
    start_at := workday+row_data.ora_ingresso;
    SELECT COALESCE(sum(
        (t.ora_uscita-t.ora_ingresso)
        -CASE WHEN t.pausa_inizio IS NOT NULL AND t.pausa_fine IS NOT NULL
            THEN t.pausa_fine-t.pausa_inizio ELSE interval '0' END
    ),interval '0'),COALESCE(bool_or(t.pausa_inizio IS NOT NULL AND t.pausa_fine IS NOT NULL),false)
    INTO previous_work,previous_break FROM public.timbrature t WHERE t.user_id=employee AND t.data=workday
        AND lower(t.stato)<>'rejected' AND t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NOT NULL;
    IF row_data.pausa_inizio IS NULL THEN
        RETURN QUERY SELECT CASE WHEN lunch=0 OR previous_break THEN 'end_day' ELSE 'break_start' END,
            (start_at+CASE WHEN lunch=0 OR previous_break THEN interval '8 hours' ELSE interval '4 hours' END
                -previous_work) AT TIME ZONE 'Europe/Rome',workday;
    ELSIF row_data.pausa_fine IS NULL THEN
        pause_start := workday+row_data.pausa_inizio;
        IF pause_start<start_at THEN pause_start:=pause_start+interval '1 day'; END IF;
        RETURN QUERY SELECT 'break_end'::text,(pause_start+make_interval(mins=>lunch)) AT TIME ZONE 'Europe/Rome',workday;
    ELSE
        pause_start:=workday+row_data.pausa_inizio;
        pause_end:=workday+row_data.pausa_fine;
        IF pause_end<pause_start THEN pause_end:=pause_end+interval '1 day'; END IF;
        RETURN QUERY SELECT 'end_day'::text,(start_at+interval '8 hours'-previous_work+(pause_end-pause_start)) AT TIME ZONE 'Europe/Rome',workday;
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.clock_push_action(action_name TEXT, stage_name TEXT DEFAULT NULL,
    minutes INTEGER DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE owner_id UUID; p RECORD; today DATE := (now() AT TIME ZONE 'Europe/Rome')::date;
BEGIN
    SELECT id INTO STRICT owner_id FROM public.users WHERE auth_id=auth.uid();
    IF NOT (SELECT enabled FROM public.push_settings WHERE singleton) THEN RAISE EXCEPTION 'Promemoria Firebase non ancora attivi.'; END IF;
    IF action_name='mute_today' THEN
        INSERT INTO public.clock_push_days VALUES(owner_id,today,true)
        ON CONFLICT(user_id,day) DO UPDATE SET muted=true;
        UPDATE public.push_outbox SET status='cancelled' WHERE user_id=owner_id AND kind='clock_reminder'
            AND payload->>'day'=today::text AND status IN ('pending','sending');
    ELSIF action_name='snooze' THEN
        IF minutes IS NULL OR minutes NOT IN (15,30,60) THEN RAISE EXCEPTION 'Durata rinvio non valida.'; END IF;
        SELECT * INTO p FROM public.clock_push_plan(owner_id);
        IF NOT FOUND OR p.stage IS DISTINCT FROM stage_name OR p.due_at>now() THEN RAISE EXCEPTION 'Promemoria non più attuale. Aggiorna le timbrature.'; END IF;
        INSERT INTO public.clock_push_stages(user_id,day,stage,revision,snoozed_until)
        VALUES(owner_id,today,stage_name,1,now()+make_interval(mins=>minutes))
        ON CONFLICT(user_id,day,stage) DO UPDATE SET revision=clock_push_stages.revision+1,
            snoozed_until=EXCLUDED.snoozed_until;
        UPDATE public.push_outbox SET status='cancelled' WHERE user_id=owner_id AND kind='clock_reminder'
            AND payload->>'day'=today::text AND payload->>'stage'=stage_name AND status IN ('pending','sending');
    ELSE RAISE EXCEPTION 'Azione promemoria non valida.';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.clock_push_current()
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE owner_id UUID; p RECORD;
BEGIN
    SELECT id INTO STRICT owner_id FROM public.users WHERE auth_id=auth.uid();
    SELECT * INTO p FROM public.clock_push_plan(owner_id);
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF p.due_at>now() OR EXISTS(SELECT 1 FROM public.clock_push_stages
        WHERE user_id=owner_id AND day=p.day AND stage=p.stage AND snoozed_until>now()) THEN RETURN NULL; END IF;
    RETURN jsonb_build_object('stage',p.stage,'day',p.day);
END;
$$;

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
        SELECT user_id FROM public.android_push_tokens UNION SELECT user_id FROM public.web_push_tokens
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

CREATE OR REPLACE FUNCTION public.queue_entity_push()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n JSONB:=to_jsonb(NEW); o JSONB:=CASE WHEN TG_OP='UPDATE' THEN to_jsonb(OLD) ELSE '{}' END;
    recipient UUID; entity UUID; answer TEXT; old_answer TEXT; key TEXT;
BEGIN
    IF NOT (SELECT enabled FROM public.push_settings WHERE singleton) THEN RETURN NEW; END IF;
    entity:=(n->>'id')::uuid;
    IF TG_TABLE_NAME='requests' THEN
        answer:=COALESCE(NULLIF(trim(n->>'risposta'),''),NULLIF(trim(n->>'note'),''),'');
        old_answer:=COALESCE(NULLIF(trim(o->>'risposta'),''),NULLIF(trim(o->>'note'),''),'');
        IF TG_OP='UPDATE' AND n->>'user_id'=o->>'user_id' AND (
            (answer<>'' AND answer<>old_answer) OR (n->>'stato' IS DISTINCT FROM o->>'stato' AND n->>'stato'<>'pendente')) THEN
            PERFORM public.enqueue_push('request:'||entity||':'||md5((n->>'stato')||answer||COALESCE(n->>'updated_at','')),
                (n->>'user_id')::uuid,'request_response',entity);
        END IF;
    ELSIF TG_TABLE_NAME IN ('tasks','task_assignments','team_members') THEN
        IF TG_TABLE_NAME='tasks' THEN
            IF TG_OP='UPDATE' AND (n-'updated_at')=(o-'updated_at') THEN RETURN NEW; END IF;
        ELSIF TG_TABLE_NAME='task_assignments' THEN entity:=(n->>'task_id')::uuid;
        ELSE
            FOR entity IN SELECT id FROM public.tasks WHERE assigned_team_id=(n->>'team_id')::uuid
                AND lower(stato) NOT IN ('completato','annullato') LOOP
                PERFORM public.enqueue_push('team:'||entity||':'||(n->>'user_id')||':'||COALESCE(n->>'created_at',now()::text),
                    (n->>'user_id')::uuid,'task',entity);
            END LOOP;
            RETURN NEW;
        END IF;
        FOR recipient IN SELECT * FROM public.push_task_recipients(entity) LOOP
            PERFORM public.enqueue_push('task:'||entity||':'||md5(n::text),recipient,'task',entity);
        END LOOP;
    ELSIF TG_TABLE_NAME='communications' THEN
        IF n->>'stato'='inviata' AND (TG_OP='INSERT' OR o->>'stato' IS DISTINCT FROM 'inviata') THEN
            FOR recipient IN SELECT id FROM public.users WHERE public.push_communication_recipient(n,id) LOOP
                PERFORM public.enqueue_push('communication:'||entity||':'||COALESCE(n->>'data_invio',n->>'created_at'),
                    recipient,'communication',entity);
            END LOOP;
        END IF;
    ELSIF TG_TABLE_NAME='richieste_preventivo_fornitori' THEN
        IF TG_OP='UPDATE' AND n->>'approvazione_stato' IS DISTINCT FROM o->>'approvazione_stato'
            AND n->>'approvazione_stato' IN ('approvata','rifiutata','modifica_approvata','presa_visione') THEN
            FOR recipient IN SELECT id FROM public.users WHERE public.push_is_office(ruolo) LOOP
                PERFORM public.enqueue_push('approval:'||entity||':'||md5(n::text),recipient,'approval',entity);
            END LOOP;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DO $$
DECLARE tab TEXT;
BEGIN
    FOREACH tab IN ARRAY ARRAY['requests','tasks','task_assignments','team_members','communications','richieste_preventivo_fornitori'] LOOP
        IF to_regclass('public.'||tab) IS NOT NULL THEN
            EXECUTE format('DROP TRIGGER IF EXISTS unified_firebase_push ON public.%I',tab);
            EXECUTE format('CREATE TRIGGER unified_firebase_push AFTER INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.queue_entity_push()',tab);
        END IF;
    END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public.push_job_valid(job public.push_outbox)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE p RECORD; row_data JSONB;
BEGIN
    IF job.expires_at<=now() OR NOT (SELECT enabled FROM public.push_settings WHERE singleton) OR
        NOT EXISTS(SELECT 1 FROM public.users WHERE id=job.user_id AND lower(stato)='attivo') THEN RETURN false; END IF;
    CASE job.kind
    WHEN 'clock_reminder' THEN
        SELECT * INTO p FROM public.clock_push_plan(job.user_id);
        RETURN FOUND AND p.day::text=job.payload->>'day' AND p.stage=job.payload->>'stage' AND p.due_at<=now()
            AND COALESCE((SELECT revision FROM public.clock_push_stages WHERE user_id=job.user_id AND day=p.day AND stage=p.stage),0)
                =(job.payload->>'revision')::integer;
    WHEN 'task' THEN RETURN EXISTS(SELECT 1 FROM public.push_task_recipients(job.entity_id) r WHERE r=job.user_id)
        AND (job.payload->>'reason' IS DISTINCT FROM 'deadline' OR EXISTS(SELECT 1 FROM public.tasks
            WHERE id=job.entity_id AND lower(stato) NOT IN ('completato','completata','annullato','annullata')));
    WHEN 'request_response' THEN RETURN EXISTS(SELECT 1 FROM public.requests WHERE id=job.entity_id AND user_id=job.user_id);
    WHEN 'communication' THEN
        SELECT to_jsonb(c) INTO row_data FROM public.communications c WHERE id=job.entity_id;
        RETURN row_data->>'stato'='inviata' AND public.push_communication_recipient(row_data,job.user_id);
    WHEN 'approval' THEN RETURN EXISTS(SELECT 1 FROM public.users WHERE id=job.user_id AND public.push_is_office(ruolo));
    ELSE RETURN false;
    END CASE;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_push_jobs()
RETURNS SETOF public.push_outbox LANGUAGE plpgsql SET search_path = public AS $$
DECLARE job public.push_outbox;
BEGIN
    PERFORM public.queue_clock_push();
    UPDATE public.push_outbox SET status='failed' WHERE attempts>=8
        AND (status='pending' OR (status='sending' AND retry_at<=now()));
    FOR job IN SELECT * FROM public.push_outbox WHERE attempts<8 AND
        ((status='pending' AND retry_at<=now()) OR (status='sending' AND retry_at<now()))
        ORDER BY created_at FOR UPDATE SKIP LOCKED LIMIT 100 LOOP
        IF NOT COALESCE(public.push_job_valid(job),false) THEN
            UPDATE public.push_outbox SET status='cancelled' WHERE id=job.id;
        ELSE
            UPDATE public.push_outbox SET status='sending',attempts=attempts+1,
                lease_id=gen_random_uuid(),retry_at=now()+interval '10 minutes' WHERE id=job.id RETURNING * INTO job;
            RETURN NEXT job;
        END IF;
    END LOOP;
END;
$$;

-- pg_net calls stay server-side. Store the existing webhook secret in Vault, never in this file.
CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE OR REPLACE FUNCTION public.wake_firebase_push()
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE webhook_secret TEXT;
BEGIN
    IF NOT (SELECT enabled FROM public.push_settings WHERE singleton) THEN RETURN; END IF;
    SELECT decrypted_secret INTO STRICT webhook_secret FROM vault.decrypted_secrets WHERE name='zg_push_webhook_secret';
    PERFORM net.http_post(url:='https://hrqhckksrunniqnzqogk.supabase.co/functions/v1/unified-push',
        headers:=jsonb_build_object('Content-Type','application/json','x-request-push-secret',webhook_secret),
        body:='{}'::jsonb,timeout_milliseconds:=10000);
END;
$$;
CREATE OR REPLACE FUNCTION public.wake_firebase_push_trigger()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    PERFORM public.wake_firebase_push();
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_unified_push_enabled(active BOOLEAN)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF active IS NULL THEN RAISE EXCEPTION 'Specificare true o false.'; END IF;
    IF active AND (SELECT count(*) FROM vault.decrypted_secrets
        WHERE name='zg_push_webhook_secret' AND length(decrypted_secret)>=20)<>1 THEN
        RAISE EXCEPTION 'Configurare in Vault un solo zg_push_webhook_secret (stesso valore di REQUEST_PUSH_WEBHOOK_SECRET).';
    END IF;
    UPDATE public.push_settings SET enabled=active WHERE singleton;
    IF active THEN PERFORM public.wake_firebase_push(); END IF;
END;
$$;
DROP TRIGGER IF EXISTS wake_firebase_push ON public.push_outbox;
CREATE TRIGGER wake_firebase_push AFTER INSERT ON public.push_outbox
    FOR EACH ROW EXECUTE FUNCTION public.wake_firebase_push_trigger();

DO $$
BEGIN
    IF NOT EXISTS(SELECT 1 FROM cron.job WHERE jobname='zg-firebase-push') THEN
        PERFORM cron.schedule('zg-firebase-push','*/5 * * * *','SELECT public.wake_firebase_push()');
    END IF;
END;
$$;

-- Private helpers must not be callable through the public PostgREST API.
DO $$
DECLARE fn RECORD;
BEGIN
    FOR fn IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
        WHERE n.nspname='public' AND p.proname IN ('push_client_state','register_web_push_token','unregister_web_push_token',
        'push_is_office','push_task_recipients','push_communication_recipient','enqueue_push','clock_push_plan',
        'clock_push_action','clock_push_current','queue_clock_push','queue_entity_push','push_job_valid','claim_push_jobs',
        'wake_firebase_push','wake_firebase_push_trigger','set_unified_push_enabled') LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated',fn.signature);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role',fn.signature);
    END LOOP;
END;
$$;
GRANT EXECUTE ON FUNCTION public.push_client_state() TO authenticated;
GRANT EXECUTE ON FUNCTION public.register_web_push_token(TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unregister_web_push_token(TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.clock_push_action(TEXT,TEXT,INTEGER) TO authenticated;
GRANT EXECUTE ON FUNCTION public.clock_push_current() TO authenticated;
COMMIT;
