-- Abilitazione esplicita condivisa tra web e Android. Nessun utente e' abilitato di default.
-- Prerequisiti: add-schede-verifica.sql, add-gruppi-schede.sql, add-parent-gruppi.sql.
BEGIN;

-- Le autorizzazioni dipendono dall'identita nel profilo. I client non possono
-- promuoversi o impersonare un altro utente tramite vecchie policy users permissive.
CREATE OR REPLACE FUNCTION public.protect_verifiche_identity()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
BEGIN
    IF current_user IN ('anon', 'authenticated') THEN
        IF TG_OP IN ('INSERT', 'DELETE') THEN
            RAISE EXCEPTION 'Gestire gli account tramite il pannello utenti.' USING ERRCODE = '42501';
        END IF;
        IF NEW.id IS DISTINCT FROM OLD.id OR NEW.auth_id IS DISTINCT FROM OLD.auth_id
           OR NEW.ruolo IS DISTINCT FROM OLD.ruolo OR NEW.stato IS DISTINCT FROM OLD.stato THEN
            RAISE EXCEPTION 'Identita, ruolo e stato si modificano solo tramite il pannello utenti.'
                USING ERRCODE = '42501';
        END IF;
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;
DROP TRIGGER IF EXISTS protect_verifiche_identity ON public.users;
CREATE TRIGGER protect_verifiche_identity BEFORE INSERT OR UPDATE OR DELETE ON public.users
FOR EACH ROW EXECUTE FUNCTION public.protect_verifiche_identity();

CREATE TABLE IF NOT EXISTS public.verifiche_access (
    user_id UUID PRIMARY KEY REFERENCES public.users(id) ON DELETE CASCADE,
    enabled BOOLEAN NOT NULL DEFAULT false,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_by UUID REFERENCES public.users(id) ON DELETE SET NULL
);
ALTER TABLE public.verifiche_access ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.can_manage_verifiche_access()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.users
        WHERE auth_id = auth.uid() AND lower(stato) = 'attivo'
          AND lower(ruolo) IN ('tecnico', 'titolare', 'segreteria')
    );
$$;

CREATE OR REPLACE FUNCTION public.can_access_verifiche()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.users u
        JOIN public.verifiche_access a ON a.user_id = u.id AND a.enabled
        WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
          AND lower(u.ruolo) <> 'esterno'
    );
$$;

CREATE OR REPLACE FUNCTION public.set_verifiche_access(target_user_id UUID, access_enabled BOOLEAN)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE actor_id UUID;
BEGIN
    IF NOT public.can_manage_verifiche_access() THEN
        RAISE EXCEPTION 'Solo Tecnico, Titolare e Segreteria attivi possono gestire le abilitazioni.'
            USING ERRCODE = '42501';
    END IF;
    IF access_enabled IS NULL THEN
        RAISE EXCEPTION 'Abilitazione obbligatoria.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.users WHERE id = target_user_id
        AND lower(ruolo) <> 'esterno' FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Utente non trovato o esterno senza accesso.' USING ERRCODE = '22023';
    END IF;
    SELECT id INTO STRICT actor_id FROM public.users WHERE auth_id = auth.uid();
    INSERT INTO public.verifiche_access(user_id, enabled, updated_by)
    VALUES(target_user_id, access_enabled, actor_id)
    ON CONFLICT(user_id) DO UPDATE
        SET enabled = EXCLUDED.enabled, updated_by = EXCLUDED.updated_by, updated_at = now();
END;
$$;

REVOKE ALL ON public.verifiche_access FROM anon, authenticated;
GRANT SELECT ON public.verifiche_access TO authenticated;
DROP POLICY IF EXISTS verifiche_access_read ON public.verifiche_access;
CREATE POLICY verifiche_access_read ON public.verifiche_access FOR SELECT TO authenticated
USING (public.can_manage_verifiche_access() OR EXISTS (
    SELECT 1 FROM public.users WHERE id = user_id AND auth_id = auth.uid()
));

