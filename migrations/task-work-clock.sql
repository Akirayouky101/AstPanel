-- Experimental: not ready for deployment or client activation.
-- Test against the effective RLS/schema and complete the admin summary and native flows first.
-- Apply task-authorization.sql first; assignment tables must not be client-writable.
BEGIN;

DO $$
BEGIN
    IF to_regprocedure('public.task_auth_is_assigned(uuid)') IS NULL
       OR to_regprocedure('public.task_auth_actor()') IS NULL
       OR to_regprocedure('public.task_auth_is_admin()') IS NULL THEN
        RAISE EXCEPTION 'Applicare prima task-authorization.sql.';
    END IF;
END;
$$;

CREATE TABLE IF NOT EXISTS public.task_work_sessions (
    id uuid PRIMARY KEY,
    task_id uuid NOT NULL REFERENCES public.tasks(id),
    user_id uuid NOT NULL REFERENCES public.users(id),
    started_at timestamptz NOT NULL,
    ended_at timestamptz,
    CHECK (ended_at IS NULL OR ended_at >= started_at)
);
CREATE UNIQUE INDEX IF NOT EXISTS task_work_one_open_per_user
    ON public.task_work_sessions(user_id) WHERE ended_at IS NULL;

CREATE TABLE IF NOT EXISTS public.task_work_pauses (
    id uuid PRIMARY KEY,
    session_id uuid NOT NULL REFERENCES public.task_work_sessions(id),
    started_at timestamptz NOT NULL,
    ended_at timestamptz,
    CHECK (ended_at IS NULL OR ended_at >= started_at)
);
CREATE UNIQUE INDEX IF NOT EXISTS task_work_one_open_pause
    ON public.task_work_pauses(session_id) WHERE ended_at IS NULL;

