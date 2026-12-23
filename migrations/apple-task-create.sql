-- Apply only after validating the actual schema and RLS policies in staging.
-- The invoker retains exactly the existing tasks/task_assignments privileges.
CREATE TABLE IF NOT EXISTS public.apple_task_create_receipts (
    id uuid PRIMARY KEY,
    actor_auth_id uuid NOT NULL,
    payload jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.apple_task_create_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.apple_task_create_receipts FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.apple_task_create_receipts TO authenticated;

DROP POLICY IF EXISTS apple_task_create_receipts_select ON public.apple_task_create_receipts;
CREATE POLICY apple_task_create_receipts_select ON public.apple_task_create_receipts
    FOR SELECT TO authenticated USING (actor_auth_id = auth.uid());
DROP POLICY IF EXISTS apple_task_create_receipts_insert ON public.apple_task_create_receipts;
CREATE POLICY apple_task_create_receipts_insert ON public.apple_task_create_receipts
    FOR INSERT TO authenticated WITH CHECK (actor_auth_id = auth.uid());

CREATE OR REPLACE FUNCTION public.apple_admin_create_task(
    p_id uuid, p_values jsonb, p_user_ids uuid[]
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_actor uuid := auth.uid();
    v_payload jsonb;
    v_receipt public.apple_task_create_receipts%ROWTYPE;
    v_created integer;
    v_result jsonb;
    v_key text;
    v_type text;
    v_team uuid;
    v_primary uuid;
    v_parent uuid;
    v_visit_kind text;
BEGIN
    IF v_actor IS NULL THEN
        RAISE EXCEPTION 'Autenticazione richiesta' USING ERRCODE = '42501';
    END IF;
    IF p_id IS NULL OR p_values IS NULL OR jsonb_typeof(p_values) <> 'object' OR p_user_ids IS NULL THEN
        RAISE EXCEPTION 'Dati della lavorazione non validi' USING ERRCODE = '22023';
    END IF;

    FOR v_key IN SELECT jsonb_object_keys(p_values) LOOP
        IF NOT (v_key = ANY (ARRAY[
            'titolo', 'descrizione', 'indirizzo_lavoro', 'categoria',
            'ore_stimate', 'costo_stimato', 'priorita', 'stato', 'wizard_completed',
            'progresso', 'note_progresso', 'data_inizio', 'scadenza', 'ora_inizio',
            'ora_fine', 'client_id', 'assigned_user_id', 'assigned_team_id', 'visit_kind', 'parent_task_id'
        ])) THEN
            RAISE EXCEPTION 'Campo non supportato: %', v_key USING ERRCODE = '22023';
        END IF;
    END LOOP;

    FOREACH v_key IN ARRAY ARRAY[
        'titolo', 'descrizione', 'indirizzo_lavoro', 'categoria', 'priorita', 'stato',
        'note_progresso', 'data_inizio', 'scadenza', 'ora_inizio', 'ora_fine',
        'client_id', 'assigned_user_id', 'assigned_team_id', 'visit_kind', 'parent_task_id'
    ] LOOP
        v_type := jsonb_typeof(p_values -> v_key);
        IF v_type IS NOT NULL AND v_type NOT IN ('string', 'null') THEN
            RAISE EXCEPTION 'Campo non valido: %', v_key USING ERRCODE = '22023';
        END IF;
    END LOOP;
    FOREACH v_key IN ARRAY ARRAY['ore_stimate', 'costo_stimato', 'progresso'] LOOP
        v_type := jsonb_typeof(p_values -> v_key);
        IF v_type IS DISTINCT FROM 'number' THEN
            RAISE EXCEPTION 'Campo non valido: %', v_key USING ERRCODE = '22023';
        END IF;
    END LOOP;
    IF jsonb_typeof(p_values -> 'wizard_completed') IS DISTINCT FROM 'boolean'
       OR nullif(btrim(p_values ->> 'titolo'), '') IS NULL
       OR nullif(p_values ->> 'priorita', '') IS NULL
       OR nullif(p_values ->> 'stato', '') IS NULL
       OR (p_values ->> 'ore_stimate')::numeric < 0
       OR (p_values ->> 'costo_stimato')::numeric < 0
       OR (p_values ->> 'progresso')::numeric NOT BETWEEN 0 AND 100
       OR (p_values ->> 'progresso')::numeric <> trunc((p_values ->> 'progresso')::numeric)
       OR array_position(p_user_ids, NULL) IS NOT NULL
       OR cardinality(p_user_ids) <> (SELECT count(DISTINCT u) FROM unnest(p_user_ids) AS u)
    THEN
        RAISE EXCEPTION 'Dati della lavorazione non validi' USING ERRCODE = '22023';
    END IF;

    v_team := nullif(p_values ->> 'assigned_team_id', '')::uuid;
    v_primary := nullif(p_values ->> 'assigned_user_id', '')::uuid;
    v_parent := nullif(p_values ->> 'parent_task_id', '')::uuid;
    v_visit_kind := coalesce(p_values ->> 'visit_kind',
        case when v_parent is null then 'initial' else 'return' end);
    IF v_visit_kind NOT IN ('initial','return','maintenance') THEN
        RAISE EXCEPTION 'Tipo visita non valido' USING ERRCODE='22023';
    END IF;
    IF v_visit_kind='initial' AND v_parent IS NOT NULL THEN
        RAISE EXCEPTION 'Un intervento iniziale non puo avere una lavorazione madre' USING ERRCODE='22023';
    END IF;
    IF v_visit_kind IN ('return','maintenance') AND v_parent IS NULL THEN
        RAISE EXCEPTION 'Rientri e manutenzioni richiedono una lavorazione madre' USING ERRCODE='22023';
    END IF;
    IF v_parent IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.tasks t
        WHERE t.id=v_parent AND t.parent_task_id IS NULL
          AND t.client_id IS NOT DISTINCT FROM nullif(p_values ->> 'client_id','')::uuid
          AND lower(coalesce(t.stato,'da_fare')) NOT IN ('annullato','annullata')
          AND (v_visit_kind = 'maintenance'
               OR lower(coalesce(t.stato,'da_fare')) NOT IN ('completato','completata'))
    ) THEN
        RAISE EXCEPTION 'Lavorazione madre non valida' USING ERRCODE='22023';
    END IF;
    IF (v_team IS NOT NULL AND (v_primary IS NOT NULL OR cardinality(p_user_ids) <> 0))
       OR (v_team IS NULL AND (cardinality(p_user_ids) = 0 OR v_primary IS DISTINCT FROM p_user_ids[1]))
    THEN
        RAISE EXCEPTION 'Assegnazione non valida' USING ERRCODE = '22023';
    END IF;

    v_payload := jsonb_build_object('values', p_values, 'user_ids', to_jsonb(p_user_ids));
    INSERT INTO public.apple_task_create_receipts(id, actor_auth_id, payload)
    VALUES (p_id, v_actor, v_payload)
    ON CONFLICT (id) DO NOTHING;
    GET DIAGNOSTICS v_created = ROW_COUNT;
    IF v_created = 0 THEN
        SELECT * INTO v_receipt FROM public.apple_task_create_receipts WHERE id = p_id;
        IF NOT FOUND OR v_receipt.actor_auth_id <> v_actor OR v_receipt.payload <> v_payload THEN
            RAISE EXCEPTION 'Identificativo di creazione già utilizzato' USING ERRCODE = '22023';
        END IF;
        SELECT to_jsonb(t) INTO v_result FROM public.tasks t WHERE t.id = p_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lavorazione non disponibile: verificare il calendario' USING ERRCODE = '22023';
        END IF;
        RETURN v_result;
    END IF;

    INSERT INTO public.tasks (
        id, titolo, descrizione, indirizzo_lavoro, categoria, ore_stimate, costo_stimato,
        priorita, stato, wizard_completed, progresso, note_progresso, data_inizio, scadenza,
        ora_inizio, ora_fine, client_id, assigned_user_id, assigned_team_id,
        visit_kind, parent_task_id
    ) VALUES (
        p_id, p_values ->> 'titolo', p_values ->> 'descrizione',
        p_values ->> 'indirizzo_lavoro', p_values ->> 'categoria',
        (p_values ->> 'ore_stimate')::numeric, (p_values ->> 'costo_stimato')::numeric,
        p_values ->> 'priorita', p_values ->> 'stato', (p_values ->> 'wizard_completed')::boolean,
        (p_values ->> 'progresso')::integer, p_values ->> 'note_progresso',
        (p_values ->> 'data_inizio')::date, (p_values ->> 'scadenza')::date,
        (p_values ->> 'ora_inizio')::time, (p_values ->> 'ora_fine')::time,
        (p_values ->> 'client_id')::uuid, v_primary, v_team,
        coalesce(p_values ->> 'visit_kind',
                 case when nullif(p_values ->> 'parent_task_id', '') is null then 'initial' else 'return' end),
        nullif(p_values ->> 'parent_task_id', '')::uuid
    );

    IF cardinality(p_user_ids) > 0 THEN
        INSERT INTO public.task_assignments(task_id, user_id, ore_assegnate)
        SELECT p_id, u, (p_values ->> 'ore_stimate')::numeric FROM unnest(p_user_ids) AS u;
    END IF;

    SELECT to_jsonb(t) INTO v_result FROM public.tasks t WHERE t.id = p_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lavorazione non leggibile dopo la creazione' USING ERRCODE = '42501';
    END IF;
    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.apple_admin_create_task(uuid, jsonb, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apple_admin_create_task(uuid, jsonb, uuid[]) TO authenticated;