REVOKE ALL ON FUNCTION public.can_manage_verifiche_access() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.can_access_verifiche() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.set_verifiche_access(UUID, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_manage_verifiche_access() TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_verifiche() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_verifiche_access(UUID, BOOLEAN) TO authenticated;

-- Il vincolo RESTRICTIVE resta efficace anche in presenza di vecchie policy USING(true).
ALTER TABLE public.schede_verifica ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.gruppi_schede ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS verifiche_enabled_guard ON public.schede_verifica;
CREATE POLICY verifiche_enabled_guard ON public.schede_verifica AS RESTRICTIVE
FOR ALL TO PUBLIC USING (public.can_access_verifiche()) WITH CHECK (public.can_access_verifiche());
DROP POLICY IF EXISTS verifiche_enabled_allow ON public.schede_verifica;
CREATE POLICY verifiche_enabled_allow ON public.schede_verifica FOR ALL TO authenticated
USING (public.can_access_verifiche()) WITH CHECK (public.can_access_verifiche());
DROP POLICY IF EXISTS verifiche_enabled_guard ON public.gruppi_schede;
CREATE POLICY verifiche_enabled_guard ON public.gruppi_schede AS RESTRICTIVE
FOR ALL TO PUBLIC USING (public.can_access_verifiche()) WITH CHECK (public.can_access_verifiche());
DROP POLICY IF EXISTS verifiche_enabled_allow ON public.gruppi_schede;
CREATE POLICY verifiche_enabled_allow ON public.gruppi_schede FOR ALL TO authenticated
USING (public.can_access_verifiche()) WITH CHECK (public.can_access_verifiche());
GRANT SELECT, INSERT, UPDATE, DELETE ON public.schede_verifica, public.gruppi_schede TO authenticated;

CREATE OR REPLACE FUNCTION public.merge_verifiche_sheets(
    target_id UUID, source_id UUID, target_version TIMESTAMPTZ,
    source_version TIMESTAMPTZ, delete_source BOOLEAN DEFAULT false, prepend_rows BOOLEAN DEFAULT false
) RETURNS VOID LANGUAGE plpgsql SECURITY INVOKER SET search_path = public
AS $$
DECLARE target_row public.schede_verifica; source_row public.schede_verifica;
BEGIN
    IF NOT public.can_access_verifiche() THEN
        RAISE EXCEPTION 'Accesso Verifiche non abilitato.' USING ERRCODE = '42501';
    END IF;
    IF target_id = source_id THEN RAISE EXCEPTION 'Selezionare due schede diverse.'; END IF;
    PERFORM id FROM public.schede_verifica WHERE id IN (target_id, source_id) ORDER BY id FOR UPDATE;
    SELECT * INTO STRICT target_row FROM public.schede_verifica WHERE id = target_id;
    SELECT * INTO STRICT source_row FROM public.schede_verifica WHERE id = source_id;
    IF target_row.updated_at IS DISTINCT FROM target_version OR source_row.updated_at IS DISTINCT FROM source_version THEN
        RAISE EXCEPTION 'Schede modificate da un altro utente. Ricaricare prima di unire.';
    END IF;
    UPDATE public.schede_verifica SET righe = CASE WHEN prepend_rows
        THEN source_row.righe || target_row.righe ELSE target_row.righe || source_row.righe END WHERE id = target_id;
    IF delete_source THEN DELETE FROM public.schede_verifica WHERE id = source_id; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.merge_verifiche_sheets(UUID, UUID, TIMESTAMPTZ, TIMESTAMPTZ, BOOLEAN, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.merge_verifiche_sheets(UUID, UUID, TIMESTAMPTZ, TIMESTAMPTZ, BOOLEAN, BOOLEAN) TO authenticated;

CREATE OR REPLACE FUNCTION public.check_verifiche_group_parent()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
    IF NEW.parent_id IS NOT NULL AND EXISTS (
        WITH RECURSIVE parents AS (
            SELECT id, parent_id FROM public.gruppi_schede WHERE id = NEW.parent_id
            UNION
            SELECT g.id, g.parent_id FROM public.gruppi_schede g JOIN parents p ON g.id = p.parent_id
        ) SELECT 1 FROM parents WHERE id = NEW.id
    ) THEN RAISE EXCEPTION 'Un gruppo non puo essere spostato dentro se stesso o un suo sottogruppo.'; END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS check_verifiche_group_parent ON public.gruppi_schede;
CREATE TRIGGER check_verifiche_group_parent BEFORE INSERT OR UPDATE OF parent_id ON public.gruppi_schede
FOR EACH ROW EXECUTE FUNCTION public.check_verifiche_group_parent();
COMMIT;
