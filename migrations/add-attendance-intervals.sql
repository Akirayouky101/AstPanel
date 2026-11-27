-- Apply before deploying the web, Android and iOS clients.
-- Closed historical records keep their stored hours and break deductions.
BEGIN;

DROP TRIGGER IF EXISTS trigger_calculate_ore ON public.timbrature;
DROP TRIGGER IF EXISTS trigger_ore_lavorate ON public.timbrature;
DROP TRIGGER IF EXISTS trigger_attendance_interval ON public.timbrature;

ALTER TABLE public.timbrature
    ADD COLUMN IF NOT EXISTS ingresso_at timestamptz,
    ADD COLUMN IF NOT EXISTS uscita_at timestamptz,
    ADD COLUMN IF NOT EXISTS data_uscita date,
    ADD COLUMN IF NOT EXISTS calcolo_versione integer NOT NULL DEFAULT 1;
ALTER TABLE public.timbrature ALTER COLUMN calcolo_versione SET DEFAULT 2;

-- Existing open intervals remain open, even when legacy data contains several.

-- Remove only a daily uniqueness constraint/index, if installed separately.
DO $$
DECLARE item record;
BEGIN
    FOR item IN
        SELECT c.conname FROM pg_constraint c
        WHERE c.conrelid = 'public.timbrature'::regclass AND c.contype = 'u'
          AND (SELECT array_agg(a.attname::text ORDER BY a.attname)
               FROM unnest(c.conkey) k JOIN pg_attribute a
                 ON a.attrelid = c.conrelid AND a.attnum = k) = ARRAY['data', 'user_id']
    LOOP
        EXECUTE format('ALTER TABLE public.timbrature DROP CONSTRAINT %I', item.conname);
    END LOOP;
    FOR item IN
        SELECT i.indexrelid::regclass AS name FROM pg_index i
        WHERE i.indrelid = 'public.timbrature'::regclass AND i.indisunique
          AND i.indpred IS NULL AND i.indexprs IS NULL AND i.indnkeyatts = 2
          AND (SELECT array_agg(a.attname::text ORDER BY a.attname)
               FROM unnest(i.indkey::smallint[]) k JOIN pg_attribute a
                 ON a.attrelid = i.indrelid AND a.attnum = k) = ARRAY['data', 'user_id']
    LOOP
        EXECUTE format('DROP INDEX %s', item.name);
    END LOOP;
END;
$$;

DROP INDEX IF EXISTS public.timbrature_one_open_shift;
CREATE UNIQUE INDEX timbrature_one_open_shift
    ON public.timbrature(user_id)
    WHERE ora_ingresso IS NOT NULL AND ora_uscita IS NULL AND stato <> 'rejected'
        AND calcolo_versione = 2;
CREATE INDEX IF NOT EXISTS timbrature_exit_date ON public.timbrature(data_uscita);

UPDATE public.timbrature
SET ingresso_at = COALESCE(ingresso_at, (data + ora_ingresso) AT TIME ZONE 'Europe/Rome')
WHERE ora_ingresso IS NOT NULL AND ora_uscita IS NULL;

CREATE OR REPLACE FUNCTION public.calculate_attendance_interval()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
    entry_changed boolean := TG_OP = 'INSERT';
    exit_changed boolean := TG_OP = 'INSERT';
    break_minutes integer := 0;
