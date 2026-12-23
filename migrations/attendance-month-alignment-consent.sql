-- Staged: apply only together with the other consent and clock-access migrations.
BEGIN;

CREATE UNIQUE INDEX IF NOT EXISTS attendance_proposals_one_open_alignment_month
    ON public.attendance_proposals(employee_id, day)
    WHERE kind = 'alignment_month' AND status IN ('pending', 'revision_requested');

CREATE OR REPLACE FUNCTION public.attendance_alignment_interval(p_row public.timbrature)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
    SELECT jsonb_build_object('data', p_row.data, 'data_uscita', p_row.data_uscita,
        'ora_ingresso', p_row.ora_ingresso, 'ora_uscita', p_row.ora_uscita,
        'ingresso_at', p_row.ingresso_at, 'uscita_at', p_row.uscita_at,
        'pausa_inizio', p_row.pausa_inizio, 'pausa_fine', p_row.pausa_fine,
        'pausa_inizio_at', p_row.pausa_inizio_at, 'pausa_fine_at', p_row.pausa_fine_at,
        'pausa_minuti', p_row.pausa_minuti);
$$;
REVOKE ALL ON FUNCTION public.attendance_alignment_interval(public.timbrature) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.attendance_alignment_interval_valid(p_row public.timbrature)
RETURNS boolean LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
    SELECT COALESCE(
        p_row.calcolo_versione = 2 AND p_row.stato = 'approved'
        AND p_row.tipo IN ('normale','straordinario','trasferta')
        AND p_row.ingresso_at IS NOT NULL AND p_row.uscita_at > p_row.ingresso_at
        AND p_row.data = (p_row.ingresso_at AT TIME ZONE 'Europe/Rome')::date
        AND p_row.data_uscita = (p_row.uscita_at AT TIME ZONE 'Europe/Rome')::date
        AND p_row.ora_ingresso = (p_row.ingresso_at AT TIME ZONE 'Europe/Rome')::time
        AND p_row.ora_uscita = (p_row.uscita_at AT TIME ZONE 'Europe/Rome')::time
        AND (
            (p_row.pausa_inizio_at IS NULL AND p_row.pausa_fine_at IS NULL
                AND p_row.pausa_inizio IS NULL AND p_row.pausa_fine IS NULL AND p_row.pausa_minuti = 0)
            OR (p_row.pausa_inizio_at >= p_row.ingresso_at AND p_row.pausa_fine_at >= p_row.pausa_inizio_at
                AND p_row.pausa_fine_at <= p_row.uscita_at
                AND p_row.pausa_inizio = (p_row.pausa_inizio_at AT TIME ZONE 'Europe/Rome')::time
                AND p_row.pausa_fine = (p_row.pausa_fine_at AT TIME ZONE 'Europe/Rome')::time
                AND p_row.pausa_minuti = round(extract(epoch FROM (p_row.pausa_fine_at - p_row.pausa_inizio_at)) / 60))
        ), false);
