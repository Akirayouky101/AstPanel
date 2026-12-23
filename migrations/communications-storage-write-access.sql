-- The bucket is still public for legacy attachment URLs. This migration
-- restricts writes without changing reads in existing applications.
BEGIN;

DROP POLICY IF EXISTS communications_attachment_insert_guard ON storage.objects;
CREATE POLICY communications_attachment_insert_guard ON storage.objects
AS RESTRICTIVE FOR INSERT TO anon, authenticated WITH CHECK (
    bucket_id <> 'communications-attachments' OR EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
          AND NOT COALESCE(u.first_login, false)
          AND lower(u.ruolo) IN ('titolare', 'tecnico', 'segreteria')
    )
);

DROP POLICY IF EXISTS communications_attachment_update_guard ON storage.objects;
CREATE POLICY communications_attachment_update_guard ON storage.objects
AS RESTRICTIVE FOR UPDATE TO anon, authenticated USING (
    bucket_id <> 'communications-attachments' OR EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
          AND NOT COALESCE(u.first_login, false)
          AND lower(u.ruolo) IN ('titolare', 'tecnico', 'segreteria')
    )
) WITH CHECK (
    bucket_id <> 'communications-attachments' OR EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
          AND NOT COALESCE(u.first_login, false)
          AND lower(u.ruolo) IN ('titolare', 'tecnico', 'segreteria')
    )
);

DROP POLICY IF EXISTS communications_attachment_delete_guard ON storage.objects;
CREATE POLICY communications_attachment_delete_guard ON storage.objects
AS RESTRICTIVE FOR DELETE TO anon, authenticated USING (
    bucket_id <> 'communications-attachments' OR EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
          AND NOT COALESCE(u.first_login, false)
          AND lower(u.ruolo) IN ('titolare', 'tecnico', 'segreteria')
    )
);

COMMIT;
