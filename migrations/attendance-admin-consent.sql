-- Staged: apply after the proposal and alignment consent migrations.
BEGIN;

CREATE OR REPLACE FUNCTION public.attendance_admin_create_conflicts(p_row public.timbrature)
RETURNS boolean LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM public.timbrature t
        WHERE t.user_id=p_row.user_id AND t.stato IS DISTINCT FROM 'rejected'
            AND t.data <= COALESCE(p_row.data_uscita,'infinity'::date)
            AND COALESCE(t.data_uscita,CASE WHEN t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL
                THEN 'infinity'::date ELSE t.data END) >= p_row.data
            AND (t.ingresso_at IS NULL
                OR (t.ingresso_at < COALESCE(p_row.uscita_at,'infinity'::timestamptz)
                    AND COALESCE(t.uscita_at,'infinity'::timestamptz) > p_row.ingresso_at)));
$$;
REVOKE ALL ON FUNCTION public.attendance_admin_create_conflicts(public.timbrature) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.propose_attendance_admin_operation(
    p_kind text, p_attendance_id uuid, p_expected_updated_at timestamptz,
    p_reason text, p_values jsonb, p_existing_proposal uuid DEFAULT NULL,
    p_expected_revision integer DEFAULT NULL
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid := public.attendance_proposal_actor(true);
    original public.timbrature%ROWTYPE;
    desired public.timbrature%ROWTYPE;
    existing public.attendance_proposals%ROWTYPE;
    before_value jsonb;
    after_value jsonb;
    payload jsonb;
    proposal_id uuid;
    version integer;
    key text;
BEGIN
    IF p_kind IS NULL OR p_kind NOT IN ('create', 'delete', 'decision') OR p_attendance_id IS NULL
        OR p_reason IS NULL OR length(trim(p_reason)) = 0 OR length(p_reason) > 500
        OR jsonb_typeof(p_values) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Dati della proposta non validi.' USING ERRCODE = '22023';
    END IF;
    IF p_existing_proposal IS NOT NULL THEN
        SELECT * INTO existing FROM public.attendance_proposals WHERE id = p_existing_proposal FOR UPDATE;
        IF NOT FOUND OR existing.attendance_id IS DISTINCT FROM p_attendance_id
            OR existing.status NOT IN ('requested', 'revision_requested')
            OR existing.revision IS DISTINCT FROM p_expected_revision OR p_kind = 'create' THEN
            RAISE EXCEPTION 'La proposta è cambiata. Aggiorna e riprova.' USING ERRCODE = '40001';
        END IF;
    END IF;
    LOCK TABLE public.timbrature IN SHARE ROW EXCLUSIVE MODE;
    IF p_kind = 'create' THEN
        IF p_expected_updated_at IS NOT NULL THEN
            RAISE EXCEPTION 'Dati della proposta non validi.' USING ERRCODE = '22023';
        END IF;
        FOR key IN SELECT jsonb_object_keys(p_values) LOOP
            IF NOT (key = ANY(ARRAY['user_id','data','data_uscita','ora_ingresso','ora_uscita',
                'ingresso_at','uscita_at','tipo','note'])) THEN
                RAISE EXCEPTION 'Campo della timbratura non valido.' USING ERRCODE = '22023';
            END IF;
        END LOOP;
        desired := jsonb_populate_record(NULL::public.timbrature, p_values);
        desired.id := p_attendance_id;
        desired.calcolo_versione := 2;
        desired.pausa_minuti := 0;
        desired.stato := 'approved';
        IF desired.user_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.users WHERE id = desired.user_id AND lower(stato) = 'attivo')
            OR EXISTS (SELECT 1 FROM public.timbrature WHERE id = desired.id)
            OR desired.tipo IS NULL OR desired.tipo NOT IN ('normale','straordinario','permesso','ferie','malattia','trasferta')
            OR length(COALESCE(desired.note, '')) > 2000 OR desired.data IS NULL OR desired.ora_ingresso IS NULL
            OR desired.ingresso_at IS NULL
            OR desired.data IS DISTINCT FROM (desired.ingresso_at AT TIME ZONE 'Europe/Rome')::date
            OR desired.ora_ingresso IS DISTINCT FROM (desired.ingresso_at AT TIME ZONE 'Europe/Rome')::time
            OR (desired.uscita_at IS NULL AND (desired.ora_uscita IS NOT NULL OR desired.data_uscita IS NOT NULL))
            OR (desired.uscita_at IS NOT NULL AND (desired.uscita_at <= desired.ingresso_at
                OR desired.data_uscita IS DISTINCT FROM (desired.uscita_at AT TIME ZONE 'Europe/Rome')::date
                OR desired.ora_uscita IS DISTINCT FROM (desired.uscita_at AT TIME ZONE 'Europe/Rome')::time)) THEN
            RAISE EXCEPTION 'Timbratura proposta non valida.' USING ERRCODE = '22023';
        END IF;
        IF public.attendance_admin_create_conflicts(desired) THEN
            RAISE EXCEPTION 'Il turno proposto si sovrappone a un’altra timbratura.' USING ERRCODE = '23505';
        END IF;
        before_value := jsonb_build_object('missing', true, 'data', desired.data);
        after_value := public.attendance_proposal_values(desired);
        payload := p_values;
    ELSE
        SELECT * INTO original FROM public.timbrature WHERE id = p_attendance_id FOR UPDATE;
        IF NOT FOUND OR original.updated_at IS DISTINCT FROM p_expected_updated_at THEN
            RAISE EXCEPTION 'La timbratura è cambiata. Aggiorna e riprova.' USING ERRCODE = '40001';
        END IF;
        IF p_kind = 'delete' THEN
            IF p_values <> '{}'::jsonb OR (original.ora_ingresso IS NOT NULL AND original.ora_uscita IS NULL) THEN
                RAISE EXCEPTION 'Chiudi il turno prima di proporne l’eliminazione.' USING ERRCODE = '22023';
            END IF;
            after_value := jsonb_build_object('missing', true, 'data', original.data);
        ELSE
            IF (SELECT count(*) FROM jsonb_object_keys(p_values)) <> 1
                OR jsonb_typeof(p_values->'stato') IS DISTINCT FROM 'string'
                OR p_values->>'stato' NOT IN ('approved','rejected')
                OR original.stato IS DISTINCT FROM 'pending' THEN
                RAISE EXCEPTION 'Decisione non valida o timbratura non più in attesa.' USING ERRCODE = '22023';
            END IF;
            after_value := public.attendance_proposal_values(original) || p_values;
        END IF;
        desired := original;
        before_value := public.attendance_proposal_values(original) || jsonb_build_object('stato', original.stato);
        payload := p_values;
    END IF;
    IF p_existing_proposal IS NULL THEN
        INSERT INTO public.attendance_proposals(employee_id, attendance_id, day, status, reason, before_values,
            after_values, proposed_values, expected_updated_at, proposed_by, kind)
        VALUES (desired.user_id, p_attendance_id, desired.data, 'pending', trim(p_reason), before_value,
            after_value, payload, p_expected_updated_at, actor, p_kind)
        RETURNING id, revision INTO proposal_id, version;
    ELSE
        UPDATE public.attendance_proposals SET status='pending', reason=trim(p_reason),
            before_values=before_value, after_values=after_value, proposed_values=payload,
            expected_updated_at=p_expected_updated_at, proposed_by=actor, kind=p_kind,
            alignment_payload=NULL, revision=revision+1, updated_at=now()
        WHERE id=p_existing_proposal RETURNING id, revision INTO proposal_id, version;
    END IF;
    INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
    VALUES (proposal_id, actor, 'proposed', version,
        jsonb_build_object('reason', trim(p_reason), 'before', before_value, 'after', after_value, 'kind', p_kind));
    RETURN proposal_id;
