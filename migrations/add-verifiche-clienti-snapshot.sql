-- Prerequisiti: create-verifiche-system.sql e add-verifiche-access.sql.
-- Non modifica le autorizzazioni delle verifiche comunali esistenti.
BEGIN;

ALTER TABLE public.verifiche
    ADD COLUMN IF NOT EXISTS cliente_snapshot jsonb;

ALTER TABLE public.verifiche ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS verifiche_clienti_enabled_guard ON public.verifiche;
CREATE POLICY verifiche_clienti_enabled_guard ON public.verifiche AS RESTRICTIVE
FOR ALL TO PUBLIC
USING (settore NOT IN ('azienda', 'privato') OR public.can_access_verifiche())
WITH CHECK (settore NOT IN ('azienda', 'privato') OR public.can_access_verifiche());
DROP POLICY IF EXISTS verifiche_clienti_enabled_allow ON public.verifiche;
CREATE POLICY verifiche_clienti_enabled_allow ON public.verifiche
FOR ALL TO authenticated
USING (settore IN ('azienda', 'privato') AND public.can_access_verifiche())
WITH CHECK (settore IN ('azienda', 'privato') AND public.can_access_verifiche());

COMMIT;
