-- NOT FOR DEPLOYMENT: this legacy function applies changes without employee consent.
-- Apply after attendance-day-alignment.sql, only when releasing the monthly workflow.
BEGIN;

CREATE OR REPLACE FUNCTION public.align_attendance_month(
    p_source uuid, p_month date, p_reason text, p_targets uuid[], p_expected jsonb,
    p_excluded date[], p_new_sources jsonb, p_assignments jsonb
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid;
    month_end date;
    item record;
    source_row public.timbrature%ROWTYPE;
    target_before public.timbrature%ROWTYPE;
    target_after public.timbrature%ROWTYPE;
    changed_ids uuid[];
    created_count integer := 0;
    updated_count integer := 0;
BEGIN
    SELECT id INTO actor FROM public.users WHERE auth_id = auth.uid()
        AND lower(stato) = 'attivo' AND lower(ruolo) IN ('titolare', 'tecnico', 'segreteria')
        AND NOT COALESCE(first_login, false);
    IF actor IS NULL THEN
        RAISE EXCEPTION 'Accesso agli orari non consentito.' USING ERRCODE = '42501';
    END IF;
    IF p_source IS NULL OR p_month IS NULL OR p_month <> date_trunc('month', p_month)::date
        OR p_reason IS NULL OR length(trim(p_reason)) = 0 OR length(p_reason) > 500
        OR p_targets IS NULL OR cardinality(p_targets) = 0 OR cardinality(p_targets) > 100
        OR p_source = ANY(p_targets) OR array_position(p_targets, NULL) IS NOT NULL
        OR (SELECT count(DISTINCT value) FROM unnest(p_targets) value) <> cardinality(p_targets)
        OR jsonb_typeof(p_expected) IS DISTINCT FROM 'array'
        OR jsonb_typeof(p_new_sources) IS DISTINCT FROM 'array'
        OR jsonb_typeof(p_assignments) IS DISTINCT FROM 'array'
        OR jsonb_array_length(p_expected) > 10000 OR jsonb_array_length(p_new_sources) > 500
        OR jsonb_array_length(p_assignments) > 10000 THEN
        RAISE EXCEPTION 'Dati di allineamento non validi.' USING ERRCODE = '22023';
    END IF;
    month_end := (p_month + interval '1 month')::date;
    p_excluded := COALESCE(p_excluded, ARRAY[]::date[]);
    IF EXISTS (SELECT 1 FROM unnest(p_excluded) d WHERE d IS NULL OR d < p_month OR d >= month_end)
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

    FOR item IN SELECT * FROM jsonb_to_recordset(p_new_sources) AS x(
        id uuid, data date, data_uscita date, ora_ingresso time, ora_uscita time,
        ingresso_at timestamptz, uscita_at timestamptz,
        pausa_inizio time, pausa_fine time, pausa_inizio_at timestamptz, pausa_fine_at timestamptz,
        pausa_minuti integer
    ) LOOP
        IF item.id IS NULL OR item.data IS NULL OR item.data < p_month OR item.data >= month_end
            OR NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid)
                WHERE a.source_id = item.id)
            OR item.data = ANY(p_excluded) OR item.ingresso_at IS NULL OR item.uscita_at IS NULL
            OR item.uscita_at <= item.ingresso_at OR item.data_uscita IS NULL
            OR item.data <> (item.ingresso_at AT TIME ZONE 'Europe/Rome')::date
            OR item.data_uscita <> (item.uscita_at AT TIME ZONE 'Europe/Rome')::date
            OR item.ora_ingresso IS DISTINCT FROM (item.ingresso_at AT TIME ZONE 'Europe/Rome')::time
            OR item.ora_uscita IS DISTINCT FROM (item.uscita_at AT TIME ZONE 'Europe/Rome')::time THEN
            RAISE EXCEPTION 'Turno manuale del campione non valido.' USING ERRCODE = '22023';
        END IF;
        IF EXISTS (SELECT 1 FROM public.timbrature t WHERE t.user_id = p_source AND t.stato <> 'rejected'
            AND t.data <= item.data_uscita
            AND COALESCE(t.data_uscita, CASE WHEN t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL
                THEN 'infinity'::date ELSE t.data END) >= item.data
            AND (t.ingresso_at IS NULL OR t.uscita_at IS NULL
                OR (t.ingresso_at < item.uscita_at AND t.uscita_at > item.ingresso_at))) THEN
            RAISE EXCEPTION 'Il turno manuale si sovrappone a un turno del campione.' USING ERRCODE = '22023';
        END IF;
        INSERT INTO public.timbrature(id, user_id, data, data_uscita, ora_ingresso, ora_uscita,
            ingresso_at, uscita_at, pausa_inizio, pausa_fine, pausa_inizio_at, pausa_fine_at,
            pausa_minuti, calcolo_versione, tipo, stato, approved_by, approved_at, note)
        VALUES (item.id, p_source, item.data, item.data_uscita, item.ora_ingresso, item.ora_uscita,
            item.ingresso_at, item.uscita_at, item.pausa_inizio, item.pausa_fine, item.pausa_inizio_at,
            item.pausa_fine_at, item.pausa_minuti, 2, 'normale', 'approved', actor, now(),
            '[ALLINEAMENTO MENSILE ADMIN] ' || trim(p_reason))
        RETURNING * INTO source_row;
        INSERT INTO public.attendance_alignment_audit(actor_id, source_id, target_id, day, reason, before_rows, before_history, after_rows)
        VALUES (actor, p_source, p_source, source_row.data, trim(p_reason), '[]', '[]', jsonb_build_array(to_jsonb(source_row)));
        created_count := created_count + 1;
    END LOOP;

    IF EXISTS (
        SELECT 1 FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid, target_row_id uuid)
        GROUP BY a.source_id, a.target_id HAVING count(*) > 1
    ) OR EXISTS (
        SELECT 1 FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid, target_row_id uuid)
        WHERE a.target_row_id IS NOT NULL GROUP BY a.target_row_id HAVING count(*) > 1
    ) THEN
        RAISE EXCEPTION 'Un turno è stato abbinato più volte.' USING ERRCODE = '22023';
    END IF;
    SELECT COALESCE(array_agg(target_row_id), ARRAY[]::uuid[]) INTO changed_ids
        FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid, target_row_id uuid)
        WHERE target_row_id IS NOT NULL;
    FOR item IN SELECT * FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid, target_row_id uuid) LOOP
        IF item.source_id IS NULL OR item.target_id IS NULL OR NOT (item.target_id = ANY(p_targets)) THEN
            RAISE EXCEPTION 'Abbinamento non valido.' USING ERRCODE = '22023';
        END IF;
        SELECT * INTO source_row FROM public.timbrature WHERE id = item.source_id AND user_id = p_source;
        IF NOT FOUND OR source_row.stato IS DISTINCT FROM 'approved' OR source_row.calcolo_versione IS DISTINCT FROM 2
            OR source_row.tipo IS NULL OR source_row.tipo NOT IN ('normale', 'straordinario', 'trasferta')
            OR source_row.ingresso_at IS NULL OR source_row.uscita_at IS NULL OR source_row.data_uscita IS NULL
            OR (source_row.pausa_inizio_at IS NOT NULL AND source_row.pausa_fine_at IS NULL)
            OR (source_row.pausa_inizio_at IS NULL AND (source_row.pausa_inizio IS NOT NULL
                OR source_row.pausa_fine IS NOT NULL OR source_row.pausa_fine_at IS NOT NULL
                OR COALESCE(source_row.pausa_minuti, 0) <> 0))
            OR NOT EXISTS (SELECT 1 FROM public.timbrature_giornaliere s WHERE s.id = item.source_id
                AND s.giorno >= p_month AND s.giorno < month_end AND s.giorno <> ALL(p_excluded))
            OR EXISTS (SELECT 1 FROM public.timbrature_giornaliere s WHERE s.id = item.source_id AND s.giorno = ANY(p_excluded)) THEN
            RAISE EXCEPTION 'Turno del campione non valido o attraversa una giornata esclusa.' USING ERRCODE = '22023';
        END IF;
        IF item.target_row_id IS NOT NULL THEN
            SELECT * INTO target_before FROM public.timbrature WHERE id = item.target_row_id AND user_id = item.target_id;
            IF NOT FOUND OR target_before.stato IS DISTINCT FROM 'approved'
                OR target_before.tipo IS NULL OR target_before.tipo NOT IN ('normale', 'straordinario', 'trasferta')
                OR target_before.calcolo_versione IS DISTINCT FROM 2
                OR target_before.ingresso_at IS NULL OR target_before.uscita_at IS NULL
                OR (target_before.pausa_inizio_at IS NOT NULL AND target_before.pausa_fine_at IS NULL)
                OR (target_before.pausa_inizio_at IS NULL AND (target_before.pausa_inizio IS NOT NULL
                    OR target_before.pausa_fine IS NOT NULL OR target_before.pausa_fine_at IS NOT NULL
                    OR COALESCE(target_before.pausa_minuti, 0) <> 0))
                OR EXISTS (SELECT 1 FROM public.timbrature_giornaliere t WHERE t.id = item.target_row_id AND t.giorno = ANY(p_excluded))
                OR NOT EXISTS (SELECT 1 FROM public.timbrature_giornaliere s JOIN public.timbrature_giornaliere t ON t.giorno = s.giorno
                    WHERE s.id = item.source_id AND t.id = item.target_row_id
                    AND s.giorno >= p_month AND s.giorno < month_end AND s.giorno <> ALL(p_excluded)) THEN
                RAISE EXCEPTION 'Turno di destinazione non valido o non abbinabile.' USING ERRCODE = '22023';
            END IF;
        END IF;
        IF EXISTS (
            SELECT 1 FROM public.timbrature t WHERE t.user_id = item.target_id AND t.stato <> 'rejected'
                AND NOT (t.id = ANY(changed_ids)) AND t.data <= source_row.data_uscita
                AND COALESCE(t.data_uscita, CASE WHEN t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL
                    THEN 'infinity'::date ELSE t.data END) >= source_row.data
                AND (t.ingresso_at IS NULL OR t.uscita_at IS NULL
                    OR (t.ingresso_at < source_row.uscita_at AND t.uscita_at > source_row.ingresso_at))
        ) OR EXISTS (
            SELECT 1 FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid, target_row_id uuid)
            JOIN public.timbrature s ON s.id = a.source_id
            WHERE a.target_id = item.target_id AND a.source_id <> item.source_id
                AND s.ingresso_at < source_row.uscita_at AND s.uscita_at > source_row.ingresso_at
        ) THEN
            RAISE EXCEPTION 'Un turno proposto si sovrappone a un altro turno di destinazione.' USING ERRCODE = '22023';
        END IF;
    END LOOP;

    FOR item IN SELECT * FROM jsonb_to_recordset(p_assignments) AS a(source_id uuid, target_id uuid, target_row_id uuid) LOOP
        SELECT * INTO source_row FROM public.timbrature WHERE id = item.source_id AND user_id = p_source;
        IF item.target_row_id IS NULL THEN
            INSERT INTO public.timbrature(user_id, data, data_uscita, ora_ingresso, ora_uscita, ingresso_at, uscita_at,
                pausa_inizio, pausa_fine, pausa_inizio_at, pausa_fine_at, pausa_minuti, calcolo_versione,
                tipo, stato, approved_by, approved_at, note)
            VALUES (item.target_id, source_row.data, source_row.data_uscita, source_row.ora_ingresso, source_row.ora_uscita,
                source_row.ingresso_at, source_row.uscita_at, source_row.pausa_inizio, source_row.pausa_fine,
                source_row.pausa_inizio_at, source_row.pausa_fine_at, source_row.pausa_minuti, 2,
                source_row.tipo, 'approved', actor, now(), '[ALLINEAMENTO MENSILE ADMIN] ' || trim(p_reason))
            RETURNING * INTO target_after;
            created_count := created_count + 1;
            INSERT INTO public.attendance_alignment_audit(actor_id, source_id, target_id, day, reason, before_rows, before_history, after_rows)
            VALUES (actor, p_source, item.target_id, source_row.data, trim(p_reason), '[]', '[]', jsonb_build_array(to_jsonb(target_after)));
        ELSE
            SELECT * INTO target_before FROM public.timbrature WHERE id = item.target_row_id;
            UPDATE public.timbrature SET data = source_row.data, data_uscita = source_row.data_uscita,
                ora_ingresso = source_row.ora_ingresso, ora_uscita = source_row.ora_uscita,
                ingresso_at = source_row.ingresso_at, uscita_at = source_row.uscita_at,
                pausa_inizio = source_row.pausa_inizio, pausa_fine = source_row.pausa_fine,
                pausa_inizio_at = source_row.pausa_inizio_at, pausa_fine_at = source_row.pausa_fine_at,
                pausa_minuti = source_row.pausa_minuti, updated_at = clock_timestamp()
            WHERE id = item.target_row_id RETURNING * INTO target_after;
            INSERT INTO public.timbrature_modifiche(timbratura_id, campo_modificato, valore_vecchio, valore_nuovo, motivo, modificato_da)
            VALUES (item.target_row_id, 'allineamento_mensile', to_jsonb(target_before)::text, to_jsonb(target_after)::text, trim(p_reason), actor);
            INSERT INTO public.attendance_alignment_audit(actor_id, source_id, target_id, day, reason, before_rows, before_history, after_rows)
            VALUES (actor, p_source, item.target_id, source_row.data, trim(p_reason), jsonb_build_array(to_jsonb(target_before)), '[]', jsonb_build_array(to_jsonb(target_after)));
            updated_count := updated_count + 1;
        END IF;
    END LOOP;
    IF created_count = 0 AND updated_count = 0 THEN
        RAISE EXCEPTION 'Nessuna modifica da salvare.' USING ERRCODE = '22023';
    END IF;
    RETURN jsonb_build_object('created', created_count, 'updated', updated_count);
END;
$$;
REVOKE ALL ON FUNCTION public.align_attendance_month(uuid, date, text, uuid[], jsonb, date[], jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.align_attendance_month(uuid, date, text, uuid[], jsonb, date[], jsonb, jsonb) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
