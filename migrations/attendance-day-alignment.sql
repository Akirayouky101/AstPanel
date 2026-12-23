-- NOT FOR DEPLOYMENT on its own: this legacy function applies changes immediately.
-- The staged consent migration must revoke its execution before release.
-- Apply after add-manual-attendance-breaks.sql and create-timbrature-modifiche.sql.
-- The comparison UI remains read-only
-- until this migration is deliberately applied to the target database.
BEGIN;

CREATE TABLE IF NOT EXISTS public.attendance_alignment_audit (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_id uuid NOT NULL REFERENCES public.users(id),
    source_id uuid NOT NULL REFERENCES public.users(id),
    target_id uuid NOT NULL REFERENCES public.users(id),
    day date NOT NULL,
    reason text NOT NULL,
    before_rows jsonb NOT NULL,
    before_history jsonb NOT NULL,
    after_rows jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.attendance_alignment_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.attendance_alignment_audit FROM PUBLIC, anon, authenticated;
DROP POLICY IF EXISTS attendance_alignment_audit_admin ON public.attendance_alignment_audit;
CREATE POLICY attendance_alignment_audit_admin ON public.attendance_alignment_audit FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid()
    AND lower(u.stato) = 'attivo' AND lower(u.ruolo) IN ('titolare', 'tecnico', 'segreteria')
    AND NOT COALESCE(u.first_login, false)));
GRANT SELECT ON public.attendance_alignment_audit TO authenticated;

CREATE OR REPLACE FUNCTION public.align_attendance_day(
    p_source uuid, p_target uuid, p_day date, p_reason text,
    p_source_snapshot jsonb, p_target_snapshot jsonb
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid;
    source_ids uuid[];
    target_ids uuid[];
    before_rows jsonb;
    before_history jsonb;
    after_rows jsonb;
BEGIN
    SELECT id INTO actor FROM public.users
    WHERE auth_id = auth.uid() AND lower(stato) = 'attivo'
        AND lower(ruolo) IN ('titolare', 'tecnico', 'segreteria')
        AND NOT COALESCE(first_login, false);
    IF actor IS NULL THEN
        RAISE EXCEPTION 'Accesso agli orari non consentito.' USING ERRCODE = '42501';
    END IF;
    IF p_source IS NULL OR p_target IS NULL OR p_source = p_target OR p_day IS NULL
       OR p_reason IS NULL OR length(trim(p_reason)) = 0 OR length(p_reason) > 500
       OR jsonb_typeof(p_source_snapshot) IS DISTINCT FROM 'array'
       OR jsonb_typeof(p_target_snapshot) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Dati di allineamento non validi.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.users WHERE id = p_source)
       OR NOT EXISTS (SELECT 1 FROM public.users WHERE id = p_target) THEN
        RAISE EXCEPTION 'Dipendente non disponibile.' USING ERRCODE = '22023';
    END IF;

    -- Include inserts and deletes, not just updates to rows already displayed.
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

    IF EXISTS (SELECT 1 FROM public.timbrature WHERE id = ANY(source_ids || target_ids)
        AND (stato IS DISTINCT FROM 'approved' OR calcolo_versione IS DISTINCT FROM 2
            OR ingresso_at IS NULL OR uscita_at IS NULL OR data_uscita IS NULL
            OR (pausa_inizio_at IS NULL AND COALESCE(pausa_minuti, 0) <> 0))) THEN
        RAISE EXCEPTION 'Sono presenti eventi, turni aperti, non approvati o storici: correggili manualmente.'
            USING ERRCODE = '22023';
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.timbrature source
        JOIN public.timbrature target ON target.user_id = p_target AND NOT (target.id = ANY(target_ids))
        WHERE source.id = ANY(source_ids) AND target.stato <> 'rejected'
          AND target.data <= source.data_uscita
          AND COALESCE(target.data_uscita, CASE WHEN target.ora_ingresso IS NOT NULL
              AND target.ora_uscita IS NULL THEN 'infinity'::date ELSE target.data END) >= source.data
          AND (target.ingresso_at IS NULL OR target.uscita_at IS NULL
            OR (target.ingresso_at < source.uscita_at AND target.uscita_at > source.ingresso_at))
    ) THEN
        RAISE EXCEPTION 'Un turno esterno alla giornata si sovrapporrebbe: correggilo manualmente.'
            USING ERRCODE = '22023';
    END IF;

    SELECT COALESCE(jsonb_agg(to_jsonb(t) ORDER BY t.id), '[]'::jsonb) INTO before_rows
        FROM public.timbrature t WHERE t.id = ANY(target_ids);
    SELECT COALESCE(jsonb_agg(to_jsonb(h) ORDER BY h.id), '[]'::jsonb) INTO before_history
        FROM public.timbrature_modifiche h WHERE h.timbratura_id = ANY(target_ids);
    DELETE FROM public.timbrature WHERE id = ANY(target_ids);
    WITH inserted AS (
        INSERT INTO public.timbrature (
            user_id, data, data_uscita, ora_ingresso, ora_uscita, ingresso_at, uscita_at,
            pausa_inizio, pausa_fine, pausa_inizio_at, pausa_fine_at, pausa_minuti,
            calcolo_versione, tipo, stato, approved_by, approved_at, note
        )
        SELECT p_target, data, data_uscita, ora_ingresso, ora_uscita, ingresso_at, uscita_at,
            pausa_inizio, pausa_fine, pausa_inizio_at, pausa_fine_at, pausa_minuti,
            calcolo_versione, tipo, 'approved', actor, now(),
            '[ALLINEAMENTO ADMIN] ' || trim(p_reason)
        FROM public.timbrature WHERE id = ANY(source_ids)
        RETURNING *
    )
    SELECT COALESCE(jsonb_agg(to_jsonb(inserted) ORDER BY id), '[]'::jsonb) INTO after_rows FROM inserted;
    INSERT INTO public.attendance_alignment_audit(actor_id, source_id, target_id, day, reason, before_rows, before_history, after_rows)
        VALUES (actor, p_source, p_target, p_day, trim(p_reason), before_rows, before_history, after_rows);
    RETURN jsonb_build_object('removed', jsonb_array_length(before_rows), 'created', jsonb_array_length(after_rows));
END;
$$;
REVOKE ALL ON FUNCTION public.align_attendance_day(uuid, uuid, date, text, jsonb, jsonb)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.align_attendance_day(uuid, uuid, date, text, jsonb, jsonb) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
