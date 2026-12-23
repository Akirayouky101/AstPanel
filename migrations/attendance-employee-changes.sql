-- NOT FOR DEPLOYMENT: this earlier acknowledgement-only implementation applies
-- changes immediately. Replace it with the employee-approval workflow before release.
BEGIN;

CREATE TABLE IF NOT EXISTS public.attendance_employee_changes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    employee_id uuid NOT NULL REFERENCES public.users(id),
    day date NOT NULL,
    kind text NOT NULL CHECK (kind IN ('edit', 'alignment')),
    source_record uuid NOT NULL,
    source_name text,
    reason text NOT NULL,
    before_values jsonb NOT NULL,
    after_values jsonb NOT NULL,
    created_at timestamptz DEFAULT now(),
    acknowledged_at timestamptz,
    UNIQUE (kind, source_record)
);

CREATE INDEX IF NOT EXISTS attendance_employee_changes_employee_day
    ON public.attendance_employee_changes(employee_id, day DESC, created_at DESC);
CREATE INDEX IF NOT EXISTS attendance_employee_changes_unread
    ON public.attendance_employee_changes(employee_id, created_at)
    WHERE acknowledged_at IS NULL;

ALTER TABLE public.attendance_employee_changes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.attendance_employee_changes FROM PUBLIC, anon, authenticated;
DROP POLICY IF EXISTS attendance_employee_changes_own ON public.attendance_employee_changes;
CREATE POLICY attendance_employee_changes_own ON public.attendance_employee_changes
    FOR SELECT TO authenticated USING (
        EXISTS (SELECT 1 FROM public.users u WHERE u.id = employee_id AND u.auth_id = auth.uid()
            AND lower(u.stato) = 'attivo')
    );
GRANT SELECT ON public.attendance_employee_changes TO authenticated;
GRANT INSERT ON public.attendance_employee_changes TO service_role;

CREATE OR REPLACE FUNCTION public.attendance_change_shift_values(rows jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'data', item->'data', 'data_uscita', item->'data_uscita',
        'ora_ingresso', item->'ora_ingresso', 'ora_uscita', item->'ora_uscita',
        'pausa_inizio', item->'pausa_inizio', 'pausa_fine', item->'pausa_fine',
        'pausa_minuti', item->'pausa_minuti'
    ) ORDER BY item->>'data', item->>'ora_ingresso'), '[]'::jsonb)
    FROM jsonb_array_elements(rows) item;
$$;

CREATE OR REPLACE FUNCTION public.attendance_change_from_alignment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF public.attendance_change_shift_values(NEW.before_rows)
        IS NOT DISTINCT FROM public.attendance_change_shift_values(NEW.after_rows) THEN
        RETURN NEW;
    END IF;
    INSERT INTO public.attendance_employee_changes
        (employee_id, day, kind, source_record, source_name, reason, before_values, after_values, created_at)
    SELECT NEW.target_id, NEW.day, 'alignment', NEW.id,
        CASE WHEN NEW.source_id = NEW.target_id THEN NULL ELSE trim(concat_ws(' ', u.nome, u.cognome)) END, NEW.reason,
        public.attendance_change_shift_values(NEW.before_rows),
        public.attendance_change_shift_values(NEW.after_rows), NEW.created_at
    FROM public.users u WHERE u.id = NEW.source_id;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS attendance_employee_alignment ON public.attendance_alignment_audit;
CREATE TRIGGER attendance_employee_alignment AFTER INSERT ON public.attendance_alignment_audit
    FOR EACH ROW EXECUTE FUNCTION public.attendance_change_from_alignment();

DROP TRIGGER IF EXISTS attendance_employee_edit ON public.timbrature_modifiche;

-- Existing records are visible in history but never create retroactive alerts.
INSERT INTO public.attendance_employee_changes
    (employee_id, day, kind, source_record, reason, before_values, after_values, created_at, acknowledged_at)
SELECT t.user_id, t.data, 'edit', h.id, h.motivo,
    jsonb_build_object(h.campo_modificato, h.valore_vecchio),
    jsonb_build_object(h.campo_modificato, h.valore_nuovo), h.created_at, now()