CREATE TABLE IF NOT EXISTS public.task_work_requests (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES public.users(id),
    task_id uuid NOT NULL REFERENCES public.tasks(id),
    action text NOT NULL,
    result jsonb
);
ALTER TABLE public.task_work_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.task_work_pauses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.task_work_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.task_work_sessions, public.task_work_pauses, public.task_work_requests FROM PUBLIC, anon, authenticated;
DO $$
DECLARE tbl text; cols text; r text;
BEGIN
    FOREACH tbl IN ARRAY ARRAY['task_work_sessions', 'task_work_pauses', 'task_work_requests'] LOOP
        SELECT string_agg(format('%I', attname), ', ' ORDER BY attnum) INTO cols
        FROM pg_attribute WHERE attrelid = ('public.' || tbl)::regclass AND attnum > 0 AND NOT attisdropped;
        EXECUTE format('REVOKE SELECT (%1$s), INSERT (%1$s), UPDATE (%1$s), REFERENCES (%1$s)
            ON public.%2$I FROM PUBLIC, anon, authenticated', cols, tbl);
        FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
            IF has_any_column_privilege(r, 'public.' || tbl, 'INSERT')
               OR has_any_column_privilege(r, 'public.' || tbl, 'UPDATE')
               OR has_table_privilege(r, 'public.' || tbl, 'DELETE')
               OR has_table_privilege(r, 'public.' || tbl, 'TRUNCATE')
               OR has_table_privilege(r, 'public.' || tbl, 'TRIGGER')
               OR ((r = 'anon' OR tbl = 'task_work_requests')
                   AND has_any_column_privilege(r, 'public.' || tbl, 'SELECT')) THEN
                RAISE EXCEPTION 'Scritture ereditate inattese per % su %.', r, tbl;
            END IF;
        END LOOP;
    END LOOP;
END;
$$;

DROP POLICY IF EXISTS task_work_sessions_read ON public.task_work_sessions;
CREATE POLICY task_work_sessions_read ON public.task_work_sessions AS RESTRICTIVE FOR SELECT TO authenticated USING (
    public.task_auth_actor() = task_work_sessions.user_id OR
    (public.task_auth_is_admin()
     AND EXISTS (SELECT 1 FROM public.tasks t WHERE t.id = task_work_sessions.task_id))
);
DROP POLICY IF EXISTS task_work_pauses_read ON public.task_work_pauses;
CREATE POLICY task_work_pauses_read ON public.task_work_pauses AS RESTRICTIVE FOR SELECT TO authenticated USING (
    EXISTS (SELECT 1 FROM public.task_work_sessions s WHERE s.id = task_work_pauses.session_id)
);
DROP POLICY IF EXISTS task_work_sessions_select ON public.task_work_sessions;
CREATE POLICY task_work_sessions_select ON public.task_work_sessions FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS task_work_pauses_select ON public.task_work_pauses;
CREATE POLICY task_work_pauses_select ON public.task_work_pauses FOR SELECT TO authenticated USING (true);
GRANT SELECT ON public.task_work_sessions, public.task_work_pauses TO authenticated;

CREATE OR REPLACE FUNCTION public.task_work_action(p_request_id uuid, p_task_id uuid, p_action text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid;
    task_row public.tasks%ROWTYPE;
    receipt public.task_work_requests%ROWTYPE;
    current_session public.task_work_sessions%ROWTYPE;
    current_pause public.task_work_pauses%ROWTYPE;
    stamp timestamptz;
    outcome jsonb;
BEGIN
    actor := public.task_auth_actor();
    PERFORM 1 FROM public.users WHERE id = actor FOR UPDATE;
    IF actor IS NULL THEN RAISE EXCEPTION 'Accesso non consentito.' USING ERRCODE = '42501'; END IF;
    IF p_request_id IS NULL OR p_task_id IS NULL OR p_action NOT IN ('start', 'pause', 'resume', 'finish') OR p_action IS NULL THEN
        RAISE EXCEPTION 'Azione non valida.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO receipt FROM public.task_work_requests WHERE id = p_request_id FOR UPDATE;
    IF FOUND THEN
        IF receipt.user_id <> actor OR receipt.task_id <> p_task_id OR receipt.action <> p_action THEN
            RAISE EXCEPTION 'Identificativo già utilizzato per un’altra azione.' USING ERRCODE = '22023';
        END IF;
        IF receipt.result IS NOT NULL THEN RETURN receipt.result; END IF;
    END IF;
    SELECT * INTO task_row FROM public.tasks WHERE id = p_task_id FOR SHARE;
    IF NOT FOUND OR NOT public.task_auth_is_assigned(p_task_id) THEN
        RAISE EXCEPTION 'Lavorazione non assegnata.' USING ERRCODE = '42501';
    END IF;
    INSERT INTO public.task_work_requests(id, user_id, task_id, action)
    VALUES (p_request_id, actor, p_task_id, p_action) ON CONFLICT (id) DO NOTHING;
    SELECT * INTO receipt FROM public.task_work_requests WHERE id = p_request_id FOR UPDATE;
    IF receipt.user_id <> actor OR receipt.task_id <> p_task_id OR receipt.action <> p_action THEN
        RAISE EXCEPTION 'Identificativo già utilizzato per un’altra azione.' USING ERRCODE = '22023';
    END IF;
    IF receipt.result IS NOT NULL THEN RETURN receipt.result; END IF;

    SELECT * INTO current_session FROM public.task_work_sessions WHERE user_id = actor AND ended_at IS NULL FOR UPDATE;
    stamp := clock_timestamp();
    IF p_action = 'start' THEN
        IF current_session.id IS NOT NULL THEN
            RAISE EXCEPTION 'È già aperta una sessione su una lavorazione.' USING ERRCODE = '23505';
        END IF;
        IF lower(coalesce(task_row.stato, 'da_fare')) IN ('completato', 'completata', 'annullato', 'annullata') THEN
            RAISE EXCEPTION 'La lavorazione non è aperta.' USING ERRCODE = '22023';
        END IF;
        INSERT INTO public.task_work_sessions(id, task_id, user_id, started_at)
        VALUES (p_request_id, p_task_id, actor, stamp) RETURNING * INTO current_session;
    ELSE
        IF current_session.id IS NULL OR current_session.task_id <> p_task_id THEN
            RAISE EXCEPTION 'Nessuna sessione aperta su questa lavorazione.' USING ERRCODE = '22023';
        END IF;
        SELECT * INTO current_pause FROM public.task_work_pauses
        WHERE session_id = current_session.id AND ended_at IS NULL FOR UPDATE;
        IF p_action = 'pause' THEN
            IF current_pause.id IS NOT NULL THEN RAISE EXCEPTION 'La sessione è già in pausa.' USING ERRCODE = '22023'; END IF;
            INSERT INTO public.task_work_pauses(id, session_id, started_at) VALUES (p_request_id, current_session.id, stamp);
        ELSIF p_action = 'resume' THEN
            IF current_pause.id IS NULL THEN RAISE EXCEPTION 'La sessione non è in pausa.' USING ERRCODE = '22023'; END IF;
            UPDATE public.task_work_pauses SET ended_at = stamp WHERE id = current_pause.id;
        ELSE
            IF current_pause.id IS NOT NULL THEN
                UPDATE public.task_work_pauses SET ended_at = stamp WHERE id = current_pause.id;
            END IF;
            UPDATE public.task_work_sessions SET ended_at = stamp WHERE id = current_session.id RETURNING * INTO current_session;
        END IF;
    END IF;
    outcome := jsonb_build_object('session_id', current_session.id, 'task_id', p_task_id, 'action', p_action, 'at', stamp);
    UPDATE public.task_work_requests SET result = outcome WHERE id = p_request_id;
    RETURN outcome;
END;
$$;
REVOKE ALL ON FUNCTION public.task_work_action(uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.task_work_action(uuid, uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.task_work_my_state(p_task_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid; result jsonb;
BEGIN
    actor := public.task_auth_actor();
    IF actor IS NULL OR NOT public.task_auth_is_assigned(p_task_id) THEN
        RAISE EXCEPTION 'Lavorazione non assegnata.' USING ERRCODE = '42501';
    END IF;
    SELECT jsonb_build_object(
        'sessions', coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id', s.id, 'task_id', s.task_id, 'started_at', s.started_at, 'ended_at', s.ended_at,
            'pauses', coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.started_at) FROM public.task_work_pauses p WHERE p.session_id = s.id), '[]'::jsonb)
        ) ORDER BY s.started_at) FROM public.task_work_sessions s WHERE s.user_id = actor AND s.task_id = p_task_id), '[]'::jsonb),
        'open_task_id', (SELECT s.task_id FROM public.task_work_sessions s WHERE s.user_id = actor AND s.ended_at IS NULL),
        'server_now', clock_timestamp()
    ) INTO result;
    RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.task_work_my_state(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.task_work_my_state(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.task_work_admin_summary(p_task_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS $$
DECLARE root_id uuid; result jsonb;
BEGIN
    IF NOT public.task_auth_is_admin() THEN
        RAISE EXCEPTION 'Accesso amministrativo richiesto.' USING ERRCODE = '42501';
    END IF;
    WITH RECURSIVE ancestors AS (
        SELECT t.id, t.parent_task_id, ARRAY[t.id] AS path
        FROM public.tasks t WHERE t.id = p_task_id
        UNION ALL
        SELECT t.id, t.parent_task_id, a.path || t.id
        FROM ancestors a JOIN public.tasks t ON t.id = a.parent_task_id
        WHERE NOT t.id = ANY(a.path)
    )
    SELECT id INTO root_id FROM ancestors WHERE parent_task_id IS NULL LIMIT 1;
    IF root_id IS NULL THEN
        RAISE EXCEPTION 'Lavorazione principale non disponibile o collegamento non valido.' USING ERRCODE = '22023';
    END IF;

    WITH RECURSIVE interventions AS (
        SELECT t.id, t.titolo, ARRAY[t.id] AS path FROM public.tasks t WHERE t.id = root_id
        UNION ALL
        SELECT t.id, t.titolo, i.path || t.id
        FROM interventions i JOIN public.tasks t ON t.parent_task_id = i.id
        WHERE NOT t.id = ANY(i.path)
    )
    SELECT jsonb_build_object(
        'root_task_id', root_id,
        'visibility_unverified', true,
        'sessions', coalesce(jsonb_agg(jsonb_build_object(
            'id', s.id, 'task_id', s.task_id, 'task_title', i.titolo,
            'user_id', s.user_id,
            'user_name', coalesce(nullif(btrim(concat_ws(' ', u.nome, u.cognome)), ''), 'Dipendente ' || s.user_id::text),
            'started_at', s.started_at, 'ended_at', s.ended_at,
            'pauses', coalesce((SELECT jsonb_agg(jsonb_build_object(
                'started_at', p.started_at, 'ended_at', p.ended_at
            ) ORDER BY p.started_at) FROM public.task_work_pauses p WHERE p.session_id = s.id), '[]'::jsonb)
        ) ORDER BY s.started_at) FILTER (WHERE s.id IS NOT NULL), '[]'::jsonb)
    ) INTO result
    FROM interventions i
    LEFT JOIN public.task_work_sessions s ON s.task_id = i.id
    LEFT JOIN public.users u ON u.id = s.user_id;
    RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.task_work_admin_summary(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.task_work_admin_summary(uuid) TO authenticated;

DROP TRIGGER IF EXISTS task_work_protect_progress ON public.tasks;

NOTIFY pgrst, 'reload schema';
COMMIT;