BEGIN
    -- Serialize new openings per employee, including checks against legacy intervals.
    IF NEW.ora_uscita IS NULL AND NEW.uscita_at IS NULL
       AND (NEW.ora_ingresso IS NOT NULL OR NEW.ingresso_at IS NOT NULL)
       AND NEW.stato <> 'rejected' THEN
        PERFORM pg_advisory_xact_lock(hashtextextended(NEW.user_id::text, 0));
        IF TG_OP = 'INSERT' THEN
            IF EXISTS (SELECT 1 FROM public.timbrature t
                WHERE t.user_id = NEW.user_id AND t.ora_ingresso IS NOT NULL
                    AND t.ora_uscita IS NULL AND t.stato <> 'rejected') THEN
                RAISE EXCEPTION 'Esiste gia un turno aperto: timbra prima la sua uscita.'
                    USING ERRCODE = '23505';
            END IF;
        ELSIF OLD.ora_uscita IS NOT NULL OR OLD.uscita_at IS NOT NULL
           OR OLD.ora_ingresso IS NULL OR OLD.stato = 'rejected'
           OR OLD.user_id IS DISTINCT FROM NEW.user_id THEN
            IF EXISTS (SELECT 1 FROM public.timbrature t
                WHERE t.user_id = NEW.user_id AND t.id <> NEW.id
                    AND t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL
                    AND t.stato <> 'rejected') THEN
                RAISE EXCEPTION 'Esiste gia un turno aperto: timbra prima la sua uscita.'
                    USING ERRCODE = '23505';
            END IF;
        END IF;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        entry_changed := ROW(NEW.data, NEW.ora_ingresso, NEW.ingresso_at)
            IS DISTINCT FROM ROW(OLD.data, OLD.ora_ingresso, OLD.ingresso_at);
        exit_changed := ROW(NEW.ora_uscita, NEW.data_uscita, NEW.uscita_at)
            IS DISTINCT FROM ROW(OLD.ora_uscita, OLD.data_uscita, OLD.uscita_at);
        IF NOT entry_changed AND NOT exit_changed
           AND ROW(NEW.pausa_inizio, NEW.pausa_fine, NEW.pausa_minuti)
               IS NOT DISTINCT FROM ROW(OLD.pausa_inizio, OLD.pausa_fine, OLD.pausa_minuti) THEN
            NEW.ore_lavorate := OLD.ore_lavorate;
            NEW.updated_at := now();
            RETURN NEW;
        END IF;
    END IF;

    IF NEW.ora_ingresso IS NULL AND NEW.ingresso_at IS NULL THEN
        IF NEW.ora_uscita IS NOT NULL OR NEW.uscita_at IS NOT NULL THEN
            RAISE EXCEPTION 'Non e possibile registrare una uscita senza ingresso.';
        END IF;
        RETURN NEW; -- Leave-only records do not represent a work interval.
    END IF;

    IF NEW.ingresso_at IS NULL OR
       (TG_OP = 'UPDATE' AND entry_changed AND NEW.ingresso_at IS NOT DISTINCT FROM OLD.ingresso_at) THEN
        NEW.ingresso_at := (NEW.data + NEW.ora_ingresso) AT TIME ZONE 'Europe/Rome';
    END IF;
    NEW.data := (NEW.ingresso_at AT TIME ZONE 'Europe/Rome')::date;
    NEW.ora_ingresso := (NEW.ingresso_at AT TIME ZONE 'Europe/Rome')::time;

    IF TG_OP = 'UPDATE' AND NEW.ora_uscita IS NULL AND OLD.ora_uscita IS NOT NULL
       AND NEW.uscita_at IS NOT DISTINCT FROM OLD.uscita_at THEN
        NEW.uscita_at := NULL;
        NEW.data_uscita := NULL;
    ELSIF NEW.ora_uscita IS NOT NULL AND
          (NEW.uscita_at IS NULL OR
           (TG_OP = 'UPDATE' AND exit_changed AND NEW.uscita_at IS NOT DISTINCT FROM OLD.uscita_at)) THEN
        -- Compatibility for manual TIME-based entry: an earlier exit is next day.
        NEW.data_uscita := COALESCE(NEW.data_uscita,
            NEW.data + CASE WHEN NEW.ora_uscita < NEW.ora_ingresso THEN 1 ELSE 0 END);
        NEW.uscita_at := (NEW.data_uscita + NEW.ora_uscita) AT TIME ZONE 'Europe/Rome';
    END IF;

    IF NEW.calcolo_versione = 2 THEN
        IF NEW.pausa_inizio IS NOT NULL OR NEW.pausa_fine IS NOT NULL THEN
            RAISE EXCEPTION 'Per la pausa timbra uscita e poi un nuovo ingresso.';
        END IF;
        NEW.pausa_minuti := 0;
    ELSE
        -- Only explicitly recorded breaks on legacy intervals, never a user default.
        break_minutes := COALESCE(NEW.pausa_minuti, 0);
        IF TG_OP = 'UPDATE' AND OLD.ora_uscita IS NULL
           AND (NEW.pausa_inizio IS NULL OR NEW.pausa_fine IS NULL) THEN
            break_minutes := 0;
        END IF;
        IF NEW.pausa_inizio IS NOT NULL AND NEW.pausa_fine IS NOT NULL THEN
            break_minutes := round(extract(epoch FROM
                (NEW.pausa_fine - NEW.pausa_inizio +
                 CASE WHEN NEW.pausa_fine < NEW.pausa_inizio THEN interval '1 day' ELSE interval '0' END)
            ) / 60);
            NEW.pausa_minuti := break_minutes;
        END IF;
    END IF;

    IF NEW.uscita_at IS NOT NULL THEN
        IF NEW.uscita_at <= NEW.ingresso_at THEN
            RAISE EXCEPTION 'La data e ora di uscita devono essere successive all ingresso.';
        END IF;
        NEW.data_uscita := (NEW.uscita_at AT TIME ZONE 'Europe/Rome')::date;
        NEW.ora_uscita := (NEW.uscita_at AT TIME ZONE 'Europe/Rome')::time;
        NEW.ore_lavorate := round(greatest(0,
            extract(epoch FROM (NEW.uscita_at - NEW.ingresso_at)) / 3600 - break_minutes / 60.0), 2);
    ELSE
        NEW.ora_uscita := NULL;
        NEW.data_uscita := NULL;
        NEW.ore_lavorate := NULL;
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_attendance_interval ON public.timbrature;
CREATE TRIGGER trigger_attendance_interval BEFORE INSERT OR UPDATE ON public.timbrature
    FOR EACH ROW EXECUTE FUNCTION public.calculate_attendance_interval();

