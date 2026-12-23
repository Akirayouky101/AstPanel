-- Staged: do not deploy until all alignment and administrative paths use consent.
-- Apply after attendance-proposals.sql and attendance-day-alignment.sql.
BEGIN;

ALTER TABLE public.attendance_proposals
    ADD COLUMN IF NOT EXISTS kind text NOT NULL DEFAULT 'edit',
    ADD COLUMN IF NOT EXISTS alignment_payload jsonb;
ALTER TABLE public.attendance_proposals ALTER COLUMN attendance_id DROP NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS attendance_proposals_one_open_alignment_day
    ON public.attendance_proposals(employee_id, day)
    WHERE kind = 'alignment_day' AND status IN ('pending', 'revision_requested');

CREATE OR REPLACE FUNCTION public.propose_attendance_day_alignment(
    p_source uuid, p_target uuid, p_day date, p_reason text,
    p_source_snapshot jsonb, p_target_snapshot jsonb
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid := public.attendance_proposal_actor(true);
    source_ids uuid[];
    target_ids uuid[];
    before_rows jsonb;
    after_rows jsonb;
    source_rows jsonb;
    expected jsonb;
    source_name text;
    proposal_id uuid;
BEGIN
    IF p_source IS NULL OR p_target IS NULL OR p_source = p_target OR p_day IS NULL
        OR p_reason IS NULL OR length(trim(p_reason)) = 0 OR length(p_reason) > 500
        OR jsonb_typeof(p_source_snapshot) IS DISTINCT FROM 'array'
        OR jsonb_typeof(p_target_snapshot) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Dati di allineamento non validi.' USING ERRCODE = '22023';
    END IF;
    SELECT concat_ws(' ', nome, cognome) INTO source_name FROM public.users WHERE id = p_source;
    IF source_name IS NULL OR NOT EXISTS (SELECT 1 FROM public.users WHERE id = p_target) THEN
        RAISE EXCEPTION 'Dipendente non disponibile.' USING ERRCODE = '22023';
    END IF;

    LOCK TABLE public.timbrature IN SHARE ROW EXCLUSIVE MODE;
    SELECT COALESCE(array_agg(id ORDER BY id), ARRAY[]::uuid[]) INTO source_ids
        FROM public.timbrature_giornaliere WHERE user_id = p_source AND giorno = p_day;
    SELECT COALESCE(array_agg(id ORDER BY id), ARRAY[]::uuid[]) INTO target_ids
        FROM public.timbrature_giornaliere WHERE user_id = p_target AND giorno = p_day;
    IF EXISTS (
        (SELECT id, updated_at FROM public.timbrature WHERE id = ANY(source_ids)
         EXCEPT SELECT id, updated_at FROM jsonb_to_recordset(p_source_snapshot) AS x(id uuid, updated_at timestamptz))
        UNION ALL
        (SELECT id, updated_at FROM jsonb_to_recordset(p_source_snapshot) AS x(id uuid, updated_at timestamptz)
         EXCEPT SELECT id, updated_at FROM public.timbrature WHERE id = ANY(source_ids))
        UNION ALL
        (SELECT id, updated_at FROM public.timbrature WHERE id = ANY(target_ids)
         EXCEPT SELECT id, updated_at FROM jsonb_to_recordset(p_target_snapshot) AS x(id uuid, updated_at timestamptz))
        UNION ALL
        (SELECT id, updated_at FROM jsonb_to_recordset(p_target_snapshot) AS x(id uuid, updated_at timestamptz)
         EXCEPT SELECT id, updated_at FROM public.timbrature WHERE id = ANY(target_ids))
    ) THEN
        RAISE EXCEPTION 'Le timbrature sono cambiate. Aggiorna il confronto e riprova.' USING ERRCODE = '40001';
    END IF;
    IF cardinality(source_ids) = 0 AND cardinality(target_ids) = 0 THEN
        RAISE EXCEPTION 'Nessuna modifica da proporre.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.timbrature WHERE id = ANY(source_ids || target_ids)
        AND (stato IS DISTINCT FROM 'approved' OR calcolo_versione IS DISTINCT FROM 2
            OR ingresso_at IS NULL OR uscita_at IS NULL OR data_uscita IS NULL
            OR (pausa_inizio_at IS NULL AND COALESCE(pausa_minuti, 0) <> 0))) THEN
        RAISE EXCEPTION 'Sono presenti eventi, turni aperti, non approvati o storici: correggili manualmente.'
            USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.timbrature a JOIN public.timbrature b
        ON a.id < b.id AND a.id = ANY(source_ids) AND b.id = ANY(source_ids)
        AND a.ingresso_at < b.uscita_at AND a.uscita_at > b.ingresso_at) THEN
        RAISE EXCEPTION 'I turni del campione si sovrappongono.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.attendance_proposals p
        WHERE p.attendance_id = ANY(target_ids) AND p.status IN ('requested','pending','revision_requested')) THEN
        RAISE EXCEPTION 'Una timbratura ha già una richiesta in sospeso.' USING ERRCODE = '23505';
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.timbrature source
        JOIN public.timbrature target ON target.user_id = p_target AND NOT (target.id = ANY(target_ids))
        WHERE source.id = ANY(source_ids) AND target.stato IS DISTINCT FROM 'rejected'
          AND target.data <= source.data_uscita
          AND COALESCE(target.data_uscita, CASE WHEN target.ora_ingresso IS NOT NULL
              AND target.ora_uscita IS NULL THEN 'infinity'::date ELSE target.data END) >= source.data
          AND (target.ingresso_at IS NULL OR target.uscita_at IS NULL
            OR (target.ingresso_at < source.uscita_at AND target.uscita_at > source.ingresso_at))
    ) THEN
        RAISE EXCEPTION 'Un turno esterno alla giornata si sovrapporrebbe.' USING ERRCODE = '22023';
    END IF;

    SELECT COALESCE(jsonb_agg(public.attendance_proposal_values(t) ORDER BY t.ingresso_at, t.id), '[]'::jsonb)
        INTO before_rows FROM public.timbrature t WHERE t.id = ANY(target_ids);
    SELECT COALESCE(jsonb_agg(public.attendance_proposal_values(t) - 'note' ORDER BY t.ingresso_at, t.id), '[]'::jsonb),
        COALESCE(jsonb_agg(jsonb_build_object(
            'data', t.data, 'data_uscita', t.data_uscita, 'ora_ingresso', t.ora_ingresso, 'ora_uscita', t.ora_uscita,
            'ingresso_at', t.ingresso_at, 'uscita_at', t.uscita_at, 'pausa_inizio', t.pausa_inizio,
            'pausa_fine', t.pausa_fine, 'pausa_inizio_at', t.pausa_inizio_at, 'pausa_fine_at', t.pausa_fine_at,
            'pausa_minuti', t.pausa_minuti, 'tipo', t.tipo
        ) ORDER BY t.ingresso_at, t.id), '[]'::jsonb)
        INTO after_rows, source_rows FROM public.timbrature t WHERE t.id = ANY(source_ids);
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', t.id, 'updated_at', t.updated_at) ORDER BY t.id), '[]'::jsonb)
        INTO expected FROM public.timbrature t WHERE t.id = ANY(target_ids);

    INSERT INTO public.attendance_proposals(employee_id, attendance_id, day, status, reason, before_values,
        after_values, proposed_by, source_name, kind, alignment_payload)
    VALUES (p_target, NULL, p_day, 'pending', trim(p_reason), before_rows, after_rows, actor, source_name,
        'alignment_day', jsonb_build_object('source_id', p_source, 'target_snapshot', expected, 'source_rows', source_rows))
    RETURNING id INTO proposal_id;
    INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
    VALUES (proposal_id, actor, 'proposed', 1,
        jsonb_build_object('reason', trim(p_reason), 'source', source_name, 'before', before_rows, 'after', after_rows));
    RETURN proposal_id;
