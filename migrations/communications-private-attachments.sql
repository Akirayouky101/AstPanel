-- Deploy only after every supported client opens authenticated signed URLs.
BEGIN;

CREATE OR REPLACE FUNCTION public.communication_attachment_allowed(object_name text)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE
    files jsonb;
    row_data record;
BEGIN
    IF EXISTS (
        SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid()
          AND lower(u.stato) = 'attivo' AND NOT COALESCE(u.first_login, false)
          AND lower(u.ruolo) IN ('titolare', 'tecnico', 'segreteria')
    ) THEN RETURN true; END IF;

    FOR row_data IN SELECT allegati FROM public.communications LOOP
        files := row_data.allegati;
        IF jsonb_typeof(files) = 'string' THEN
            files := (files #>> '{}')::jsonb;
        END IF;
        IF jsonb_typeof(files) = 'array' AND EXISTS (
            SELECT 1 FROM jsonb_array_elements(files) AS item(value)
            WHERE jsonb_typeof(value) = 'object' AND value->>'path' = object_name
        ) THEN RETURN true; END IF;
    END LOOP;
    RETURN false;
END;
$$;
REVOKE ALL ON FUNCTION public.communication_attachment_allowed(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.communication_attachment_allowed(text) TO authenticated;

DROP POLICY IF EXISTS communications_attachment_anon_read_guard ON storage.objects;
CREATE POLICY communications_attachment_anon_read_guard ON storage.objects
AS RESTRICTIVE FOR SELECT TO anon USING (bucket_id <> 'communications-attachments');

DROP POLICY IF EXISTS communications_attachment_read_guard ON storage.objects;
CREATE POLICY communications_attachment_read_guard ON storage.objects
AS RESTRICTIVE FOR SELECT TO authenticated USING (
    bucket_id <> 'communications-attachments' OR public.communication_attachment_allowed(name)
);

UPDATE storage.buckets SET public = false WHERE id = 'communications-attachments';
COMMIT;
