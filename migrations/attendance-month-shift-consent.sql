-- Staged: deploy only together with clients that support per-shift decisions.
-- Apply after attendance-month-alignment-consent.sql and attendance-admin-consent.sql.
BEGIN;

DO $$
BEGIN
    IF to_regprocedure('public.accept_attendance_proposal_grouped_legacy(uuid,integer)') IS NULL THEN
        ALTER FUNCTION public.accept_attendance_proposal(uuid,integer)
            RENAME TO accept_attendance_proposal_grouped_legacy;
    END IF;
    IF to_regprocedure('public.review_attendance_proposal_grouped_legacy(uuid,integer,jsonb,text)') IS NULL THEN
        ALTER FUNCTION public.review_attendance_proposal(uuid,integer,jsonb,text)
            RENAME TO review_attendance_proposal_grouped_legacy;
    END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.accept_attendance_proposal_grouped_legacy(uuid,integer) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.review_attendance_proposal_grouped_legacy(uuid,integer,jsonb,text) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.accept_attendance_proposal(p_id uuid, p_revision integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE proposal public.attendance_proposals%ROWTYPE;
BEGIN
    SELECT * INTO proposal FROM public.attendance_proposals
        WHERE id=p_id AND employee_id=public.attendance_proposal_actor(false) FOR UPDATE;
    IF FOUND AND proposal.kind='alignment_month'
        AND jsonb_array_length(proposal.alignment_payload->'operations') > 1 THEN
        RAISE EXCEPTION 'Questa proposta richiede una decisione per ogni turno. Aggiorna l’app.'
            USING ERRCODE='22023';
    END IF;
    PERFORM public.accept_attendance_proposal_grouped_legacy(p_id,p_revision);
END;
$$;
REVOKE ALL ON FUNCTION public.accept_attendance_proposal(uuid,integer) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.accept_attendance_proposal(uuid,integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.review_attendance_proposal(p_id uuid, p_revision integer, p_values jsonb, p_note text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE proposal public.attendance_proposals%ROWTYPE;
BEGIN
    SELECT * INTO proposal FROM public.attendance_proposals
        WHERE id=p_id AND employee_id=public.attendance_proposal_actor(false) FOR UPDATE;
    IF FOUND AND proposal.kind='alignment_month'
        AND jsonb_array_length(proposal.alignment_payload->'operations') > 1 THEN
        RAISE EXCEPTION 'Questa proposta richiede una decisione per ogni turno. Aggiorna l’app.'
            USING ERRCODE='22023';
    END IF;
    PERFORM public.review_attendance_proposal_grouped_legacy(p_id,p_revision,p_values,p_note);
END;
$$;
REVOKE ALL ON FUNCTION public.review_attendance_proposal(uuid,integer,jsonb,text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.review_attendance_proposal(uuid,integer,jsonb,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.decide_attendance_month_shift(
    p_id uuid, p_revision integer, p_index integer, p_accept boolean, p_note text DEFAULT NULL
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid := public.attendance_proposal_actor(false);
    proposal public.attendance_proposals%ROWTYPE;
    single_shift public.attendance_proposals%ROWTYPE;
    decisions jsonb;
    operation jsonb;
    before_value jsonb;
    after_value jsonb;
    count_shifts integer;
    completed integer;
    rejected boolean;
    next_status text;
BEGIN
    SELECT * INTO proposal FROM public.attendance_proposals
        WHERE id=p_id AND employee_id=actor FOR UPDATE;
    IF NOT FOUND OR proposal.kind <> 'alignment_month' OR proposal.status <> 'pending'
        OR proposal.revision IS DISTINCT FROM p_revision THEN
        RAISE EXCEPTION 'La proposta è cambiata. Aggiorna e riprova.' USING ERRCODE='40001';
    END IF;
    IF jsonb_typeof(proposal.alignment_payload->'operations') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Turni della proposta non disponibili.' USING ERRCODE='22023';
    END IF;
    count_shifts := jsonb_array_length(proposal.alignment_payload->'operations');
    IF p_index IS NULL OR p_index < 0 OR p_index >= count_shifts OR p_accept IS NULL
        OR jsonb_typeof(proposal.before_values) IS DISTINCT FROM 'array'
        OR jsonb_typeof(proposal.after_values) IS DISTINCT FROM 'array'
        OR jsonb_array_length(proposal.before_values) <> count_shifts
        OR jsonb_array_length(proposal.after_values) <> count_shifts THEN
        RAISE EXCEPTION 'Turno della proposta non valido.' USING ERRCODE='22023';
    END IF;
    decisions := COALESCE(proposal.alignment_payload->'shift_decisions', '{}'::jsonb);
    IF jsonb_typeof(decisions) IS DISTINCT FROM 'object' OR decisions ? p_index::text THEN
        RAISE EXCEPTION 'Il turno è già stato valutato. Aggiorna e riprova.' USING ERRCODE='40001';
    END IF;
    IF NOT p_accept AND (length(trim(COALESCE(p_note,'')))=0 OR length(p_note)>2000) THEN
        RAISE EXCEPTION 'Inserisci il motivo del rifiuto.' USING ERRCODE='22023';
    END IF;
    operation := proposal.alignment_payload->'operations'->p_index;
    before_value := proposal.before_values->p_index;
    after_value := proposal.after_values->p_index;
    IF p_accept THEN
        LOCK TABLE public.timbrature IN SHARE ROW EXCLUSIVE MODE;
        IF after_value IS DISTINCT FROM operation->'after'
            OR ((operation->>'is_insert')::boolean AND COALESCE((before_value->>'missing')::boolean,false) IS NOT TRUE)
            OR (NOT (operation->>'is_insert')::boolean AND NOT EXISTS (
                SELECT 1 FROM public.timbrature t
                WHERE t.id=(operation->>'target_id')::uuid AND t.user_id=proposal.employee_id
                    AND public.attendance_proposal_values(t)=before_value)) THEN
            RAISE EXCEPTION 'I dettagli del turno sono cambiati. Contatta l’ufficio.' USING ERRCODE='40001';
        END IF;
        IF operation ? 'source_id' AND proposal.alignment_payload->>'source_proposal' IS NOT NULL
            AND NOT EXISTS (SELECT 1 FROM public.attendance_proposals source
                WHERE source.id=(proposal.alignment_payload->>'source_proposal')::uuid
                    AND source.kind='alignment_month'
                    AND source.employee_id=(proposal.alignment_payload->>'source_id')::uuid) THEN
            RAISE EXCEPTION 'La proposta del campione non è disponibile. Contatta l’ufficio.' USING ERRCODE='40001';
        END IF;
        IF operation ? 'source_id' AND proposal.alignment_payload->>'source_proposal' IS NOT NULL
            AND EXISTS (
                SELECT 1 FROM public.attendance_proposals source,
                    jsonb_array_elements(source.alignment_payload->'operations') source_op
                WHERE source.id=(proposal.alignment_payload->>'source_proposal')::uuid
                    AND source.employee_id=(proposal.alignment_payload->>'source_id')::uuid
                    AND source_op->>'target_id'=operation->>'source_id')
            AND NOT EXISTS (
                SELECT 1 FROM public.attendance_proposals source,
                    jsonb_array_elements(source.alignment_payload->'operations') WITH ORDINALITY AS item(source_op,ordinal)
                WHERE source.id=(proposal.alignment_payload->>'source_proposal')::uuid
                    AND source.employee_id=(proposal.alignment_payload->>'source_id')::uuid
                    AND source_op->>'target_id'=operation->>'source_id'
                    AND (source.status='accepted'
                        OR source.alignment_payload->'shift_decisions'->(ordinal-1)::text->>'status'='accepted')) THEN
            RAISE EXCEPTION 'Il campione deve prima accettare questo turno.' USING ERRCODE='40001';
        END IF;
        single_shift := proposal;
        single_shift.before_values := jsonb_build_array(before_value);
        single_shift.after_values := jsonb_build_array(after_value);
        single_shift.alignment_payload := (proposal.alignment_payload - 'source_proposal') ||
            jsonb_build_object('operations', jsonb_build_array(operation));
        PERFORM public.accept_attendance_month_alignment(single_shift);
    END IF;
    decisions := decisions || jsonb_build_object(p_index::text,
        jsonb_build_object('status', CASE WHEN p_accept THEN 'accepted' ELSE 'revision_requested' END,
            'note', CASE WHEN p_accept THEN NULL ELSE trim(p_note) END));
    SELECT count(*)::integer, bool_or(value->>'status'='revision_requested')
        INTO completed,rejected FROM jsonb_each(decisions);
    next_status := CASE WHEN completed<count_shifts THEN 'pending'
        WHEN rejected THEN 'revision_requested' ELSE 'accepted' END;
    UPDATE public.attendance_proposals SET
        alignment_payload=jsonb_set(alignment_payload,'{shift_decisions}',decisions,true),
        status=next_status, revision=revision+1, updated_at=clock_timestamp(),
        employee_note=CASE WHEN NOT p_accept THEN trim(p_note) ELSE employee_note END,
        accepted_at=CASE WHEN next_status='accepted' THEN now() ELSE NULL END
    WHERE id=p_id;
    INSERT INTO public.attendance_proposal_events(proposal_id,actor_id,action,revision,detail)
    VALUES (p_id,actor,CASE WHEN p_accept THEN 'accepted' ELSE 'revision_requested' END,proposal.revision+1,
        jsonb_build_object('shift_index',p_index,'before',jsonb_build_array(before_value),
            'after',jsonb_build_array(after_value),'note',CASE WHEN p_accept THEN NULL ELSE trim(p_note) END));
END;
$$;
REVOKE ALL ON FUNCTION public.decide_attendance_month_shift(uuid,integer,integer,boolean,text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.decide_attendance_month_shift(uuid,integer,integer,boolean,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.keep_attendance_proposal(p_id uuid, p_revision integer, p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid := public.attendance_proposal_actor(true);
    proposal public.attendance_proposals%ROWTYPE;
    kept_before jsonb;
BEGIN
    IF p_reason IS NULL OR length(trim(p_reason)) = 0 OR length(p_reason) > 500 THEN
        RAISE EXCEPTION 'Inserisci il motivo della chiusura.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO proposal FROM public.attendance_proposals WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR proposal.status NOT IN ('requested','revision_requested')
        OR proposal.revision IS DISTINCT FROM p_revision THEN
        RAISE EXCEPTION 'La proposta è cambiata. Aggiorna e riprova.' USING ERRCODE = '40001';
    END IF;
    LOCK TABLE public.timbrature IN SHARE ROW EXCLUSIVE MODE;
    IF proposal.kind = 'create' AND EXISTS (SELECT 1 FROM public.timbrature WHERE id=proposal.attendance_id)
        OR proposal.kind IN ('edit','delete','decision') AND NOT EXISTS (
            SELECT 1 FROM public.timbrature WHERE id=proposal.attendance_id AND user_id=proposal.employee_id
                AND updated_at IS NOT DISTINCT FROM proposal.expected_updated_at)
        OR proposal.kind = 'alignment_day' AND EXISTS (
            (SELECT DISTINCT id,updated_at FROM public.timbrature_giornaliere
                WHERE user_id=proposal.employee_id AND giorno=proposal.day
             EXCEPT SELECT id,updated_at FROM jsonb_to_recordset(proposal.alignment_payload->'target_snapshot') AS x(id uuid,updated_at timestamptz))
            UNION ALL
            (SELECT id,updated_at FROM jsonb_to_recordset(proposal.alignment_payload->'target_snapshot') AS x(id uuid,updated_at timestamptz)
             EXCEPT SELECT DISTINCT id,updated_at FROM public.timbrature_giornaliere
                WHERE user_id=proposal.employee_id AND giorno=proposal.day))
        OR proposal.kind = 'alignment_month' AND EXISTS (
            SELECT 1 FROM jsonb_array_elements(proposal.alignment_payload->'operations') WITH ORDINALITY AS item(op, ordinal)
            WHERE COALESCE(proposal.alignment_payload->'shift_decisions'->(ordinal-1)::text->>'status','') <> 'accepted'
                AND (((op->>'is_insert')::boolean AND EXISTS (
                    SELECT 1 FROM public.timbrature WHERE id=(op->>'target_id')::uuid))
                OR (NOT (op->>'is_insert')::boolean AND NOT EXISTS (
                    SELECT 1 FROM public.timbrature WHERE id=(op->>'target_id')::uuid
                        AND user_id=proposal.employee_id
                        AND updated_at IS NOT DISTINCT FROM (op->>'expected_updated_at')::timestamptz)))) THEN
        RAISE EXCEPTION 'La situazione originale è cambiata. Aggiorna e verifica prima di chiudere.' USING ERRCODE = '40001';
    END IF;
    UPDATE public.attendance_proposals SET status='cancelled', revision=revision+1, updated_at=now()
        WHERE id=p_id;
    kept_before := proposal.before_values;
    IF proposal.kind='alignment_month' AND proposal.alignment_payload ? 'shift_decisions' THEN
        SELECT COALESCE(jsonb_agg(value ORDER BY ordinal), '[]'::jsonb) INTO kept_before
        FROM jsonb_array_elements(proposal.before_values) WITH ORDINALITY AS item(value,ordinal)
        WHERE COALESCE(proposal.alignment_payload->'shift_decisions'->(ordinal-1)::text->>'status','') <> 'accepted';
    END IF;
    INSERT INTO public.attendance_proposal_events(proposal_id,actor_id,action,revision,detail)
    VALUES (p_id,actor,'kept',proposal.revision+1,
        jsonb_build_object('reason',trim(p_reason),'before',kept_before));
END;
$$;
REVOKE ALL ON FUNCTION public.keep_attendance_proposal(uuid,integer,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.keep_attendance_proposal(uuid,integer,text) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
