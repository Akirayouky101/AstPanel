-- Apply after add-attendance-intervals.sql, before updating the clients.
BEGIN;

ALTER TABLE public.timbrature
    ADD COLUMN IF NOT EXISTS pausa_inizio_at timestamptz,
    ADD COLUMN IF NOT EXISTS pausa_fine_at timestamptz;

CREATE OR REPLACE FUNCTION public.calculate_attendance_interval()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
    entry_changed boolean := TG_OP = 'INSERT';
    exit_changed boolean := TG_OP = 'INSERT';
    break_seconds numeric := 0;
BEGIN
    IF NEW.ora_uscita IS NULL AND NEW.uscita_at IS NULL
       AND (NEW.ora_ingresso IS NOT NULL OR NEW.ingresso_at IS NOT NULL)
       AND NEW.stato <> 'rejected' THEN
        PERFORM pg_advisory_xact_lock(hashtextextended(NEW.user_id::text, 0));
        IF EXISTS (SELECT 1 FROM public.timbrature t
            WHERE t.user_id = NEW.user_id AND t.id IS DISTINCT FROM NEW.id
                AND t.ora_ingresso IS NOT NULL AND t.ora_uscita IS NULL
                AND t.stato <> 'rejected'
                AND (TG_OP = 'INSERT' OR OLD.ora_uscita IS NOT NULL
                    OR OLD.uscita_at IS NOT NULL OR OLD.ora_ingresso IS NULL
                    OR OLD.stato = 'rejected' OR OLD.user_id IS DISTINCT FROM NEW.user_id)) THEN
            RAISE EXCEPTION 'Esiste gia un turno aperto: timbra prima la sua uscita.'
                USING ERRCODE = '23505';
        END IF;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        entry_changed := ROW(NEW.data, NEW.ora_ingresso, NEW.ingresso_at)
            IS DISTINCT FROM ROW(OLD.data, OLD.ora_ingresso, OLD.ingresso_at);
        exit_changed := ROW(NEW.ora_uscita, NEW.data_uscita, NEW.uscita_at)
            IS DISTINCT FROM ROW(OLD.ora_uscita, OLD.data_uscita, OLD.uscita_at);
        IF NOT entry_changed AND NOT exit_changed
           AND ROW(NEW.pausa_inizio, NEW.pausa_fine, NEW.pausa_minuti,
                   NEW.pausa_inizio_at, NEW.pausa_fine_at)
               IS NOT DISTINCT FROM ROW(OLD.pausa_inizio, OLD.pausa_fine, OLD.pausa_minuti,
                                        OLD.pausa_inizio_at, OLD.pausa_fine_at) THEN
            NEW.ore_lavorate := OLD.ore_lavorate;
            NEW.updated_at := now();
            RETURN NEW;
        END IF;
    END IF;
    IF NEW.ora_ingresso IS NULL AND NEW.ingresso_at IS NULL THEN
        IF NEW.ora_uscita IS NOT NULL OR NEW.uscita_at IS NOT NULL
           OR NEW.pausa_inizio IS NOT NULL OR NEW.pausa_fine IS NOT NULL
           OR NEW.pausa_inizio_at IS NOT NULL OR NEW.pausa_fine_at IS NOT NULL THEN
            RAISE EXCEPTION 'Registra prima l ingresso.';
        END IF;
        RETURN NEW;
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
        NEW.data_uscita := COALESCE(NEW.data_uscita,
            NEW.data + CASE WHEN NEW.ora_uscita < NEW.ora_ingresso THEN 1 ELSE 0 END);
        NEW.uscita_at := (NEW.data_uscita + NEW.ora_uscita) AT TIME ZONE 'Europe/Rome';
    END IF;

    -- Keep TIME-based office corrections compatible with timestamp-based clients.
    IF TG_OP = 'UPDATE' THEN
        IF NEW.pausa_inizio IS DISTINCT FROM OLD.pausa_inizio
           AND NEW.pausa_inizio_at IS NOT DISTINCT FROM OLD.pausa_inizio_at THEN
            NEW.pausa_inizio_at := NULL;
        END IF;
        IF NEW.pausa_fine IS DISTINCT FROM OLD.pausa_fine
           AND NEW.pausa_fine_at IS NOT DISTINCT FROM OLD.pausa_fine_at THEN
            NEW.pausa_fine_at := NULL;
        END IF;
    END IF;
    IF NEW.pausa_inizio_at IS NULL AND NEW.pausa_inizio IS NOT NULL THEN
        NEW.pausa_inizio_at := (NEW.data + NEW.pausa_inizio) AT TIME ZONE 'Europe/Rome';
        IF NEW.pausa_inizio_at < NEW.ingresso_at THEN
            NEW.pausa_inizio_at := (NEW.data + 1 + NEW.pausa_inizio) AT TIME ZONE 'Europe/Rome';
        END IF;
    END IF;
    IF NEW.pausa_fine_at IS NULL AND NEW.pausa_fine IS NOT NULL THEN
        IF NEW.pausa_inizio_at IS NULL THEN
            RAISE EXCEPTION 'Registra prima l inizio pausa.';
        END IF;
        NEW.pausa_fine_at := (((NEW.pausa_inizio_at AT TIME ZONE 'Europe/Rome')::date
            + NEW.pausa_fine) AT TIME ZONE 'Europe/Rome');
        IF NEW.pausa_fine_at < NEW.pausa_inizio_at THEN
            NEW.pausa_fine_at := (((NEW.pausa_inizio_at AT TIME ZONE 'Europe/Rome')::date
                + 1 + NEW.pausa_fine) AT TIME ZONE 'Europe/Rome');
        END IF;
    END IF;
    IF NEW.pausa_fine_at IS NOT NULL AND NEW.pausa_inizio_at IS NULL THEN
        RAISE EXCEPTION 'Registra prima l inizio pausa.';
    END IF;
    IF NEW.pausa_inizio_at IS NOT NULL THEN
        IF NEW.pausa_inizio_at < NEW.ingresso_at THEN
            RAISE EXCEPTION 'La pausa non puo iniziare prima dell ingresso.';
        END IF;
        IF NEW.uscita_at IS NOT NULL AND NEW.pausa_fine_at IS NULL THEN
            RAISE EXCEPTION 'Timbra la fine pausa prima dell uscita.';
        END IF;
        IF NEW.pausa_fine_at < NEW.pausa_inizio_at
           OR NEW.pausa_fine_at > NEW.uscita_at THEN
            RAISE EXCEPTION 'La pausa deve essere compresa nel turno.';
        END IF;
        NEW.pausa_inizio := (NEW.pausa_inizio_at AT TIME ZONE 'Europe/Rome')::time;
        NEW.pausa_fine := (NEW.pausa_fine_at AT TIME ZONE 'Europe/Rome')::time;
        IF NEW.pausa_fine_at IS NOT NULL THEN
            break_seconds := extract(epoch FROM (NEW.pausa_fine_at - NEW.pausa_inizio_at));
        END IF;
        NEW.pausa_minuti := round(break_seconds / 60);
    ELSIF NEW.calcolo_versione = 2 OR NEW.uscita_at IS NULL
          OR (TG_OP = 'UPDATE' AND OLD.ora_uscita IS NULL) THEN
        NEW.pausa_minuti := 0;
    ELSE
        -- Historical closed records retain their explicitly stored deduction.
        break_seconds := COALESCE(NEW.pausa_minuti, 0) * 60;
    END IF;
    IF NEW.uscita_at IS NOT NULL THEN
        IF NEW.uscita_at <= NEW.ingresso_at THEN
            RAISE EXCEPTION 'La data e ora di uscita devono essere successive all ingresso.';
        END IF;
        NEW.data_uscita := (NEW.uscita_at AT TIME ZONE 'Europe/Rome')::date;
        NEW.ora_uscita := (NEW.uscita_at AT TIME ZONE 'Europe/Rome')::time;
        NEW.ore_lavorate := round(greatest(0,
            (extract(epoch FROM (NEW.uscita_at - NEW.ingresso_at)) - break_seconds) / 3600), 2);
    ELSE
        NEW.ora_uscita := NULL;
        NEW.data_uscita := NULL;
        NEW.ore_lavorate := NULL;
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

