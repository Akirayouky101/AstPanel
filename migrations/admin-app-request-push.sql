-- Notifiche richieste e comunicazioni interne solo sui dispositivi amministratori.
-- Richiede le migrazioni accesso amministratori, push unificato e comunicazioni interne.
BEGIN;

CREATE TABLE IF NOT EXISTS public.admin_android_push_tokens (
    token text PRIMARY KEY CHECK (length(token) BETWEEN 20 AND 4096),
    user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS admin_android_push_tokens_user_idx ON public.admin_android_push_tokens(user_id);
ALTER TABLE public.admin_android_push_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_android_push_tokens FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.admin_android_push_tokens TO service_role;

CREATE OR REPLACE FUNCTION public.register_admin_android_push_token(device_token text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE owner_id uuid;
BEGIN
    SELECT u.id INTO owner_id FROM public.users u JOIN public.admin_app_access a ON a.user_id = u.id AND a.enabled
    WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo' AND NOT coalesce(u.first_login, false)
    FOR UPDATE OF u, a;
    IF owner_id IS NULL THEN RAISE EXCEPTION 'App amministratori non abilitata.' USING ERRCODE = '42501'; END IF;
    IF device_token IS NULL OR length(device_token) NOT BETWEEN 20 AND 4096 THEN
        RAISE EXCEPTION 'Token dispositivo non valido.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.admin_android_push_tokens(token,user_id,updated_at) VALUES(device_token,owner_id,now())
    ON CONFLICT(token) DO UPDATE SET user_id = excluded.user_id, updated_at = now();
END;
$$;

CREATE OR REPLACE FUNCTION public.unregister_admin_android_push_token(device_token text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Accesso richiesto.' USING ERRCODE = '42501'; END IF;
    DELETE FROM public.admin_android_push_tokens t USING public.users u
    WHERE t.token = device_token AND t.user_id = u.id AND u.auth_id = auth.uid();
END;
$$;

REVOKE ALL ON FUNCTION public.register_admin_android_push_token(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.unregister_admin_android_push_token(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_admin_android_push_token(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.unregister_admin_android_push_token(text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.admin_push_remove_revoked_tokens()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF TG_OP = 'DELETE' OR NOT NEW.enabled THEN
        DELETE FROM public.admin_android_push_tokens WHERE user_id = OLD.user_id;
    END IF;
    RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS admin_push_remove_revoked_tokens ON public.admin_app_access;
CREATE TRIGGER admin_push_remove_revoked_tokens AFTER UPDATE OF enabled OR DELETE ON public.admin_app_access
    FOR EACH ROW EXECUTE FUNCTION public.admin_push_remove_revoked_tokens();

CREATE OR REPLACE FUNCTION public.admin_push_remove_inactive_tokens()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF lower(NEW.stato) IS DISTINCT FROM 'attivo' OR coalesce(NEW.first_login, false) THEN
        DELETE FROM public.admin_android_push_tokens WHERE user_id = NEW.id;
    END IF;
    RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS admin_push_remove_inactive_tokens ON public.users;
CREATE TRIGGER admin_push_remove_inactive_tokens AFTER UPDATE OF stato, first_login ON public.users
    FOR EACH ROW EXECUTE FUNCTION public.admin_push_remove_inactive_tokens();

ALTER TABLE public.push_outbox DROP CONSTRAINT IF EXISTS push_outbox_kind_check;
ALTER TABLE public.push_outbox ADD CONSTRAINT push_outbox_kind_check
    CHECK (kind IN ('request_response','task','communication','approval','clock_reminder','admin_request','admin_internal'));

DO $$
BEGIN
    IF to_regprocedure('public.push_job_valid_before_admin(public.push_outbox)') IS NULL THEN
        ALTER FUNCTION public.push_job_valid(public.push_outbox) RENAME TO push_job_valid_before_admin;
    ELSIF position('admin_request' IN pg_get_functiondef('public.push_job_valid(public.push_outbox)'::regprocedure)) = 0 THEN
        RAISE EXCEPTION 'Catena push modificata dopo la migrazione amministratori: verificare e ripristinare manualmente prima di procedere.';
    END IF;
END;
$$;
CREATE OR REPLACE FUNCTION public.push_job_valid(job public.push_outbox)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path = public AS $$
BEGIN
    IF job.kind = 'admin_request' THEN
        RETURN job.expires_at > now() AND (SELECT enabled FROM public.push_settings WHERE singleton)
            AND EXISTS (SELECT 1 FROM public.users u JOIN public.admin_app_access a ON a.user_id = u.id
                WHERE u.id = job.user_id AND a.enabled AND lower(u.stato) = 'attivo' AND NOT coalesce(u.first_login, false))
            AND EXISTS (SELECT 1 FROM public.requests r WHERE r.id = job.entity_id
                AND lower(r.stato) IN ('pendente','pending','in_attesa'));
    END IF;
    IF job.kind = 'admin_internal' THEN
        RETURN job.expires_at > now() AND (SELECT enabled FROM public.push_settings WHERE singleton)
            AND EXISTS (
                SELECT 1 FROM public.internal_messages m
                JOIN public.users sender ON sender.id = m.sender_id
                JOIN public.users recipient ON recipient.id = job.user_id
                JOIN public.admin_app_access a ON a.user_id = recipient.id AND a.enabled
                WHERE m.id::text = job.payload->>'message_id' AND m.thread_id = job.entity_id
                    AND m.published_at IS NOT NULL AND m.sender_id <> recipient.id
                    AND lower(sender.stato) = 'attivo'
                    AND lower(recipient.stato) = 'attivo' AND NOT coalesce(recipient.first_login,false)
                    AND ((lower(sender.ruolo) = 'titolare' AND lower(recipient.ruolo) IN ('titolare','segreteria','tecnico'))
                        OR (lower(sender.ruolo) IN ('segreteria','tecnico') AND lower(recipient.ruolo) = 'titolare'))
            );
    END IF;
    RETURN public.push_job_valid_before_admin(job);
END;
$$;
REVOKE ALL ON FUNCTION public.push_job_valid(public.push_outbox) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.push_job_valid(public.push_outbox) TO service_role;

CREATE OR REPLACE FUNCTION public.queue_admin_request_push()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE recipient uuid;
BEGIN
    IF NEW.stato IS NULL OR lower(NEW.stato) NOT IN ('pendente','pending','in_attesa') THEN RETURN NEW; END IF;
    FOR recipient IN SELECT u.id FROM public.users u JOIN public.admin_app_access a ON a.user_id = u.id AND a.enabled
        WHERE lower(u.stato) = 'attivo' AND NOT coalesce(u.first_login, false)
    LOOP
        PERFORM public.enqueue_push('admin-request:' || NEW.id, recipient, 'admin_request', NEW.id);
    END LOOP;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS queue_admin_request_push ON public.requests;
CREATE TRIGGER queue_admin_request_push AFTER INSERT ON public.requests
    FOR EACH ROW EXECUTE FUNCTION public.queue_admin_request_push();

CREATE OR REPLACE FUNCTION public.queue_admin_internal_push()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE recipient uuid; sender_role text;
BEGIN
    IF NEW.published_at IS NULL OR (TG_OP = 'UPDATE' AND OLD.published_at IS NOT NULL) THEN RETURN NEW; END IF;
    SELECT lower(ruolo) INTO sender_role FROM public.users WHERE id = NEW.sender_id AND lower(stato) = 'attivo';
    IF sender_role NOT IN ('titolare','segreteria','tecnico') OR sender_role IS NULL THEN RETURN NEW; END IF;
    FOR recipient IN SELECT u.id FROM public.users u JOIN public.admin_app_access a ON a.user_id = u.id AND a.enabled
        WHERE u.id <> NEW.sender_id AND lower(u.stato) = 'attivo' AND NOT coalesce(u.first_login,false)
            AND ((sender_role = 'titolare' AND lower(u.ruolo) IN ('titolare','segreteria','tecnico'))
                OR (sender_role IN ('segreteria','tecnico') AND lower(u.ruolo) = 'titolare'))
    LOOP
        PERFORM public.enqueue_push('admin-internal:' || NEW.id, recipient, 'admin_internal', NEW.thread_id,
            jsonb_build_object('reason','internal_thread','message_id',NEW.id));
    END LOOP;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS queue_admin_internal_push ON public.internal_messages;
CREATE TRIGGER queue_admin_internal_push AFTER INSERT OR UPDATE OF published_at ON public.internal_messages
    FOR EACH ROW EXECUTE FUNCTION public.queue_admin_internal_push();

REVOKE ALL ON FUNCTION public.admin_push_remove_revoked_tokens() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_push_remove_inactive_tokens() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.queue_admin_request_push() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.queue_admin_internal_push() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_push_remove_revoked_tokens() TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_push_remove_inactive_tokens() TO service_role;
GRANT EXECUTE ON FUNCTION public.queue_admin_request_push() TO service_role;
GRANT EXECUTE ON FUNCTION public.queue_admin_internal_push() TO service_role;

COMMIT;