FROM public.timbrature_modifiche h JOIN public.timbrature t ON t.id = h.timbratura_id
WHERE h.campo_modificato IN ('data', 'data_uscita', 'ora_ingresso', 'ora_uscita',
    'pausa_inizio', 'pausa_fine', 'pausa_minuti')
ON CONFLICT (kind, source_record) DO NOTHING;

INSERT INTO public.attendance_employee_changes
    (employee_id, day, kind, source_record, reason, before_values, after_values, created_at, acknowledged_at)
SELECT a.target_id, (old_row->>'data')::date, 'edit', (history->>'id')::uuid, history->>'motivo',
    jsonb_build_object(history->>'campo_modificato', history->'valore_vecchio'),
    jsonb_build_object(history->>'campo_modificato', history->'valore_nuovo'),
    (history->>'created_at')::timestamptz, now()
FROM public.attendance_alignment_audit a
CROSS JOIN LATERAL jsonb_array_elements(a.before_history) history
JOIN LATERAL jsonb_array_elements(a.before_rows) old_row
    ON old_row->>'id' = history->>'timbratura_id'
WHERE history->>'campo_modificato' IN ('data', 'data_uscita', 'ora_ingresso', 'ora_uscita',
    'pausa_inizio', 'pausa_fine', 'pausa_minuti')
ON CONFLICT (kind, source_record) DO NOTHING;

INSERT INTO public.attendance_employee_changes
    (employee_id, day, kind, source_record, source_name, reason, before_values, after_values, created_at, acknowledged_at)
SELECT a.target_id, a.day, 'alignment', a.id,
    CASE WHEN a.source_id = a.target_id THEN NULL ELSE trim(concat_ws(' ', u.nome, u.cognome)) END, a.reason,
    public.attendance_change_shift_values(a.before_rows), public.attendance_change_shift_values(a.after_rows),
    a.created_at, now()
FROM public.attendance_alignment_audit a JOIN public.users u ON u.id = a.source_id
WHERE public.attendance_change_shift_values(a.before_rows)
    IS DISTINCT FROM public.attendance_change_shift_values(a.after_rows)
ON CONFLICT (kind, source_record) DO NOTHING;

CREATE OR REPLACE FUNCTION public.acknowledge_attendance_changes(change_ids uuid[])
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE affected integer;
BEGIN
    IF change_ids IS NULL OR cardinality(change_ids) > 1000 OR array_position(change_ids, NULL) IS NOT NULL THEN
        RAISE EXCEPTION 'Elenco modifiche non valido.' USING ERRCODE = '22023';
    END IF;
    UPDATE public.attendance_employee_changes c SET acknowledged_at = now()
    WHERE c.id = ANY(change_ids) AND c.acknowledged_at IS NULL AND EXISTS (
        SELECT 1 FROM public.users u WHERE u.id = c.employee_id AND u.auth_id = auth.uid()
            AND lower(u.stato) = 'attivo'
    );
    GET DIAGNOSTICS affected = ROW_COUNT;
    RETURN affected;
