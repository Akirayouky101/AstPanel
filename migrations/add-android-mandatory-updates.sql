BEGIN;

CREATE TABLE IF NOT EXISTS public.android_app_releases (
    application_id TEXT PRIMARY KEY,
    version_code INTEGER NOT NULL CHECK(version_code>0),
    version_name TEXT NOT NULL CHECK(length(trim(version_name)) BETWEEN 1 AND 40),
    apk_path TEXT NOT NULL CHECK(apk_path LIKE 'releases/%' AND apk_path NOT LIKE '%..%'),
    sha256 TEXT NOT NULL CHECK(sha256 ~ '^[a-f0-9]{64}$'),
    published_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.android_app_releases ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.android_app_releases FROM anon,authenticated;
GRANT SELECT ON public.android_app_releases TO anon,authenticated;
DROP POLICY IF EXISTS android_app_releases_read ON public.android_app_releases;
CREATE POLICY android_app_releases_read ON public.android_app_releases
    FOR SELECT TO anon,authenticated USING(true);

INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES('android-releases','android-releases',true,157286400,
    ARRAY['application/vnd.android.package-archive','application/octet-stream'])
ON CONFLICT(id) DO UPDATE SET public=true,file_size_limit=EXCLUDED.file_size_limit,
    allowed_mime_types=EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS android_releases_no_client_insert ON storage.objects;
CREATE POLICY android_releases_no_client_insert ON storage.objects AS RESTRICTIVE
    FOR INSERT TO anon,authenticated WITH CHECK(bucket_id<>'android-releases');
DROP POLICY IF EXISTS android_releases_no_client_update ON storage.objects;
CREATE POLICY android_releases_no_client_update ON storage.objects AS RESTRICTIVE
    FOR UPDATE TO anon,authenticated USING(bucket_id<>'android-releases')
    WITH CHECK(bucket_id<>'android-releases');
DROP POLICY IF EXISTS android_releases_no_client_delete ON storage.objects;
CREATE POLICY android_releases_no_client_delete ON storage.objects AS RESTRICTIVE
    FOR DELETE TO anon,authenticated USING(bucket_id<>'android-releases');

COMMIT;