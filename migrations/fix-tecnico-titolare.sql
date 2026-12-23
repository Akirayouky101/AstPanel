-- Correzione condivisa da web e app: qualifica distinta dai permessi admin.
-- Eseguire nel SQL Editor del progetto Supabase dopo aver verificato i profili.
BEGIN;

LOCK TABLE public.users IN SHARE ROW EXCLUSIVE MODE;

DO $$
DECLARE
    tecnico_id CONSTANT UUID := '00000000-0000-0000-0000-000000000001';
    titolare_id UUID;
    matches INTEGER;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.users
        WHERE id = tecnico_id
          AND lower(btrim(nome)) = 'diego'
          AND lower(btrim(cognome)) = 'marruchi'
    ) THEN
        RAISE EXCEPTION 'Correzione annullata: il profilo protetto non corrisponde a Diego Marruchi.';
    END IF;

    SELECT count(*) INTO matches FROM public.users
    WHERE lower(btrim(nome)) = 'diego' AND lower(btrim(cognome)) = 'marruchi';
    IF matches <> 1 THEN
        RAISE EXCEPTION 'Correzione annullata: trovati % profili Diego Marruchi, atteso uno.', matches;
    END IF;

    SELECT count(*) INTO matches FROM public.users
    WHERE lower(btrim(nome)) = 'pietro' AND lower(btrim(cognome)) = 'zocca';
    IF matches <> 1 THEN
        RAISE EXCEPTION 'Correzione annullata: trovati % profili Pietro Zocca, atteso uno.', matches;
    END IF;

    SELECT id INTO STRICT titolare_id FROM public.users
    WHERE lower(btrim(nome)) = 'pietro' AND lower(btrim(cognome)) = 'zocca';

    IF EXISTS (
        SELECT 1 FROM public.users
        WHERE lower(btrim(ruolo)) = 'titolare'
          AND id NOT IN (tecnico_id, titolare_id)
    ) THEN
        RAISE EXCEPTION 'Correzione annullata: altri utenti risultano titolari. Verificare i loro ruoli prima di procedere.';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.prevent_superadmin_role_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.id = '00000000-0000-0000-0000-000000000001'::UUID THEN
        IF lower(COALESCE(NEW.ruolo, '')) <> lower(COALESCE(OLD.ruolo, ''))
           AND lower(COALESCE(NEW.ruolo, '')) <> 'tecnico' THEN
            RAISE EXCEPTION 'Il super admin Diego Marruchi deve mantenere il ruolo Tecnico.';
        END IF;
        IF lower(COALESCE(NEW.stato, '')) <> lower(COALESCE(OLD.stato, ''))
           AND lower(COALESCE(NEW.stato, '')) <> 'attivo' THEN
            RAISE EXCEPTION 'Impossibile disattivare il super admin.';
        END IF;
        IF NEW.auth_id IS DISTINCT FROM OLD.auth_id AND OLD.auth_id IS NOT NULL THEN
            RAISE EXCEPTION 'Impossibile modificare l''auth_id del super admin.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS protect_superadmin_role ON public.users;
CREATE TRIGGER protect_superadmin_role
    BEFORE UPDATE ON public.users
    FOR EACH ROW EXECUTE FUNCTION public.prevent_superadmin_role_change();

UPDATE public.users SET ruolo = 'tecnico'
WHERE id = '00000000-0000-0000-0000-000000000001'::UUID
  AND ruolo IS DISTINCT FROM 'tecnico';

UPDATE public.users SET ruolo = 'titolare'
WHERE lower(btrim(nome)) = 'pietro' AND lower(btrim(cognome)) = 'zocca'
  AND ruolo IS DISTINCT FROM 'titolare';

COMMIT;

SELECT id, nome, cognome, ruolo, stato
FROM public.users
WHERE id = '00000000-0000-0000-0000-000000000001'::UUID
   OR (lower(btrim(nome)) = 'pietro' AND lower(btrim(cognome)) = 'zocca')
ORDER BY cognome, nome;
