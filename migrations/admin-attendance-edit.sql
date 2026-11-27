-- Apply after admin-app-access-by-grant.sql, add-manual-attendance-breaks.sql
-- and create-timbrature-modifiche.sql, before deploying the admin API/client.
BEGIN;

CREATE OR REPLACE FUNCTION public.admin_edit_attendance(
    p_id uuid, p_expected_updated_at timestamptz, p_actor uuid, p_reason text, p_values jsonb
)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE
    before_row public.timbrature%ROWTYPE;
    desired public.timbrature%ROWTYPE;
    after_row public.timbrature%ROWTYPE;
    key text;
    changed boolean := false;
    allowed text[] := ARRAY['data', 'data_uscita', 'ora_ingresso', 'ora_uscita',
        'ingresso_at', 'uscita_at', 'pausa_inizio', 'pausa_fine', 'pausa_inizio_at',
        'pausa_fine_at', 'pausa_minuti', 'tipo', 'note'];
BEGIN
    PERFORM 1 FROM public.users u JOIN public.admin_app_access a ON a.user_id = u.id
    WHERE u.id = p_actor AND lower(u.stato) = 'attivo'
        AND lower(u.ruolo) IN ('titolare', 'tecnico', 'segreteria')
        AND NOT COALESCE(u.first_login, false) AND a.enabled = true
    FOR SHARE OF u, a;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Accesso agli orari non consentito.' USING ERRCODE = '42501';
    END IF;
    IF p_reason IS NULL OR length(trim(p_reason)) = 0 OR length(p_reason) > 500
       OR p_values IS NULL OR jsonb_typeof(p_values) <> 'object'
       OR EXISTS (SELECT 1 FROM jsonb_object_keys(p_values) k WHERE NOT (k = ANY(allowed))) THEN
        RAISE EXCEPTION 'Dati della modifica non validi.' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO before_row FROM public.timbrature WHERE id = p_id FOR UPDATE;
    IF NOT FOUND OR before_row.updated_at IS DISTINCT FROM p_expected_updated_at THEN
        RAISE EXCEPTION 'La timbratura e stata modificata o eliminata. Aggiornare e riprovare.'
            USING ERRCODE = '40001';
    END IF;
    desired := jsonb_populate_record(before_row, p_values);
    FOREACH key IN ARRAY allowed LOOP
        IF to_jsonb(before_row)->key IS DISTINCT FROM to_jsonb(desired)->key THEN changed := true; END IF;
    END LOOP;
    IF NOT changed THEN
        RAISE EXCEPTION 'Nessuna modifica da salvare.' USING ERRCODE = '22023';
    END IF;
    UPDATE public.timbrature SET
        data = desired.data, data_uscita = desired.data_uscita,
        ora_ingresso = desired.ora_ingresso, ora_uscita = desired.ora_uscita,
        ingresso_at = desired.ingresso_at, uscita_at = desired.uscita_at,
        pausa_inizio = desired.pausa_inizio, pausa_fine = desired.pausa_fine,
        pausa_inizio_at = desired.pausa_inizio_at, pausa_fine_at = desired.pausa_fine_at,
        pausa_minuti = desired.pausa_minuti, tipo = desired.tipo, note = desired.note,
        updated_at = clock_timestamp()
    WHERE id = p_id RETURNING * INTO after_row;

    FOREACH key IN ARRAY allowed LOOP
        IF to_jsonb(before_row)->key IS DISTINCT FROM to_jsonb(after_row)->key THEN
            INSERT INTO public.timbrature_modifiche
                (timbratura_id, campo_modificato, valore_vecchio, valore_nuovo, motivo, modificato_da)
            VALUES (p_id, key, to_jsonb(before_row)->>key, to_jsonb(after_row)->>key, trim(p_reason), p_actor);
        END IF;
    END LOOP;
    RETURN to_jsonb(after_row);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_edit_attendance(uuid, timestamptz, uuid, text, jsonb)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_edit_attendance(uuid, timestamptz, uuid, text, jsonb)
    TO service_role;
COMMIT;