END;
$$;
REVOKE ALL ON FUNCTION public.propose_attendance_day_alignment(uuid, uuid, date, text, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.propose_attendance_day_alignment(uuid, uuid, date, text, jsonb, jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.accept_attendance_day_alignment(p_proposal public.attendance_proposals)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    target_ids uuid[];
    before_rows jsonb;
    before_history jsonb;
    after_rows jsonb;
BEGIN
    LOCK TABLE public.timbrature IN SHARE ROW EXCLUSIVE MODE;
    SELECT COALESCE(array_agg(id ORDER BY id), ARRAY[]::uuid[]) INTO target_ids
        FROM public.timbrature_giornaliere WHERE user_id = p_proposal.employee_id AND giorno = p_proposal.day;
    IF EXISTS (
        (SELECT id, updated_at FROM public.timbrature WHERE id = ANY(target_ids)
         EXCEPT SELECT id, updated_at FROM jsonb_to_recordset(p_proposal.alignment_payload->'target_snapshot') AS x(id uuid, updated_at timestamptz))
        UNION ALL
        (SELECT id, updated_at FROM jsonb_to_recordset(p_proposal.alignment_payload->'target_snapshot') AS x(id uuid, updated_at timestamptz)
         EXCEPT SELECT id, updated_at FROM public.timbrature WHERE id = ANY(target_ids))
    ) OR EXISTS (SELECT 1 FROM public.attendance_proposals p
        WHERE p.attendance_id = ANY(target_ids) AND p.status IN ('requested','pending','revision_requested')) THEN
        RAISE EXCEPTION 'Le timbrature sono cambiate: chiedi all’ufficio una nuova proposta.' USING ERRCODE = '40001';
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_to_recordset(p_proposal.alignment_payload->'source_rows') AS s(
            data date, data_uscita date, ingresso_at timestamptz, uscita_at timestamptz)
        JOIN public.timbrature t ON t.user_id = p_proposal.employee_id AND NOT (t.id = ANY(target_ids))
            AND t.stato IS DISTINCT FROM 'rejected' AND t.data <= s.data_uscita
            AND COALESCE(t.data_uscita, CASE WHEN t.ora_ingresso IS NOT NULL
                AND t.ora_uscita IS NULL THEN 'infinity'::date ELSE t.data END) >= s.data
            AND (t.ingresso_at IS NULL OR t.uscita_at IS NULL
                OR (t.ingresso_at < s.uscita_at AND t.uscita_at > s.ingresso_at))
    ) THEN
        RAISE EXCEPTION 'Un altro turno si sovrappone: chiedi all’ufficio una nuova proposta.' USING ERRCODE = '40001';
    END IF;
    SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY t.id), '[]'::jsonb) INTO before_rows
        FROM public.timbrature t WHERE t.id = ANY(target_ids);
    SELECT COALESCE(jsonb_agg(to_jsonb(h) ORDER BY h.id), '[]'::jsonb) INTO before_history
        FROM public.timbrature_modifiche h WHERE h.timbratura_id = ANY(target_ids);
    INSERT INTO public.attendance_proposal_events(proposal_id,actor_id,action,revision,detail)
    SELECT p_proposal.id,p_proposal.proposed_by,'deleted_snapshot',p_proposal.revision+1,
        jsonb_build_object('row',r,'history',COALESCE((
            SELECT jsonb_agg(h ORDER BY h->>'id')
            FROM jsonb_array_elements(before_history) h WHERE h->>'timbratura_id'=r->>'id'
        ),'[]'::jsonb))
    FROM jsonb_array_elements(before_rows) r;
    DELETE FROM public.timbrature WHERE id = ANY(target_ids);
    WITH inserted AS (
        INSERT INTO public.timbrature(user_id, data, data_uscita, ora_ingresso, ora_uscita, ingresso_at, uscita_at,
            pausa_inizio, pausa_fine, pausa_inizio_at, pausa_fine_at, pausa_minuti, calcolo_versione,
            tipo, stato, approved_by, approved_at, note)
        SELECT p_proposal.employee_id, s.data, s.data_uscita, s.ora_ingresso, s.ora_uscita, s.ingresso_at, s.uscita_at,
            s.pausa_inizio, s.pausa_fine, s.pausa_inizio_at, s.pausa_fine_at, s.pausa_minuti, 2,
            s.tipo, 'approved', p_proposal.proposed_by, now(), '[ALLINEAMENTO APPROVATO] ' || p_proposal.reason
        FROM jsonb_to_recordset(p_proposal.alignment_payload->'source_rows') AS s(
            data date, data_uscita date, ora_ingresso time, ora_uscita time, ingresso_at timestamptz, uscita_at timestamptz,
            pausa_inizio time, pausa_fine time, pausa_inizio_at timestamptz, pausa_fine_at timestamptz,
            pausa_minuti integer, tipo text)
        RETURNING *
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(inserted) ORDER BY id), '[]'::jsonb) INTO after_rows FROM inserted;
    IF (SELECT COALESCE(jsonb_agg(public.attendance_proposal_values(row_value) - 'note'
            ORDER BY row_value.ingresso_at, row_value.id), '[]'::jsonb)
        FROM jsonb_populate_recordset(NULL::public.timbrature, after_rows) AS row_value)
        IS DISTINCT FROM p_proposal.after_values THEN
        RAISE EXCEPTION 'I valori calcolati sono diversi dalla proposta.' USING ERRCODE = '40001';
    END IF;
    INSERT INTO public.attendance_alignment_audit(actor_id, source_id, target_id, day, reason, before_rows, before_history, after_rows)
    VALUES (p_proposal.proposed_by, (p_proposal.alignment_payload->>'source_id')::uuid,
        p_proposal.employee_id, p_proposal.day, p_proposal.reason, before_rows, before_history, after_rows);
END;
$$;
REVOKE ALL ON FUNCTION public.accept_attendance_day_alignment(public.attendance_proposals) FROM PUBLIC, anon, authenticated, service_role;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.attendance_alignment_audit FROM service_role;

-- Immediate alignment is incompatible with the approval workflow.
REVOKE ALL ON FUNCTION public.align_attendance_day(uuid, uuid, date, text, jsonb, jsonb) FROM PUBLIC, anon, authenticated, service_role;
DO $$
BEGIN
    IF to_regprocedure('public.align_attendance_month(uuid,date,text,uuid[],jsonb,date[],jsonb,jsonb)') IS NOT NULL THEN
        REVOKE ALL ON FUNCTION public.align_attendance_month(uuid, date, text, uuid[], jsonb, date[], jsonb, jsonb)
            FROM PUBLIC, anon, authenticated, service_role;
    END IF;
END;
$$;
NOTIFY pgrst, 'reload schema';
COMMIT;
