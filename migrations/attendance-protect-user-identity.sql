-- Deploy together with the attendance security and proposal workflow, after
-- verifying that user administration uses the server-side service role.
BEGIN;

ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
REVOKE INSERT, UPDATE, DELETE ON public.users FROM PUBLIC, anon, authenticated;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.users FROM PUBLIC, anon, authenticated;

DO $$
DECLARE columns_sql text;
BEGIN
    SELECT string_agg(format('%I', attname), ', ' ORDER BY attnum)
    INTO columns_sql
    FROM pg_attribute
    WHERE attrelid = 'public.users'::regclass AND attnum > 0 AND NOT attisdropped;
    EXECUTE format('REVOKE INSERT (%1$s), UPDATE (%1$s), REFERENCES (%1$s) ON public.users FROM PUBLIC, anon, authenticated', columns_sql);
END;
$$;

DROP POLICY IF EXISTS users_update_admin ON public.users;
DROP POLICY IF EXISTS users_update_own_photo ON public.users;
DROP POLICY IF EXISTS users_update_own_photo_guard ON public.users;
CREATE POLICY users_update_own_photo ON public.users
    FOR UPDATE TO authenticated
    USING (auth_id = auth.uid() AND lower(stato) = 'attivo')
    WITH CHECK (auth_id = auth.uid() AND lower(stato) = 'attivo');
CREATE POLICY users_update_own_photo_guard ON public.users
    AS RESTRICTIVE FOR UPDATE TO authenticated
    USING (auth_id = auth.uid() AND lower(stato) = 'attivo')
    WITH CHECK (auth_id = auth.uid() AND lower(stato) = 'attivo');
GRANT UPDATE (foto_profilo) ON public.users TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
