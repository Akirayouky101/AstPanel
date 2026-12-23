-- Prerequisiti: create-verifiche-system.sql e add-verifiche-clienti-snapshot.sql.
BEGIN;

ALTER TABLE public.verifiche
    ADD COLUMN IF NOT EXISTS lampade_emergenza jsonb;

COMMIT;
