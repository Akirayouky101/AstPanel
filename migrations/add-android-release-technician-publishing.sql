BEGIN;

CREATE OR REPLACE FUNCTION public.can_publish_android_release()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public AS $$
    SELECT EXISTS(
        SELECT 1 FROM public.users
        WHERE auth_id=auth.uid() AND lower(stato)='attivo' AND lower(ruolo)='tecnico'
    );
$$;
REVOKE ALL ON FUNCTION public.can_publish_android_release() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.can_publish_android_release() TO authenticated;

DROP POLICY IF EXISTS android_releases_no_client_insert ON storage.objects;
DROP POLICY IF EXISTS android_releases_no_client_update ON storage.objects;
DROP POLICY IF EXISTS android_releases_technician_insert_guard ON storage.objects;
DROP POLICY IF EXISTS android_releases_technician_update_guard ON storage.objects;
CREATE POLICY android_releases_technician_insert_guard ON storage.objects AS RESTRICTIVE
    FOR INSERT TO authenticated
    WITH CHECK(bucket_id<>'android-releases' OR
        (public.can_publish_android_release() AND
            name ~ '^releases/it\.zgimpianti\.dipendenti/[0-9]+/release\.apk$'));
CREATE POLICY android_releases_technician_update_guard ON storage.objects AS RESTRICTIVE
    FOR UPDATE TO authenticated
    USING(bucket_id<>'android-releases' OR
        (public.can_publish_android_release() AND
            name ~ '^releases/it\.zgimpianti\.dipendenti/[0-9]+/release\.apk$'))
    WITH CHECK(bucket_id<>'android-releases' OR
        (public.can_publish_android_release() AND
            name ~ '^releases/it\.zgimpianti\.dipendenti/[0-9]+/release\.apk$'));

DROP POLICY IF EXISTS android_releases_technician_select ON storage.objects;
CREATE POLICY android_releases_technician_select ON storage.objects FOR SELECT TO authenticated
    USING(bucket_id='android-releases' AND public.can_publish_android_release());
DROP POLICY IF EXISTS android_releases_technician_insert ON storage.objects;
CREATE POLICY android_releases_technician_insert ON storage.objects FOR INSERT TO authenticated
    WITH CHECK(bucket_id='android-releases' AND public.can_publish_android_release() AND
        name ~ '^releases/it\.zgimpianti\.dipendenti/[0-9]+/release\.apk$');
DROP POLICY IF EXISTS android_releases_technician_update ON storage.objects;
CREATE POLICY android_releases_technician_update ON storage.objects FOR UPDATE TO authenticated
    USING(bucket_id='android-releases' AND public.can_publish_android_release() AND
        name ~ '^releases/it\.zgimpianti\.dipendenti/[0-9]+/release\.apk$')
    WITH CHECK(bucket_id='android-releases' AND public.can_publish_android_release() AND
        name ~ '^releases/it\.zgimpianti\.dipendenti/[0-9]+/release\.apk$');

COMMIT;