END;
$$;
REVOKE ALL ON FUNCTION public.propose_attendance_admin_operation(text,uuid,timestamptz,text,jsonb,uuid,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.propose_attendance_admin_operation(text,uuid,timestamptz,text,jsonb,uuid,integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.accept_attendance_admin_operation(p_proposal public.attendance_proposals)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    original public.timbrature%ROWTYPE;
    desired public.timbrature%ROWTYPE;
    result public.timbrature%ROWTYPE;
    history jsonb;
BEGIN
    LOCK TABLE public.timbrature IN SHARE ROW EXCLUSIVE MODE;
    IF p_proposal.kind = 'create' THEN
        desired := jsonb_populate_record(NULL::public.timbrature, p_proposal.proposed_values);
        IF EXISTS (SELECT 1 FROM public.timbrature WHERE id = p_proposal.attendance_id)
            OR public.attendance_admin_create_conflicts(desired) THEN
            RAISE EXCEPTION 'Il turno proposto esiste già o si sovrappone: contatta l’ufficio.' USING ERRCODE = '40001';
        END IF;
        INSERT INTO public.timbrature(id,user_id,data,data_uscita,ora_ingresso,ora_uscita,ingresso_at,uscita_at,
            calcolo_versione,pausa_minuti,tipo,note,stato,approved_by,approved_at)
        VALUES (p_proposal.attendance_id,p_proposal.employee_id,desired.data,desired.data_uscita,
            desired.ora_ingresso,desired.ora_uscita,desired.ingresso_at,desired.uscita_at,
            2,0,desired.tipo,desired.note,'approved',p_proposal.proposed_by,now())
        RETURNING * INTO result;
        IF public.attendance_proposal_values(result) IS DISTINCT FROM p_proposal.after_values THEN
            RAISE EXCEPTION 'I valori calcolati sono diversi dalla proposta.' USING ERRCODE = '40001';
        END IF;
    ELSE
        SELECT * INTO original FROM public.timbrature
            WHERE id=p_proposal.attendance_id AND user_id=p_proposal.employee_id FOR UPDATE;
        IF NOT FOUND OR original.updated_at IS DISTINCT FROM p_proposal.expected_updated_at THEN
            RAISE EXCEPTION 'La timbratura è cambiata: contatta l’ufficio.' USING ERRCODE = '40001';
        END IF;
        IF p_proposal.kind = 'delete' THEN
            SELECT COALESCE(jsonb_agg(to_jsonb(h) ORDER BY h.id), '[]'::jsonb) INTO history
                FROM public.timbrature_modifiche h WHERE h.timbratura_id=original.id;
            INSERT INTO public.attendance_proposal_events(proposal_id,actor_id,action,revision,detail)
            VALUES (p_proposal.id,p_proposal.proposed_by,'deleted_snapshot',p_proposal.revision+1,
                jsonb_build_object('row',to_jsonb(original),'history',history));
            DELETE FROM public.timbrature WHERE id=original.id;
        ELSIF p_proposal.kind = 'decision' THEN
            IF original.stato IS DISTINCT FROM 'pending' THEN
                RAISE EXCEPTION 'La timbratura non è più in attesa.' USING ERRCODE = '40001';
            END IF;
            UPDATE public.timbrature SET stato=p_proposal.proposed_values->>'stato',
                approved_by=p_proposal.proposed_by, approved_at=now(),
                rejection_reason=CASE WHEN p_proposal.proposed_values->>'stato'='rejected'
                    THEN p_proposal.reason ELSE NULL END, updated_at=clock_timestamp()
            WHERE id=original.id RETURNING * INTO result;
            IF public.attendance_proposal_values(result) || jsonb_build_object('stato',result.stato)
                IS DISTINCT FROM p_proposal.after_values THEN
                RAISE EXCEPTION 'I valori calcolati sono diversi dalla proposta.' USING ERRCODE = '40001';
            END IF;
            INSERT INTO public.timbrature_modifiche(timbratura_id,campo_modificato,valore_vecchio,valore_nuovo,motivo,modificato_da)
            VALUES (original.id,'stato',original.stato,result.stato,p_proposal.reason,p_proposal.proposed_by);
        ELSE
            RAISE EXCEPTION 'Tipo di proposta non supportato.' USING ERRCODE = '22023';
        END IF;
    END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.accept_attendance_admin_operation(public.attendance_proposals) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.keep_attendance_proposal(p_id uuid, p_revision integer, p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid := public.attendance_proposal_actor(true);
    proposal public.attendance_proposals%ROWTYPE;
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
            SELECT 1 FROM jsonb_array_elements(proposal.alignment_payload->'operations') op
            WHERE ((op->>'is_insert')::boolean AND EXISTS (
                SELECT 1 FROM public.timbrature WHERE id=(op->>'target_id')::uuid))
                OR (NOT (op->>'is_insert')::boolean AND NOT EXISTS (
                    SELECT 1 FROM public.timbrature WHERE id=(op->>'target_id')::uuid
                        AND user_id=proposal.employee_id
                        AND updated_at IS NOT DISTINCT FROM (op->>'expected_updated_at')::timestamptz))) THEN
        RAISE EXCEPTION 'La situazione originale è cambiata. Aggiorna e verifica prima di chiudere.' USING ERRCODE = '40001';
    END IF;
    UPDATE public.attendance_proposals SET status='cancelled', revision=revision+1, updated_at=now()
        WHERE id=p_id;
    INSERT INTO public.attendance_proposal_events(proposal_id,actor_id,action,revision,detail)
    VALUES (p_id,actor,'kept',proposal.revision+1,
        jsonb_build_object('reason',trim(p_reason),'before',proposal.before_values));
END;
$$;
REVOKE ALL ON FUNCTION public.keep_attendance_proposal(uuid,integer,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.keep_attendance_proposal(uuid,integer,text) TO authenticated;

CREATE TABLE IF NOT EXISTS public.attendance_proposal_event_receipts (
    event_id bigint NOT NULL REFERENCES public.attendance_proposal_events(id),
    user_id uuid NOT NULL REFERENCES public.users(id),
    acknowledged_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (event_id,user_id)
);
ALTER TABLE public.attendance_proposal_event_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.attendance_proposal_event_receipts FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.attendance_proposal_event_receipts FROM service_role;

CREATE OR REPLACE FUNCTION public.unread_attendance_proposal_events(p_employee_only boolean DEFAULT false)
RETURNS TABLE(event_id bigint, proposal_id uuid, action text, day date, employee_name text,
    detail jsonb, created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(false); office boolean;
BEGIN
    SELECT lower(ruolo) IN ('segreteria','tecnico','titolare') AND NOT COALESCE(first_login,false)
        INTO office FROM public.users WHERE id=actor;
    RETURN QUERY SELECT e.id,p.id,e.action,p.day,concat_ws(' ',u.nome,u.cognome),e.detail,e.created_at
        FROM public.attendance_proposal_events e
        JOIN public.attendance_proposals p ON p.id=e.proposal_id
        JOIN public.users u ON u.id=p.employee_id
        WHERE ((NOT p_employee_only AND office AND e.action IN ('accepted','revision_requested'))
            OR (p_employee_only AND p.employee_id=actor AND e.action='kept'))
        AND NOT EXISTS (SELECT 1 FROM public.attendance_proposal_event_receipts r
            WHERE r.event_id=e.id AND r.user_id=actor)
        ORDER BY e.id LIMIT 100;
END;
$$;
REVOKE ALL ON FUNCTION public.unread_attendance_proposal_events(boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.unread_attendance_proposal_events(boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.acknowledge_attendance_proposal_event(p_event_id bigint)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(false);
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.attendance_proposal_events e
        JOIN public.attendance_proposals p ON p.id=e.proposal_id
        JOIN public.users u ON u.id=actor
        WHERE e.id=p_event_id AND ((p.employee_id=actor AND e.action='kept')
            OR (lower(u.ruolo) IN ('segreteria','tecnico','titolare') AND NOT COALESCE(u.first_login,false)
                AND e.action IN ('accepted','revision_requested')))) THEN
        RAISE EXCEPTION 'Avviso non disponibile.' USING ERRCODE = '42501';
    END IF;
    INSERT INTO public.attendance_proposal_event_receipts(event_id,user_id)
        VALUES(p_event_id,actor) ON CONFLICT DO NOTHING;
END;
$$;
REVOKE ALL ON FUNCTION public.acknowledge_attendance_proposal_event(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.acknowledge_attendance_proposal_event(bigint) TO authenticated;

CREATE OR REPLACE FUNCTION public.attendance_proposal_history(
    p_from date, p_to date, p_employee uuid DEFAULT NULL, p_export boolean DEFAULT false
)
RETURNS TABLE(event_id bigint, proposal_id uuid, day date, employee_name text, actor_name text,
    action text, revision integer, detail jsonb, created_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(true);
BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_from > p_to OR p_export IS NULL THEN
        RAISE EXCEPTION 'Periodo non valido.' USING ERRCODE = '22023';
    END IF;
    IF p_export AND NOT EXISTS (SELECT 1 FROM public.users WHERE id=actor AND lower(ruolo) IN ('tecnico','segreteria')) THEN
        RAISE EXCEPTION 'Esportazione modificabile riservata a Segreteria e Tecnico.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY SELECT e.id,p.id,p.day,concat_ws(' ',u.nome,u.cognome),concat_ws(' ',a.nome,a.cognome),
        e.action,e.revision,e.detail,e.created_at
        FROM public.attendance_proposal_events e
        JOIN public.attendance_proposals p ON p.id=e.proposal_id
        JOIN public.users u ON u.id=p.employee_id
        JOIN public.users a ON a.id=e.actor_id
        WHERE p.day BETWEEN p_from AND p_to AND (p_employee IS NULL OR p.employee_id=p_employee)
            AND e.action IN ('requested','proposed','revision_requested','accepted','cancelled','kept','deleted_snapshot')
        ORDER BY e.created_at DESC,e.id DESC;
END;
$$;
REVOKE ALL ON FUNCTION public.attendance_proposal_history(date,date,uuid,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.attendance_proposal_history(date,date,uuid,boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.attendance_hours_export(
    p_from date, p_to date, p_employee uuid DEFAULT NULL, p_type text DEFAULT NULL
)
RETURNS SETOF public.timbrature_giornaliere
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(true);
BEGIN
    IF p_from IS NOT NULL AND p_to IS NOT NULL AND p_from > p_to THEN
        RAISE EXCEPTION 'Periodo non valido.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.users WHERE id=actor AND lower(ruolo) IN ('tecnico','segreteria')) THEN
        RAISE EXCEPTION 'Esportazione modificabile riservata a Segreteria e Tecnico.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY SELECT d.* FROM public.timbrature_giornaliere d
        WHERE (p_from IS NULL OR d.giorno >= p_from)
            AND (p_to IS NULL OR d.giorno <= p_to)
            AND (p_employee IS NULL OR d.user_id = p_employee)
            AND (p_type IS NULL OR d.tipo = p_type)
        ORDER BY d.giorno,d.id;
END;
$$;
REVOKE ALL ON FUNCTION public.attendance_hours_export(date,date,uuid,text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.attendance_hours_export(date,date,uuid,text) TO authenticated;

-- Legacy privileged edit functions apply changes without employee consent.
DO $$
BEGIN
    IF to_regprocedure('public.web_edit_attendance(uuid,timestamptz,text,jsonb)') IS NOT NULL THEN
        REVOKE ALL ON FUNCTION public.web_edit_attendance(uuid,timestamptz,text,jsonb) FROM PUBLIC, anon, authenticated, service_role;
    END IF;
    IF to_regprocedure('public.admin_edit_attendance(uuid,timestamptz,uuid,text,jsonb)') IS NOT NULL THEN
        REVOKE ALL ON FUNCTION public.admin_edit_attendance(uuid,timestamptz,uuid,text,jsonb) FROM PUBLIC, anon, authenticated, service_role;
    END IF;
END;
$$;
NOTIFY pgrst, 'reload schema';
COMMIT;