$$;
REVOKE ALL ON FUNCTION public.attendance_alignment_interval_valid(public.timbrature) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.propose_attendance_month_alignment(
    p_source uuid, p_month date, p_reason text, p_targets uuid[], p_expected jsonb,
    p_excluded date[], p_new_sources jsonb, p_assignments jsonb
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid := public.attendance_proposal_actor(true);
    month_end date;
    item record;
    draft jsonb;
    source_row public.timbrature%ROWTYPE;
    target_row public.timbrature%ROWTYPE;
    desired public.timbrature%ROWTYPE;
    target uuid;
    changed_ids uuid[];
    operations jsonb;
    before_rows jsonb;
    after_rows jsonb;
    snapshot jsonb;
    source_proposal uuid;
    proposal_id uuid;
    source_name text;
    proposal_count integer := 0;
BEGIN
    IF p_source IS NULL OR p_month IS NULL OR p_month <> date_trunc('month', p_month)::date
        OR p_reason IS NULL OR length(trim(p_reason)) = 0 OR length(p_reason) > 500
        OR p_targets IS NULL OR cardinality(p_targets) = 0 OR cardinality(p_targets) > 100
        OR p_source = ANY(p_targets) OR array_position(p_targets, NULL) IS NOT NULL
        OR (SELECT count(DISTINCT value) FROM unnest(p_targets) value) <> cardinality(p_targets)
        OR jsonb_typeof(p_expected) IS DISTINCT FROM 'array'
        OR jsonb_typeof(p_new_sources) IS DISTINCT FROM 'array'
        OR jsonb_typeof(p_assignments) IS DISTINCT FROM 'array'
        OR jsonb_array_length(p_expected) > 10000 OR jsonb_array_length(p_new_sources) > 500
        OR jsonb_array_length(p_assignments) = 0 OR jsonb_array_length(p_assignments) > 10000 THEN
        RAISE EXCEPTION 'Dati di allineamento non validi.' USING ERRCODE = '22023';
    END IF;
    month_end := (p_month + interval '1 month')::date;
    p_excluded := COALESCE(p_excluded, ARRAY[]::date[]);
    SELECT concat_ws(' ', nome, cognome) INTO source_name FROM public.users WHERE id = p_source;
    IF source_name IS NULL
        OR EXISTS (SELECT 1 FROM unnest(p_excluded) d WHERE d IS NULL OR d < p_month OR d >= month_end)
        OR (SELECT count(*) FROM public.users WHERE id = p_source OR id = ANY(p_targets)) <> cardinality(p_targets) + 1 THEN
        RAISE EXCEPTION 'Dipendenti o giornate non validi.' USING ERRCODE = '22023';
    END IF;
    LOCK TABLE public.timbrature IN SHARE ROW EXCLUSIVE MODE;
    IF EXISTS (
        (SELECT DISTINCT id, user_id, updated_at FROM public.timbrature_giornaliere
            WHERE giorno >= p_month AND giorno < month_end AND (user_id = p_source OR user_id = ANY(p_targets))
         EXCEPT SELECT id, user_id, updated_at FROM jsonb_to_recordset(p_expected) AS x(id uuid, user_id uuid, updated_at timestamptz))
        UNION ALL
        (SELECT id, user_id, updated_at FROM jsonb_to_recordset(p_expected) AS x(id uuid, user_id uuid, updated_at timestamptz)
         EXCEPT SELECT DISTINCT id, user_id, updated_at FROM public.timbrature_giornaliere
            WHERE giorno >= p_month AND giorno < month_end AND (user_id = p_source OR user_id = ANY(p_targets)))
    ) THEN
        RAISE EXCEPTION 'Le timbrature sono cambiate. Aggiorna il confronto e riprova.' USING ERRCODE = '40001';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid, target_row_id uuid)
        GROUP BY a.source_id, a.target_id HAVING count(*) > 1)
        OR EXISTS (SELECT 1 FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid, target_row_id uuid)
            WHERE a.target_row_id IS NOT NULL GROUP BY a.target_row_id HAVING count(*) > 1)
        OR EXISTS (SELECT 1 FROM jsonb_to_recordset(p_new_sources) AS d(id uuid) GROUP BY d.id HAVING count(*) > 1) THEN
        RAISE EXCEPTION 'Un turno è stato abbinato più volte.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM unnest(p_targets) t WHERE NOT EXISTS (
        SELECT 1 FROM jsonb_to_recordset(p_assignments) AS a(target_id uuid) WHERE a.target_id = t)) THEN
        RAISE EXCEPTION 'Ogni destinatario deve avere almeno un turno proposto.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid)
        WHERE a.source_id IS NULL OR a.target_id IS NULL OR NOT (a.target_id = ANY(p_targets))) THEN
        RAISE EXCEPTION 'Abbinamento non valido.' USING ERRCODE = '22023';
    END IF;
    SELECT COALESCE(array_agg(target_row_id), ARRAY[]::uuid[]) INTO changed_ids
        FROM jsonb_to_recordset(p_assignments) AS a(target_row_id uuid) WHERE target_row_id IS NOT NULL;
    IF EXISTS (SELECT 1 FROM public.attendance_proposals p
        WHERE p.attendance_id = ANY(changed_ids) AND p.status IN ('requested','pending','revision_requested')) THEN
        RAISE EXCEPTION 'Una timbratura ha già una richiesta in sospeso.' USING ERRCODE = '23505';
    END IF;
    IF EXISTS (SELECT 1 FROM public.attendance_proposals p
        WHERE p.kind = 'alignment_month' AND p.day = p_month
            AND (p.employee_id = ANY(p_targets) OR (jsonb_array_length(p_new_sources) > 0 AND p.employee_id = p_source))
            AND p.status IN ('pending','revision_requested')) THEN
        RAISE EXCEPTION 'Un dipendente ha già una proposta mensile in sospeso. Gestiscila prima di inviarne un’altra.'
            USING ERRCODE = '23505';
    END IF;

    operations := '[]'::jsonb; before_rows := '[]'::jsonb; after_rows := '[]'::jsonb;
    FOR draft IN SELECT value FROM jsonb_array_elements(p_new_sources) LOOP
        source_row := jsonb_populate_record(NULL::public.timbrature, draft);
        source_row.user_id := p_source; source_row.calcolo_versione := 2;
        source_row.tipo := 'normale'; source_row.stato := 'approved'; source_row.note := NULL;
        IF source_row.id IS NULL OR source_row.data < p_month OR source_row.data >= month_end
            OR NOT public.attendance_alignment_interval_valid(source_row)
            OR EXISTS (SELECT 1 FROM public.timbrature WHERE id = source_row.id)
            OR NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid) WHERE a.source_id = source_row.id)
            OR EXISTS (SELECT 1 FROM unnest(p_excluded) d WHERE d >= source_row.data
                AND d <= ((source_row.uscita_at - interval '1 microsecond') AT TIME ZONE 'Europe/Rome')::date)
            OR EXISTS (SELECT 1 FROM public.timbrature t WHERE t.user_id = p_source AND t.stato IS DISTINCT FROM 'rejected'
                AND t.data <= source_row.data_uscita
                AND COALESCE(t.data_uscita, CASE WHEN t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL
                    THEN 'infinity'::date ELSE t.data END) >= source_row.data
                AND (t.ingresso_at IS NULL OR t.uscita_at IS NULL
                    OR (t.ingresso_at < source_row.uscita_at AND t.uscita_at > source_row.ingresso_at)))
            OR EXISTS (SELECT 1 FROM jsonb_array_elements(operations) o
                WHERE (o->'interval'->>'ingresso_at')::timestamptz < source_row.uscita_at
                    AND (o->'interval'->>'uscita_at')::timestamptz > source_row.ingresso_at) THEN
            RAISE EXCEPTION 'Turno manuale del campione non valido o sovrapposto.' USING ERRCODE = '22023';
        END IF;
        snapshot := public.attendance_proposal_values(source_row);
        operations := operations || jsonb_build_array(jsonb_build_object('target_id', source_row.id,
            'is_insert', true, 'interval', public.attendance_alignment_interval(source_row),
            'tipo', source_row.tipo, 'after', snapshot));
        before_rows := before_rows || jsonb_build_array(jsonb_build_object('missing', true, 'data', source_row.data));
        after_rows := after_rows || jsonb_build_array(snapshot);
    END LOOP;
    IF jsonb_array_length(operations) > 0 THEN
        INSERT INTO public.attendance_proposals(employee_id, attendance_id, day, status, reason, before_values,
            after_values, proposed_by, kind, alignment_payload)
        VALUES (p_source, NULL, p_month, 'pending', trim(p_reason), before_rows, after_rows, actor,
            'alignment_month', jsonb_build_object('source_id', p_source, 'operations', operations))
        RETURNING id INTO source_proposal;
        INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
        VALUES (source_proposal, actor, 'proposed', 1,
            jsonb_build_object('reason', trim(p_reason), 'before', before_rows, 'after', after_rows));
        proposal_count := proposal_count + 1;
    END IF;

    FOREACH target IN ARRAY p_targets LOOP
        operations := '[]'::jsonb; before_rows := '[]'::jsonb; after_rows := '[]'::jsonb;
        FOR item IN SELECT * FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid, target_row_id uuid)
            WHERE a.target_id = target LOOP
            IF item.source_id IS NULL THEN RAISE EXCEPTION 'Abbinamento non valido.' USING ERRCODE = '22023'; END IF;
            SELECT * INTO source_row FROM public.timbrature WHERE id = item.source_id AND user_id = p_source;
            IF NOT FOUND THEN
                SELECT value INTO draft FROM jsonb_array_elements(p_new_sources)
                    WHERE (value->>'id')::uuid = item.source_id;
                IF draft IS NULL THEN RAISE EXCEPTION 'Turno del campione non disponibile.' USING ERRCODE = '22023'; END IF;
                source_row := jsonb_populate_record(NULL::public.timbrature, draft);
                source_row.user_id := p_source; source_row.calcolo_versione := 2;
                source_row.tipo := 'normale'; source_row.stato := 'approved'; source_row.note := NULL;
            END IF;
            IF NOT public.attendance_alignment_interval_valid(source_row)
                OR source_row.data >= month_end
                OR ((source_row.uscita_at - interval '1 microsecond') AT TIME ZONE 'Europe/Rome')::date < p_month
                OR EXISTS (SELECT 1 FROM unnest(p_excluded) d WHERE d >= source_row.data
                    AND d <= ((source_row.uscita_at - interval '1 microsecond') AT TIME ZONE 'Europe/Rome')::date) THEN
                RAISE EXCEPTION 'Turno del campione non valido o attraversa una giornata esclusa.' USING ERRCODE = '22023';
            END IF;
            IF item.target_row_id IS NOT NULL THEN
                SELECT * INTO target_row FROM public.timbrature WHERE id = item.target_row_id AND user_id = target;
                IF NOT FOUND OR NOT public.attendance_alignment_interval_valid(target_row)
                    OR greatest(target_row.data, source_row.data, p_month) >
                        least(((source_row.uscita_at - interval '1 microsecond') AT TIME ZONE 'Europe/Rome')::date,
                            ((target_row.uscita_at - interval '1 microsecond') AT TIME ZONE 'Europe/Rome')::date, month_end - 1)
                    OR EXISTS (SELECT 1 FROM unnest(p_excluded) d WHERE d >= target_row.data
                        AND d <= ((target_row.uscita_at - interval '1 microsecond') AT TIME ZONE 'Europe/Rome')::date) THEN
                    RAISE EXCEPTION 'Turno di destinazione non valido o non abbinabile.' USING ERRCODE = '22023';
                END IF;
                desired := jsonb_populate_record(target_row, public.attendance_alignment_interval(source_row));
                before_rows := before_rows || jsonb_build_array(public.attendance_proposal_values(target_row));
            ELSE
                desired := source_row; desired.user_id := target; desired.note := NULL;
                before_rows := before_rows || jsonb_build_array(jsonb_build_object('missing', true, 'data', source_row.data));
            END IF;
            IF EXISTS (SELECT 1 FROM public.timbrature t WHERE t.user_id = target AND t.stato IS DISTINCT FROM 'rejected'
                AND NOT (t.id = ANY(changed_ids)) AND t.data <= source_row.data_uscita
                AND COALESCE(t.data_uscita, CASE WHEN t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL
                    THEN 'infinity'::date ELSE t.data END) >= source_row.data
                AND (t.ingresso_at IS NULL OR t.uscita_at IS NULL
                    OR (t.ingresso_at < source_row.uscita_at AND t.uscita_at > source_row.ingresso_at)))
                OR EXISTS (SELECT 1 FROM jsonb_array_elements(operations) o
                    WHERE (o->'interval'->>'ingresso_at')::timestamptz < source_row.uscita_at
                        AND (o->'interval'->>'uscita_at')::timestamptz > source_row.ingresso_at) THEN
                RAISE EXCEPTION 'Un turno proposto si sovrappone a un altro turno di destinazione.' USING ERRCODE = '22023';
            END IF;
            snapshot := public.attendance_proposal_values(desired);
            operations := operations || jsonb_build_array(jsonb_build_object(
                'target_id', COALESCE(item.target_row_id, gen_random_uuid()), 'is_insert', item.target_row_id IS NULL,
                'expected_updated_at', CASE WHEN item.target_row_id IS NULL THEN NULL ELSE target_row.updated_at END,
                'source_id', source_row.id, 'interval', public.attendance_alignment_interval(source_row),
                'tipo', desired.tipo, 'after', snapshot));
            after_rows := after_rows || jsonb_build_array(snapshot);
        END LOOP;
        INSERT INTO public.attendance_proposals(employee_id, attendance_id, day, status, reason, before_values,
            after_values, proposed_by, source_name, kind, alignment_payload)
        VALUES (target, NULL, p_month, 'pending', trim(p_reason), before_rows, after_rows, actor, source_name,
            'alignment_month', jsonb_build_object('source_id', p_source, 'operations', operations,
                'source_proposal', CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(operations) o
                    WHERE EXISTS (SELECT 1 FROM jsonb_to_recordset(p_new_sources) AS d(id uuid)
                        WHERE d.id = (o->>'source_id')::uuid)) THEN source_proposal ELSE NULL END))
        RETURNING id INTO proposal_id;
        INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
        VALUES (proposal_id, actor, 'proposed', 1,
            jsonb_build_object('reason', trim(p_reason), 'source', source_name, 'before', before_rows, 'after', after_rows));
        proposal_count := proposal_count + 1;
    END LOOP;
    RETURN jsonb_build_object('proposals', proposal_count, 'source_proposal', source_proposal);
