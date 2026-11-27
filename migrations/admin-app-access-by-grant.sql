-- Il flag assegna accesso completo all'app, indipendentemente dal ruolo web.
BEGIN;

CREATE OR REPLACE FUNCTION public.can_access_admin_app()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.users u
        JOIN public.admin_app_access a ON a.user_id = u.id AND a.enabled
        WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
    );
$$;

CREATE OR REPLACE FUNCTION public.can_manage_admin_app_access()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
          AND (
              lower(u.ruolo) IN ('admin', 'amministratore', 'tecnico', 'titolare', 'segreteria')
              OR (
                  NOT coalesce(u.first_login, false)
                  AND EXISTS (SELECT 1 FROM public.admin_app_access a WHERE a.user_id = u.id AND a.enabled)
              )
          )
    );
$$;

CREATE OR REPLACE FUNCTION public.set_admin_app_access(target_user_id UUID, access_enabled BOOLEAN)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE actor_id UUID;
BEGIN
    IF NOT public.can_manage_admin_app_access() THEN
        RAISE EXCEPTION 'Permessi amministrativi o abilitazione App amministratori richiesti.' USING ERRCODE = '42501';
    END IF;
    IF access_enabled IS NULL THEN
        RAISE EXCEPTION 'Abilitazione obbligatoria.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.users WHERE id = target_user_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Utente non trovato.' USING ERRCODE = '22023';
    END IF;
    IF access_enabled AND NOT EXISTS (
        SELECT 1 FROM public.users WHERE id = target_user_id
          AND lower(stato) = 'attivo' AND auth_id IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Abilitare solo utenti attivi con credenziali di accesso.' USING ERRCODE = '22023';
    END IF;
    SELECT id INTO STRICT actor_id FROM public.users WHERE auth_id = auth.uid();
    INSERT INTO public.admin_app_access(user_id, enabled, updated_by)
    VALUES(target_user_id, access_enabled, actor_id)
    ON CONFLICT(user_id) DO UPDATE SET
        enabled = EXCLUDED.enabled, updated_by = EXCLUDED.updated_by, updated_at = now();
END;
$$;

COMMIT;