-- Security invoker preserves the underlying table's existing RLS.
-- Legacy records occupy exactly their original day; new intervals use real elapsed seconds.
CREATE OR REPLACE VIEW public.timbrature_giornaliere WITH (security_invoker = true) AS
SELECT t.*, d.giorno::date AS giorno,
    CASE WHEN t.calcolo_versione = 2 AND t.uscita_at IS NOT NULL THEN
        extract(epoch FROM (
            least(t.uscita_at, (d.giorno::date + 1)::timestamp AT TIME ZONE 'Europe/Rome') -
            greatest(t.ingresso_at, d.giorno::date::timestamp AT TIME ZONE 'Europe/Rome')
        )) / 3600
    ELSE t.ore_lavorate END AS ore_giornaliere,
    CASE WHEN u.id IS NOT NULL THEN jsonb_build_object(
        'id', u.id, 'nome', u.nome, 'cognome', u.cognome,
        'ruolo', u.ruolo, 'email', u.email, 'costo_orario', u.costo_orario
    ) END AS "user"
FROM public.timbrature t
LEFT JOIN public.users u ON u.id = t.user_id
CROSS JOIN LATERAL generate_series(
    t.data::timestamp,
    CASE WHEN t.calcolo_versione = 2 AND t.uscita_at IS NOT NULL
        THEN ((t.uscita_at - interval '1 microsecond') AT TIME ZONE 'Europe/Rome')::date
        ELSE t.data END::timestamp,
    interval '1 day'
) AS d(giorno);
GRANT SELECT ON public.timbrature_giornaliere TO authenticated;

CREATE OR REPLACE FUNCTION public.get_email_report_data(p_anno integer, p_mese integer)
RETURNS TABLE (
    dipendente_nome text, dipendente_cognome text, dipendente_ruolo varchar(50),
    costo_orario decimal(10,2), totale_ore decimal(10,2),
    totale_costo decimal(10,2), giorni_lavorati integer
) LANGUAGE sql SECURITY INVOKER SET search_path = public AS $$
    SELECT u.nome::text, u.cognome::text, u.ruolo::varchar(50),
        COALESCE(u.costo_orario, 0)::decimal(10,2),
        COALESCE(sum(t.ore_giornaliere), 0)::decimal(10,2),
        COALESCE(sum(t.ore_giornaliere * COALESCE(u.costo_orario, 0)), 0)::decimal(10,2),
        count(DISTINCT t.giorno)::integer
    FROM users u JOIN timbrature_giornaliere t ON t.user_id = u.id
        AND t.giorno >= make_date(p_anno, p_mese, 1)
        AND t.giorno < (make_date(p_anno, p_mese, 1) + interval '1 month')::date
        AND t.stato = 'approved'
    WHERE u.ruolo NOT IN ('Titolare', 'Amministratore')
    GROUP BY u.id, u.nome, u.cognome, u.ruolo, u.costo_orario
    HAVING sum(t.ore_giornaliere) > 0
    ORDER BY u.cognome, u.nome;
$$;

NOTIFY pgrst, 'reload schema';
-- Optional unified push subsystem: no scheduled entry or fixed lunch.
DO $migration$
BEGIN
    IF to_regprocedure('public.clock_push_plan(uuid,timestamp with time zone)') IS NOT NULL THEN
        EXECUTE $definition$
        CREATE OR REPLACE FUNCTION public.clock_push_plan(employee uuid, at_time timestamptz DEFAULT now())
        RETURNS TABLE(stage text, due_at timestamptz, day date)
        LANGUAGE plpgsql STABLE SET search_path = public AS $body$
        DECLARE workday date := (at_time AT TIME ZONE 'Europe/Rome')::date;
        BEGIN
            IF EXISTS (SELECT 1 FROM clock_push_days d
                WHERE d.user_id = employee AND d.day = workday AND d.muted) THEN RETURN; END IF;
            RETURN QUERY
            SELECT 'end_day'::text,
                COALESCE(t.ingresso_at, (t.data + t.ora_ingresso) AT TIME ZONE 'Europe/Rome') + interval '8 hours',
                workday
            FROM timbrature t JOIN users u ON u.id = t.user_id
            WHERE t.user_id = employee AND lower(u.stato) = 'attivo'
                AND t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL AND t.stato <> 'rejected'
                AND NOT (t.pausa_inizio IS NOT NULL AND t.pausa_fine IS NULL)
            ORDER BY t.data DESC, t.ora_ingresso DESC, t.id
            LIMIT 1;
        END;
        $body$;
        $definition$;
    END IF;
END;
$migration$;
COMMIT;
