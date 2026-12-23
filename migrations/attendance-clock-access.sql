-- Staged migration: deploy only with the administrative proposal workflow.
-- Deploy only after every administrative path has been migrated and verified.
BEGIN;

ALTER TABLE public.timbrature ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.timbrature_modifiche ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.timbrature, public.timbrature_modifiche FROM PUBLIC, anon, authenticated;
REVOKE TRUNCATE ON public.timbrature, public.timbrature_modifiche FROM service_role;

DO $$
DECLARE table_name text; columns_sql text;
BEGIN
    FOREACH table_name IN ARRAY ARRAY['timbrature', 'timbrature_modifiche'] LOOP
        SELECT string_agg(format('%I', attname), ', ' ORDER BY attnum)
        INTO columns_sql FROM pg_attribute
        WHERE attrelid = format('public.%I', table_name)::regclass AND attnum > 0 AND NOT attisdropped;
        EXECUTE format('REVOKE SELECT (%1$s), INSERT (%1$s), UPDATE (%1$s), REFERENCES (%1$s) ON public.%2$I FROM PUBLIC, anon, authenticated',
            columns_sql, table_name);
    END LOOP;
END;
$$;

DROP POLICY IF EXISTS timbrature_select_policy ON public.timbrature;
DROP POLICY IF EXISTS timbrature_insert_policy ON public.timbrature;
DROP POLICY IF EXISTS timbrature_update_policy ON public.timbrature;
DROP POLICY IF EXISTS timbrature_delete_policy ON public.timbrature;
DROP POLICY IF EXISTS attendance_clock_read ON public.timbrature;
DROP POLICY IF EXISTS attendance_clock_insert ON public.timbrature;
DROP POLICY IF EXISTS attendance_clock_update ON public.timbrature;
DROP POLICY IF EXISTS attendance_clock_read_guard ON public.timbrature;
DROP POLICY IF EXISTS attendance_clock_insert_guard ON public.timbrature;
DROP POLICY IF EXISTS attendance_clock_update_guard ON public.timbrature;

CREATE POLICY attendance_clock_read ON public.timbrature FOR SELECT TO authenticated USING (
    EXISTS (SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
        AND (u.id = timbrature.user_id OR (lower(u.ruolo) IN ('titolare','tecnico','segreteria')
            AND NOT COALESCE(u.first_login, false))))
);
CREATE POLICY attendance_clock_read_guard ON public.timbrature AS RESTRICTIVE FOR SELECT TO authenticated USING (
    EXISTS (SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
        AND (u.id = timbrature.user_id OR (lower(u.ruolo) IN ('titolare','tecnico','segreteria')
            AND NOT COALESCE(u.first_login, false))))
);
CREATE POLICY attendance_clock_insert ON public.timbrature FOR INSERT TO authenticated WITH CHECK (
    EXISTS (SELECT 1 FROM public.users u WHERE u.id = timbrature.user_id AND u.auth_id = auth.uid()
        AND lower(u.stato) = 'attivo')
);
CREATE POLICY attendance_clock_insert_guard ON public.timbrature AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK (
    EXISTS (SELECT 1 FROM public.users u WHERE u.id = timbrature.user_id AND u.auth_id = auth.uid()
        AND lower(u.stato) = 'attivo')
);
CREATE POLICY attendance_clock_update ON public.timbrature FOR UPDATE TO authenticated
    USING (EXISTS (SELECT 1 FROM public.users u WHERE u.id = timbrature.user_id AND u.auth_id = auth.uid()
        AND lower(u.stato) = 'attivo'))
    WITH CHECK (EXISTS (SELECT 1 FROM public.users u WHERE u.id = timbrature.user_id AND u.auth_id = auth.uid()
        AND lower(u.stato) = 'attivo'));
CREATE POLICY attendance_clock_update_guard ON public.timbrature AS RESTRICTIVE FOR UPDATE TO authenticated
    USING (EXISTS (SELECT 1 FROM public.users u WHERE u.id = timbrature.user_id AND u.auth_id = auth.uid()
        AND lower(u.stato) = 'attivo'))
    WITH CHECK (EXISTS (SELECT 1 FROM public.users u WHERE u.id = timbrature.user_id AND u.auth_id = auth.uid()
        AND lower(u.stato) = 'attivo'));

GRANT SELECT ON public.timbrature TO authenticated;
GRANT INSERT (user_id, data, ora_ingresso, ora_uscita, ore_lavorate, ingresso_at,
    calcolo_versione, pausa_minuti, tipo, stato, posizione_gps)
    ON public.timbrature TO authenticated;
GRANT UPDATE (uscita_at, pausa_inizio_at, pausa_fine_at, posizione_gps_uscita,
    latitudine_uscita, longitudine_uscita, updated_at) ON public.timbrature TO authenticated;

CREATE OR REPLACE FUNCTION public.guard_employee_clock()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
    stamp timestamptz := clock_timestamp();
    action_count integer;