-- Append new columns without changing the existing view's column order or dependents.
DO $migration$
DECLARE columns_sql text;
BEGIN
    SELECT string_agg(format('t.%I', attname), ', ' ORDER BY attnum)
    INTO columns_sql FROM pg_attribute
    WHERE attrelid = 'public.timbrature_giornaliere'::regclass
        AND attnum > 0 AND NOT attisdropped
        AND attname NOT IN ('giorno', 'ore_giornaliere', 'user', 'pausa_inizio_at', 'pausa_fine_at');
    EXECUTE format($view$
        CREATE OR REPLACE VIEW public.timbrature_giornaliere WITH (security_invoker = true) AS
        SELECT %s, d.giorno::date AS giorno,
            CASE WHEN t.calcolo_versione = 2 AND t.uscita_at IS NOT NULL THEN
                (extract(epoch FROM (
                    least(t.uscita_at, bounds.day_end) - greatest(t.ingresso_at, bounds.day_start)
                )) - CASE WHEN t.pausa_inizio_at IS NOT NULL AND t.pausa_fine_at IS NOT NULL
                    THEN greatest(0, extract(epoch FROM (
                        least(t.pausa_fine_at, bounds.day_end) -
                        greatest(t.pausa_inizio_at, bounds.day_start)
                    ))) ELSE 0 END) / 3600
            ELSE t.ore_lavorate END AS ore_giornaliere,
            CASE WHEN u.id IS NOT NULL THEN jsonb_build_object(
                'id', u.id, 'nome', u.nome, 'cognome', u.cognome,
                'ruolo', u.ruolo, 'email', u.email, 'costo_orario', u.costo_orario
            ) END AS "user",
            t.pausa_inizio_at, t.pausa_fine_at
        FROM public.timbrature t LEFT JOIN public.users u ON u.id = t.user_id
        CROSS JOIN LATERAL generate_series(t.data::timestamp,
            CASE WHEN t.calcolo_versione = 2 AND t.uscita_at IS NOT NULL
                THEN ((t.uscita_at - interval '1 microsecond') AT TIME ZONE 'Europe/Rome')::date
                ELSE t.data END::timestamp, interval '1 day') AS d(giorno)
        CROSS JOIN LATERAL (SELECT
            d.giorno::date::timestamp AT TIME ZONE 'Europe/Rome' AS day_start,
            (d.giorno::date + 1)::timestamp AT TIME ZONE 'Europe/Rome' AS day_end
        ) bounds
    $view$, columns_sql);
END;
$migration$;

NOTIFY pgrst, 'reload schema';
COMMIT;
