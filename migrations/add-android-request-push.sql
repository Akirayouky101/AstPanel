BEGIN;

-- The webhook needs previous status/response values to ignore unrelated updates.
ALTER TABLE public.requests REPLICA IDENTITY FULL;

CREATE TABLE IF NOT EXISTS public.android_push_tokens (
    token TEXT PRIMARY KEY CHECK (length(token) BETWEEN 20 AND 4096),
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS android_push_tokens_user_idx ON public.android_push_tokens(user_id);
ALTER TABLE public.android_push_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.android_push_tokens FROM anon, authenticated;
GRANT ALL ON public.android_push_tokens TO service_role;

CREATE OR REPLACE FUNCTION public.register_android_push_token(device_token TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
    owner_id UUID;
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Accesso richiesto.' USING ERRCODE = '42501'; END IF;
    SELECT id INTO STRICT owner_id FROM public.users WHERE auth_id = auth.uid();
    IF device_token IS NULL OR length(device_token) NOT BETWEEN 20 AND 4096 THEN
        RAISE EXCEPTION 'Token dispositivo non valido.';
    END IF;
    INSERT INTO public.android_push_tokens(token, user_id, updated_at)
    VALUES(device_token, owner_id, now())
    ON CONFLICT(token) DO UPDATE SET user_id = EXCLUDED.user_id, updated_at = EXCLUDED.updated_at;
END;
$$;

CREATE OR REPLACE FUNCTION public.unregister_android_push_token(device_token TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Accesso richiesto.' USING ERRCODE = '42501'; END IF;
    DELETE FROM public.android_push_tokens t
    USING public.users u
    WHERE t.token = device_token AND t.user_id = u.id AND u.auth_id = auth.uid();
END;
$$;

REVOKE ALL ON FUNCTION public.register_android_push_token(TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.unregister_android_push_token(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_android_push_token(TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unregister_android_push_token(TEXT) TO authenticated;
COMMIT;
