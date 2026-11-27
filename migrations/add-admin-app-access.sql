-- Accesso esplicito alla nuova app amministratori, indipendente da web e dipendenti.
BEGIN;

CREATE TABLE IF NOT EXISTS public.admin_app_access (
    user_id UUID PRIMARY KEY REFERENCES public.users(id) ON DELETE CASCADE,
    enabled BOOLEAN NOT NULL DEFAULT false,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_by UUID REFERENCES public.users(id) ON DELETE SET NULL
);
ALTER TABLE public.admin_app_access ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.can_manage_admin_app_access()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.users
        WHERE auth_id = auth.uid() AND lower(stato) = 'attivo'
          AND lower(ruolo) IN ('admin', 'amministratore', 'tecnico', 'titolare', 'segreteria')
    );
$$;

CREATE OR REPLACE FUNCTION public.can_access_admin_app()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.users u
        JOIN public.admin_app_access a ON a.user_id = u.id AND a.enabled
        WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
          AND lower(u.ruolo) IN ('admin', 'amministratore', 'tecnico', 'titolare', 'segreteria')
    );
$$;

CREATE OR REPLACE FUNCTION public.set_admin_app_access(target_user_id UUID, access_enabled BOOLEAN)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE actor_id UUID;
BEGIN
    IF NOT public.can_manage_admin_app_access() THEN
        RAISE EXCEPTION 'Permessi amministrativi richiesti.' USING ERRCODE = '42501';
    END IF;
    IF access_enabled IS NULL THEN
        RAISE EXCEPTION 'Abilitazione obbligatoria.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.users WHERE id = target_user_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Utente non trovato.' USING ERRCODE = '22023';
    END IF;
    IF access_enabled AND NOT EXISTS (
        SELECT 1 FROM public.users WHERE id = target_user_id AND lower(stato) = 'attivo'
          AND lower(ruolo) IN ('admin', 'amministratore', 'tecnico', 'titolare', 'segreteria')
    ) THEN
        RAISE EXCEPTION 'Abilitare solo amministratori attivi.' USING ERRCODE = '22023';
    END IF;
    SELECT id INTO STRICT actor_id FROM public.users WHERE auth_id = auth.uid();
    INSERT INTO public.admin_app_access(user_id, enabled, updated_by)
    VALUES(target_user_id, access_enabled, actor_id)
    ON CONFLICT(user_id) DO UPDATE SET
        enabled = EXCLUDED.enabled, updated_by = EXCLUDED.updated_by, updated_at = now();
END;
$$;

REVOKE ALL ON public.admin_app_access FROM anon, authenticated;
GRANT SELECT ON public.admin_app_access TO authenticated;
DROP POLICY IF EXISTS admin_app_access_read ON public.admin_app_access;
CREATE POLICY admin_app_access_read ON public.admin_app_access FOR SELECT TO authenticated
USING (public.can_manage_admin_app_access() OR EXISTS (
    SELECT 1 FROM public.users WHERE id = user_id AND auth_id = auth.uid()
));

REVOKE ALL ON FUNCTION public.can_manage_admin_app_access() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.can_access_admin_app() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.set_admin_app_access(UUID, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_manage_admin_app_access() TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_admin_app() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_admin_app_access(UUID, BOOLEAN) TO authenticated;

-- Anche in presenza di policy users legacy permissive, il client non puo promuoversi.
CREATE OR REPLACE FUNCTION public.protect_admin_app_identity()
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
DROP TRIGGER IF EXISTS protect_admin_app_identity ON public.users;
CREATE TRIGGER protect_admin_app_identity BEFORE INSERT OR UPDATE OR DELETE ON public.users
FOR EACH ROW EXECUTE FUNCTION public.protect_admin_app_identity();

COMMIT;