BEGIN
    IF current_user = 'service_role' THEN
        RAISE EXCEPTION 'Usa il flusso di consenso per le operazioni amministrative.' USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    IF current_user <> 'authenticated' THEN RETURN NEW; END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.tipo IS DISTINCT FROM 'normale' OR NEW.stato IS DISTINCT FROM 'approved'
            OR NEW.calcolo_versione IS DISTINCT FROM 2 OR COALESCE(NEW.pausa_minuti, 0) <> 0
            OR NEW.ora_uscita IS NOT NULL OR NEW.ore_lavorate IS NOT NULL THEN
            RAISE EXCEPTION 'Dati di timbratura non validi.' USING ERRCODE = '42501';
        END IF;
        NEW.ingresso_at := stamp;
        NEW.data := (stamp AT TIME ZONE 'Europe/Rome')::date;
        NEW.ora_ingresso := (stamp AT TIME ZONE 'Europe/Rome')::time;
        RETURN NEW;
    END IF;
    IF OLD.ora_ingresso IS NULL OR OLD.ora_uscita IS NOT NULL OR OLD.uscita_at IS NOT NULL
        OR OLD.stato NOT IN ('approved', 'pending') OR OLD.stato IS NULL THEN
        RAISE EXCEPTION 'Il turno non è più aperto.' USING ERRCODE = '42501';
    END IF;
    action_count := (NEW.uscita_at IS DISTINCT FROM OLD.uscita_at)::integer
        + (NEW.pausa_inizio_at IS DISTINCT FROM OLD.pausa_inizio_at)::integer
        + (NEW.pausa_fine_at IS DISTINCT FROM OLD.pausa_fine_at)::integer;
    IF action_count <> 1 THEN
        RAISE EXCEPTION 'Esegui una sola timbratura alla volta.' USING ERRCODE = '42501';
    END IF;
    IF NEW.uscita_at IS DISTINCT FROM OLD.uscita_at THEN
        IF NEW.uscita_at IS NULL OR ((OLD.pausa_inizio_at IS NOT NULL OR OLD.pausa_inizio IS NOT NULL)
            AND OLD.pausa_fine_at IS NULL AND OLD.pausa_fine IS NULL) THEN
            RAISE EXCEPTION 'Termina prima la pausa.' USING ERRCODE = '42501';
        END IF;
        NEW.uscita_at := stamp;
    ELSIF NEW.pausa_inizio_at IS DISTINCT FROM OLD.pausa_inizio_at THEN
        IF NEW.pausa_inizio_at IS NULL OR OLD.pausa_inizio_at IS NOT NULL OR OLD.pausa_inizio IS NOT NULL
            OR OLD.pausa_fine IS NOT NULL THEN
            RAISE EXCEPTION 'Inizio pausa non disponibile.' USING ERRCODE = '42501';
        END IF;
        NEW.pausa_inizio_at := stamp;
    ELSE
        IF NEW.pausa_fine_at IS NULL OR (OLD.pausa_inizio_at IS NULL AND OLD.pausa_inizio IS NULL)
            OR OLD.pausa_fine_at IS NOT NULL
            OR OLD.pausa_fine IS NOT NULL THEN
            RAISE EXCEPTION 'Fine pausa non disponibile.' USING ERRCODE = '42501';
        END IF;
        NEW.pausa_fine_at := stamp;
    END IF;
    IF NEW.uscita_at IS NOT DISTINCT FROM OLD.uscita_at AND
        ROW(NEW.posizione_gps_uscita, NEW.latitudine_uscita, NEW.longitudine_uscita)
        IS DISTINCT FROM ROW(OLD.posizione_gps_uscita, OLD.latitudine_uscita, OLD.longitudine_uscita) THEN
        RAISE EXCEPTION 'La posizione di uscita richiede una timbratura di uscita.' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS attendance_00_guard_employee_clock ON public.timbrature;
CREATE TRIGGER attendance_00_guard_employee_clock BEFORE INSERT OR UPDATE OR DELETE ON public.timbrature
    FOR EACH ROW EXECUTE FUNCTION public.guard_employee_clock();

CREATE OR REPLACE FUNCTION public.attendance_stamp_version()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
    NEW.updated_at := GREATEST(clock_timestamp(), COALESCE(OLD.updated_at + interval '1 microsecond', clock_timestamp()));
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS zz_attendance_stamp_version ON public.timbrature;
CREATE TRIGGER zz_attendance_stamp_version BEFORE UPDATE ON public.timbrature
    FOR EACH ROW EXECUTE FUNCTION public.attendance_stamp_version();

DROP POLICY IF EXISTS "Admin possono vedere tutte le modifiche" ON public.timbrature_modifiche;
DROP POLICY IF EXISTS "Dipendenti vedono modifiche proprie timbrature" ON public.timbrature_modifiche;
DROP POLICY IF EXISTS "Solo admin possono inserire modifiche" ON public.timbrature_modifiche;
DROP POLICY IF EXISTS attendance_history_read ON public.timbrature_modifiche;
DROP POLICY IF EXISTS attendance_history_read_guard ON public.timbrature_modifiche;
CREATE POLICY attendance_history_read ON public.timbrature_modifiche FOR SELECT TO authenticated USING (
    EXISTS (SELECT 1 FROM public.timbrature t WHERE t.id = timbrature_modifiche.timbratura_id)
);
CREATE POLICY attendance_history_read_guard ON public.timbrature_modifiche AS RESTRICTIVE FOR SELECT TO authenticated USING (
    EXISTS (SELECT 1 FROM public.timbrature t WHERE t.id = timbrature_modifiche.timbratura_id)
);
GRANT SELECT ON public.timbrature_modifiche TO authenticated;

CREATE OR REPLACE FUNCTION public.guard_attendance_history()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
    IF current_user = 'service_role' THEN
        RAISE EXCEPTION 'Lo storico delle timbrature viene aggiornato dal flusso di consenso.' USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS attendance_guard_history ON public.timbrature_modifiche;
CREATE TRIGGER attendance_guard_history BEFORE INSERT OR UPDATE OR DELETE ON public.timbrature_modifiche
    FOR EACH ROW EXECUTE FUNCTION public.guard_attendance_history();

ALTER FUNCTION public.get_timbratura_modifiche(uuid) SECURITY INVOKER;
ALTER FUNCTION public.get_timbratura_modifiche(uuid) SET search_path = public, pg_temp;
REVOKE EXECUTE ON FUNCTION public.get_timbratura_modifiche(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_timbratura_modifiche(uuid) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