END;
$$;
REVOKE ALL ON FUNCTION public.propose_attendance_month_alignment(uuid, date, text, uuid[], jsonb, date[], jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.propose_attendance_month_alignment(uuid, date, text, uuid[], jsonb, date[], jsonb, jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.accept_attendance_month_alignment(p_proposal public.attendance_proposals)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    operation jsonb;
    row_id uuid;
    changed_ids uuid[];
    source_row public.timbrature%ROWTYPE;
    original public.timbrature%ROWTYPE;
    result public.timbrature%ROWTYPE;
    desired public.timbrature%ROWTYPE;
    before_rows jsonb := '[]'::jsonb;
    after_rows jsonb := '[]'::jsonb;
    dependency uuid := (p_proposal.alignment_payload->>'source_proposal')::uuid;
BEGIN
    IF dependency IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.attendance_proposals
        WHERE id = dependency AND status = 'accepted') THEN
        RAISE EXCEPTION 'Attendi l’accettazione dei turni nuovi del campione o contatta l’ufficio.' USING ERRCODE = '40001';
    END IF;
    LOCK TABLE public.timbrature IN SHARE ROW EXCLUSIVE MODE;
    SELECT COALESCE(array_agg((o->>'target_id')::uuid), ARRAY[]::uuid[]) INTO changed_ids
        FROM jsonb_array_elements(p_proposal.alignment_payload->'operations') o WHERE NOT (o->>'is_insert')::boolean;
    IF EXISTS (SELECT 1 FROM public.attendance_proposals p WHERE p.attendance_id = ANY(changed_ids)
        AND p.status IN ('requested','pending','revision_requested')) THEN
        RAISE EXCEPTION 'Una timbratura ha una richiesta in sospeso. Contatta l’ufficio.' USING ERRCODE = '40001';
    END IF;
    FOR operation IN SELECT value FROM jsonb_array_elements(p_proposal.alignment_payload->'operations') LOOP
        row_id := (operation->>'target_id')::uuid;
        desired := jsonb_populate_record(NULL::public.timbrature, operation->'interval');
        IF operation ? 'source_id' THEN
            SELECT * INTO source_row FROM public.timbrature WHERE id = (operation->>'source_id')::uuid
                AND user_id = (p_proposal.alignment_payload->>'source_id')::uuid;
            IF NOT FOUND OR NOT public.attendance_alignment_interval_valid(source_row)
                OR public.attendance_alignment_interval(source_row) IS DISTINCT FROM operation->'interval' THEN
                RAISE EXCEPTION 'Il turno del campione è cambiato: contatta l’ufficio.' USING ERRCODE = '40001';
            END IF;
        END IF;
        IF (operation->>'is_insert')::boolean THEN
            IF EXISTS (SELECT 1 FROM public.timbrature WHERE id = row_id) THEN
                RAISE EXCEPTION 'Il turno proposto esiste già. Contatta l’ufficio.' USING ERRCODE = '40001';
            END IF;
        ELSE
            SELECT * INTO original FROM public.timbrature WHERE id = row_id AND user_id = p_proposal.employee_id;
            IF NOT FOUND OR original.updated_at IS DISTINCT FROM (operation->>'expected_updated_at')::timestamptz THEN
                RAISE EXCEPTION 'La timbratura è cambiata: contatta l’ufficio.' USING ERRCODE = '40001';
            END IF;
        END IF;
        IF EXISTS (SELECT 1 FROM public.timbrature t WHERE t.user_id = p_proposal.employee_id AND t.stato IS DISTINCT FROM 'rejected'
            AND NOT (t.id = ANY(changed_ids)) AND t.data <= desired.data_uscita
            AND COALESCE(t.data_uscita, CASE WHEN t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL
                THEN 'infinity'::date ELSE t.data END) >= desired.data
            AND (t.ingresso_at IS NULL OR t.uscita_at IS NULL
                OR (t.ingresso_at < desired.uscita_at AND t.uscita_at > desired.ingresso_at))) THEN
            RAISE EXCEPTION 'Un altro turno si sovrappone: contatta l’ufficio.' USING ERRCODE = '40001';
        END IF;
    END LOOP;
    FOR operation IN SELECT value FROM jsonb_array_elements(p_proposal.alignment_payload->'operations') LOOP
        row_id := (operation->>'target_id')::uuid;
        desired := jsonb_populate_record(NULL::public.timbrature, operation->'interval');
        IF (operation->>'is_insert')::boolean THEN
            INSERT INTO public.timbrature(id, user_id, data, data_uscita, ora_ingresso, ora_uscita, ingresso_at, uscita_at,
                pausa_inizio, pausa_fine, pausa_inizio_at, pausa_fine_at, pausa_minuti, calcolo_versione,
                tipo, stato, approved_by, approved_at, note)
            VALUES (row_id, p_proposal.employee_id, desired.data, desired.data_uscita, desired.ora_ingresso,
                desired.ora_uscita, desired.ingresso_at, desired.uscita_at, desired.pausa_inizio, desired.pausa_fine,
                desired.pausa_inizio_at, desired.pausa_fine_at, desired.pausa_minuti, 2,
                operation->>'tipo', 'approved', p_proposal.proposed_by, now(), NULL)
            RETURNING * INTO result;
        ELSE
            SELECT * INTO original FROM public.timbrature WHERE id = row_id;
            before_rows := before_rows || jsonb_build_array(to_jsonb(original));
            UPDATE public.timbrature SET data=desired.data, data_uscita=desired.data_uscita,
                ora_ingresso=desired.ora_ingresso, ora_uscita=desired.ora_uscita,
                ingresso_at=desired.ingresso_at, uscita_at=desired.uscita_at,
                pausa_inizio=desired.pausa_inizio, pausa_fine=desired.pausa_fine,
                pausa_inizio_at=desired.pausa_inizio_at, pausa_fine_at=desired.pausa_fine_at,
                pausa_minuti=desired.pausa_minuti, updated_at=clock_timestamp()
            WHERE id=row_id RETURNING * INTO result;
            INSERT INTO public.timbrature_modifiche(timbratura_id, campo_modificato, valore_vecchio, valore_nuovo, motivo, modificato_da)
            VALUES (row_id, 'allineamento_mensile', to_jsonb(original)::text, to_jsonb(result)::text,
                p_proposal.reason, p_proposal.proposed_by);
        END IF;
        IF public.attendance_proposal_values(result) IS DISTINCT FROM operation->'after' THEN
            RAISE EXCEPTION 'I valori calcolati sono diversi dalla proposta.' USING ERRCODE = '40001';
        END IF;
        after_rows := after_rows || jsonb_build_array(to_jsonb(result));
    END LOOP;
    INSERT INTO public.attendance_alignment_audit(actor_id, source_id, target_id, day, reason, before_rows, before_history, after_rows)
    VALUES (p_proposal.proposed_by, (p_proposal.alignment_payload->>'source_id')::uuid, p_proposal.employee_id,
        p_proposal.day, p_proposal.reason, before_rows, '[]'::jsonb, after_rows);
END;
$$;
REVOKE ALL ON FUNCTION public.accept_attendance_month_alignment(public.attendance_proposals) FROM PUBLIC, anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
COMMIT;