END;
$$;
REVOKE ALL ON FUNCTION public.acknowledge_attendance_changes(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.acknowledge_attendance_changes(uuid[]) TO authenticated;

CREATE OR REPLACE FUNCTION public.record_attendance_edit(
    before_row public.timbrature, after_row public.timbrature, actor uuid, reason text
)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS $$
DECLARE
    key text;
    history_id uuid;
    allowed text[] := ARRAY['data', 'data_uscita', 'ora_ingresso', 'ora_uscita',
        'ingresso_at', 'uscita_at', 'pausa_inizio', 'pausa_fine', 'pausa_inizio_at',
        'pausa_fine_at', 'pausa_minuti', 'tipo', 'note'];
BEGIN
    FOREACH key IN ARRAY allowed LOOP
        IF to_jsonb(before_row)->key IS DISTINCT FROM to_jsonb(after_row)->key THEN
            INSERT INTO public.timbrature_modifiche
                (timbratura_id, campo_modificato, valore_vecchio, valore_nuovo, motivo, modificato_da)
            VALUES (after_row.id, key, to_jsonb(before_row)->>key, to_jsonb(after_row)->>key, trim(reason), actor)
            RETURNING id INTO history_id;
            IF key IN ('data', 'data_uscita', 'ora_ingresso', 'ora_uscita',
                'pausa_inizio', 'pausa_fine', 'pausa_minuti') THEN
                INSERT INTO public.attendance_employee_changes
                    (employee_id, day, kind, source_record, reason, before_values, after_values)
                VALUES (after_row.user_id, after_row.data, 'edit', history_id, trim(reason),
                    jsonb_build_object(key, to_jsonb(before_row)->key),
                    jsonb_build_object(key, to_jsonb(after_row)->key));
            END IF;
        END IF;
    END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION public.record_attendance_edit(public.timbrature, public.timbrature, uuid, text)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_attendance_edit(public.timbrature, public.timbrature, uuid, text)
    TO service_role;

CREATE OR REPLACE FUNCTION public.web_edit_attendance(
    p_id uuid, p_expected_updated_at timestamptz, p_reason text, p_values jsonb
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid;
    before_row public.timbrature%ROWTYPE;
    desired public.timbrature%ROWTYPE;
    after_row public.timbrature%ROWTYPE;
    key text;
    changed boolean := false;
    allowed text[] := ARRAY['data', 'data_uscita', 'ora_ingresso', 'ora_uscita',
        'ingresso_at', 'uscita_at', 'pausa_inizio', 'pausa_fine', 'pausa_inizio_at',
        'pausa_fine_at', 'pausa_minuti', 'tipo', 'note'];
BEGIN
    SELECT id INTO actor FROM public.users WHERE auth_id = auth.uid()
        AND lower(stato) = 'attivo' AND lower(ruolo) IN ('titolare', 'tecnico', 'segreteria')
        AND NOT COALESCE(first_login, false);
    IF actor IS NULL THEN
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
    IF NOT changed THEN RAISE EXCEPTION 'Nessuna modifica da salvare.' USING ERRCODE = '22023'; END IF;
    UPDATE public.timbrature SET
        data = desired.data, data_uscita = desired.data_uscita,
        ora_ingresso = desired.ora_ingresso, ora_uscita = desired.ora_uscita,
        ingresso_at = desired.ingresso_at, uscita_at = desired.uscita_at,
        pausa_inizio = desired.pausa_inizio, pausa_fine = desired.pausa_fine,
        pausa_inizio_at = desired.pausa_inizio_at, pausa_fine_at = desired.pausa_fine_at,
        pausa_minuti = desired.pausa_minuti, tipo = desired.tipo, note = desired.note,
        updated_at = clock_timestamp()
    WHERE id = p_id RETURNING * INTO after_row;
    PERFORM public.record_attendance_edit(before_row, after_row, actor, p_reason);
    RETURN to_jsonb(after_row);
END;
$$;
REVOKE ALL ON FUNCTION public.web_edit_attendance(uuid, timestamptz, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.web_edit_attendance(uuid, timestamptz, text, jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_edit_attendance(
    p_id uuid, p_expected_updated_at timestamptz, p_actor uuid, p_reason text, p_values jsonb
)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS $$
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
    IF NOT FOUND THEN RAISE EXCEPTION 'Accesso agli orari non consentito.' USING ERRCODE = '42501'; END IF;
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
    IF NOT changed THEN RAISE EXCEPTION 'Nessuna modifica da salvare.' USING ERRCODE = '22023'; END IF;
    UPDATE public.timbrature SET
        data = desired.data, data_uscita = desired.data_uscita,
        ora_ingresso = desired.ora_ingresso, ora_uscita = desired.ora_uscita,
        ingresso_at = desired.ingresso_at, uscita_at = desired.uscita_at,
        pausa_inizio = desired.pausa_inizio, pausa_fine = desired.pausa_fine,
        pausa_inizio_at = desired.pausa_inizio_at, pausa_fine_at = desired.pausa_fine_at,
        pausa_minuti = desired.pausa_minuti, tipo = desired.tipo, note = desired.note,
        updated_at = clock_timestamp()
    WHERE id = p_id RETURNING * INTO after_row;
    PERFORM public.record_attendance_edit(before_row, after_row, p_actor, p_reason);
    RETURN to_jsonb(after_row);
END;
$$;
REVOKE ALL ON FUNCTION public.admin_edit_attendance(uuid, timestamptz, uuid, text, jsonb)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_edit_attendance(uuid, timestamptz, uuid, text, jsonb) TO service_role;
NOTIFY pgrst, 'reload schema';
COMMIT;
