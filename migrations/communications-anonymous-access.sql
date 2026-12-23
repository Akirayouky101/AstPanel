-- First-stage protection; authenticated access and the public attachment bucket
-- still require separate recipient-level protections and coordinated clients.
BEGIN;

REVOKE ALL ON public.communications FROM PUBLIC, anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.communications FROM authenticated;

DO $$
DECLARE columns_sql text;
BEGIN
    SELECT string_agg(format('%I', attname), ', ' ORDER BY attnum)
    INTO columns_sql
    FROM pg_attribute
    WHERE attrelid = 'public.communications'::regclass
      AND attnum > 0 AND NOT attisdropped;
    EXECUTE format(
        'REVOKE SELECT (%1$s), INSERT (%1$s), UPDATE (%1$s), REFERENCES (%1$s) ON public.communications FROM PUBLIC, anon',
        columns_sql
    );
END;
$$;

NOTIFY pgrst, 'reload schema';
COMMIT;
