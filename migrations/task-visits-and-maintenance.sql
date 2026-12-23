-- Manual SQL for GestioneLavorazioni. Read-only precheck remains separate.
-- Preserves warehouse triggers and existing task closure behavior.
BEGIN;

ALTER TABLE public.tasks
    ADD COLUMN IF NOT EXISTS visit_kind text;

-- Leave historical rows unchanged: an UPDATE would fire existing task triggers.
-- A linked historical task is not necessarily a return or a maintenance visit.

ALTER TABLE public.tasks
    DROP CONSTRAINT IF EXISTS tasks_visit_kind_check;
ALTER TABLE public.tasks
    ADD CONSTRAINT tasks_visit_kind_check
    CHECK (visit_kind IS NULL OR visit_kind IN ('initial', 'return', 'maintenance'));

CREATE OR REPLACE FUNCTION public.normalize_task_visit_kind()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NEW.visit_kind = 'initial' AND NEW.parent_task_id IS NOT NULL THEN
        RAISE EXCEPTION 'Un intervento iniziale non puo avere una lavorazione madre.'
            USING ERRCODE = '22023';
    END IF;
    IF NEW.visit_kind IN ('return', 'maintenance') AND NEW.parent_task_id IS NULL THEN
        RAISE EXCEPTION 'Rientri e manutenzioni devono essere collegati alla lavorazione principale.'
            USING ERRCODE = '22023';
    END IF;
    IF NEW.parent_task_id IS NOT NULL THEN
        IF EXISTS (
            WITH RECURSIVE chain(id, parent_id, path) AS (
                SELECT t.id, t.parent_task_id, ARRAY[t.id]
                FROM public.tasks t WHERE t.id = NEW.parent_task_id
                UNION ALL
                SELECT t.id, t.parent_task_id, chain.path || t.id
                FROM public.tasks t JOIN chain ON t.id = chain.parent_id
                WHERE NOT t.id = ANY(chain.path)
            )
            SELECT 1 FROM chain WHERE id = NEW.id
        ) THEN
            RAISE EXCEPTION 'Collegamento circolare tra lavorazioni.' USING ERRCODE = '22023';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS task_visit_kind_normalize ON public.tasks;
CREATE TRIGGER task_visit_kind_normalize
    BEFORE INSERT OR UPDATE OF visit_kind
    ON public.tasks FOR EACH ROW
    EXECUTE FUNCTION public.normalize_task_visit_kind();

CREATE OR REPLACE FUNCTION public.task_visit_kind_admin_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF current_setting('role', true) IN ('anon', 'authenticated')
       AND NEW.visit_kind IS DISTINCT FROM OLD.visit_kind
       AND public.task_auth_is_admin() IS NOT TRUE THEN
        RAISE EXCEPTION 'La classificazione degli interventi e riservata agli amministratori.'
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.task_visit_kind_admin_guard() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS task_visit_kind_admin_guard ON public.tasks;
CREATE TRIGGER task_visit_kind_admin_guard
    BEFORE UPDATE OF visit_kind ON public.tasks
    FOR EACH ROW EXECUTE FUNCTION public.task_visit_kind_admin_guard();

CREATE INDEX IF NOT EXISTS idx_tasks_visit_kind ON public.tasks(visit_kind);
CREATE INDEX IF NOT EXISTS idx_tasks_parent_visit_kind
    ON public.tasks(parent_task_id, visit_kind);

CREATE OR REPLACE FUNCTION public.task_work_admin_summary(p_task_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE root_id uuid;
    result jsonb;
BEGIN
    IF public.task_auth_is_admin() IS NOT TRUE THEN
        RAISE EXCEPTION 'Accesso amministrativo richiesto.' USING ERRCODE = '42501';
    END IF;

    WITH RECURSIVE ancestors AS (
        SELECT t.id, t.parent_task_id, ARRAY[t.id] AS path
        FROM public.tasks t WHERE t.id = p_task_id
        UNION ALL
        SELECT t.id, t.parent_task_id, ancestors.path || t.id
        FROM ancestors JOIN public.tasks t ON t.id = ancestors.parent_task_id
        WHERE NOT t.id = ANY(ancestors.path)
    )
    SELECT id INTO root_id
    FROM ancestors
    WHERE parent_task_id IS NULL
    LIMIT 1;

    IF root_id IS NULL THEN
        RAISE EXCEPTION 'Lavorazione principale non disponibile o collegamento non valido.'
            USING ERRCODE = '22023';
    END IF;

    WITH RECURSIVE interventions AS (
        SELECT t.id, t.titolo, t.visit_kind, ARRAY[t.id] AS path
        FROM public.tasks t WHERE t.id = root_id
        UNION ALL
        SELECT t.id, t.titolo, t.visit_kind, interventions.path || t.id
        FROM interventions JOIN public.tasks t ON t.parent_task_id = interventions.id
        WHERE NOT t.id = ANY(interventions.path)
    )
    SELECT jsonb_build_object(
        'root_task_id', root_id,
        'initial_task_id', root_id,
        'visibility_unverified', true,
        'returns', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('task_id', id, 'title', titolo)
                ORDER BY (SELECT coalesce(data_inizio, scadenza) FROM public.tasks q WHERE q.id = interventions.id))
            FROM interventions
            WHERE visit_kind = 'return'
        ), '[]'::jsonb),
        'maintenance', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('task_id', id, 'title', titolo)
                ORDER BY (SELECT coalesce(data_inizio, scadenza) FROM public.tasks q WHERE q.id = interventions.id))
            FROM interventions
            WHERE visit_kind = 'maintenance'
        ), '[]'::jsonb),
        'sessions', COALESCE(jsonb_agg(jsonb_build_object(
            'id', s.id,
            'task_id', s.task_id,
            'task_title', i.titolo,
            'visit_kind', i.visit_kind,
            'user_id', s.user_id,
            'user_name', coalesce(nullif(btrim(concat_ws(' ', u.nome, u.cognome)), ''),
                                   'Dipendente ' || s.user_id::text),
            'started_at', s.started_at,
            'ended_at', s.ended_at,
            'pauses', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'started_at', p.started_at,
                    'ended_at', p.ended_at
                ) ORDER BY p.started_at)
                FROM public.task_work_pauses p
                WHERE p.session_id = s.id
            ), '[]'::jsonb)
        ) ORDER BY s.started_at) FILTER (WHERE s.id IS NOT NULL), '[]'::jsonb)
    )
    INTO result
    FROM interventions i
    LEFT JOIN public.task_work_sessions s ON s.task_id = i.id
    LEFT JOIN public.users u ON u.id = s.user_id;

    RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.task_work_admin_summary(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.task_work_admin_summary(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
