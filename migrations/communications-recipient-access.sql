-- Compatible with the current clients' read/modify/write state arrays.
BEGIN;

ALTER TABLE public.communications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS communications_office ON public.communications;
CREATE POLICY communications_office ON public.communications FOR ALL TO authenticated
USING (EXISTS (
    SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid()
      AND lower(u.stato) = 'attivo' AND NOT COALESCE(u.first_login, false)
      AND lower(u.ruolo) IN ('titolare', 'tecnico', 'segreteria')
)) WITH CHECK (EXISTS (
    SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid()
      AND lower(u.stato) = 'attivo' AND NOT COALESCE(u.first_login, false)
      AND lower(u.ruolo) IN ('titolare', 'tecnico', 'segreteria')
));

DROP POLICY IF EXISTS communications_recipient_read ON public.communications;
CREATE POLICY communications_recipient_read ON public.communications FOR SELECT TO authenticated
USING (stato = 'inviata' AND EXISTS (
    SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid()
      AND lower(u.stato) = 'attivo' AND NOT COALESCE(u.first_login, false)
      AND (destinatari IN ('tutti', 'dipendenti')
           OR (destinatari = 'specifici' AND u.id = ANY(destinatari_specifici)))
));

DROP POLICY IF EXISTS communications_recipient_update ON public.communications;
CREATE POLICY communications_recipient_update ON public.communications FOR UPDATE TO authenticated
USING (stato = 'inviata' AND EXISTS (
    SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid()
      AND lower(u.stato) = 'attivo' AND NOT COALESCE(u.first_login, false)
      AND (destinatari IN ('tutti', 'dipendenti')
           OR (destinatari = 'specifici' AND u.id = ANY(destinatari_specifici)))
)) WITH CHECK (stato = 'inviata' AND EXISTS (
    SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid()
      AND lower(u.stato) = 'attivo' AND NOT COALESCE(u.first_login, false)
      AND (destinatari IN ('tutti', 'dipendenti')
           OR (destinatari = 'specifici' AND u.id = ANY(destinatari_specifici)))
));

CREATE OR REPLACE FUNCTION public.guard_communication_recipient_update()
RETURNS trigger LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid;
    actor_role text;
    field text;
    before_value jsonb;
    after_value jsonb;
    before_others jsonb;
    after_others jsonb;
    own_count integer;
    own_response jsonb;
BEGIN
    IF current_user <> 'authenticated' THEN RETURN NEW; END IF;
    SELECT id, lower(ruolo) INTO actor, actor_role FROM public.users
    WHERE auth_id = auth.uid() AND lower(stato) = 'attivo'
      AND NOT COALESCE(first_login, false);
    IF actor IS NULL THEN RAISE EXCEPTION 'Profilo non autorizzato.' USING ERRCODE = '42501'; END IF;
    IF actor_role IN ('titolare', 'tecnico', 'segreteria') THEN RETURN NEW; END IF;
    IF (to_jsonb(OLD) - ARRAY['letta_da','archiviata_da','eliminata_da','risposte_sondaggio','updated_at'])
       IS DISTINCT FROM
       (to_jsonb(NEW) - ARRAY['letta_da','archiviata_da','eliminata_da','risposte_sondaggio','updated_at']) THEN
        RAISE EXCEPTION 'Non puoi modificare la comunicazione.' USING ERRCODE = '42501';
    END IF;
    IF array_remove(COALESCE(OLD.letta_da, '{}'::uuid[]), actor)
        IS DISTINCT FROM array_remove(COALESCE(NEW.letta_da, '{}'::uuid[]), actor)
       OR array_remove(COALESCE(OLD.archiviata_da, '{}'::uuid[]), actor)
        IS DISTINCT FROM array_remove(COALESCE(NEW.archiviata_da, '{}'::uuid[]), actor)
       OR cardinality(array_positions(COALESCE(NEW.letta_da, '{}'::uuid[]), actor)) > 1
       OR cardinality(array_positions(COALESCE(NEW.archiviata_da, '{}'::uuid[]), actor)) > 1 THEN
        RAISE EXCEPTION 'Aggiornamento stato di un altro destinatario non consentito.' USING ERRCODE = '42501';
    END IF;
    FOREACH field IN ARRAY ARRAY['eliminata_da', 'risposte_sondaggio'] LOOP
        before_value := COALESCE(to_jsonb(OLD)->field, '[]'::jsonb);
        after_value := COALESCE(to_jsonb(NEW)->field, '[]'::jsonb);
        IF before_value = 'null'::jsonb THEN before_value := '[]'::jsonb; END IF;
        IF after_value = 'null'::jsonb THEN after_value := '[]'::jsonb; END IF;
        IF jsonb_typeof(before_value) <> 'array' OR jsonb_typeof(after_value) <> 'array' THEN
            RAISE EXCEPTION 'Stato della comunicazione non valido.' USING ERRCODE = '22023';
        END IF;
        SELECT COALESCE(jsonb_agg(value ORDER BY ord), '[]'::jsonb) INTO before_others
        FROM jsonb_array_elements(before_value) WITH ORDINALITY AS item(value, ord)
        WHERE value->>'user_id' IS DISTINCT FROM actor::text;
        SELECT COALESCE(jsonb_agg(value ORDER BY ord), '[]'::jsonb) INTO after_others
        FROM jsonb_array_elements(after_value) WITH ORDINALITY AS item(value, ord)
        WHERE value->>'user_id' IS DISTINCT FROM actor::text;
        SELECT count(*) INTO own_count FROM jsonb_array_elements(after_value) AS item(value)
        WHERE value->>'user_id' = actor::text;
        IF before_others IS DISTINCT FROM after_others OR own_count > 1 THEN
            RAISE EXCEPTION 'Aggiornamento stato di un altro destinatario non consentito.' USING ERRCODE = '42501';
        END IF;
        IF field = 'risposte_sondaggio' AND before_value IS DISTINCT FROM after_value AND own_count = 1 THEN
            SELECT value INTO own_response FROM jsonb_array_elements(after_value) AS item(value)
            WHERE value->>'user_id' = actor::text;
            IF OLD.tipo <> 'sondaggio'
               OR jsonb_typeof(OLD.opzioni_sondaggio->'opzioni') IS DISTINCT FROM 'array'
               OR jsonb_typeof(own_response->'risposta') IS DISTINCT FROM 'array'
               OR jsonb_array_length(own_response->'risposta') = 0
               OR (COALESCE(OLD.opzioni_sondaggio->>'multipla', 'false') <> 'true'
                   AND jsonb_array_length(own_response->'risposta') <> 1)
               OR EXISTS (
                   SELECT 1 FROM jsonb_array_elements(own_response->'risposta') AS answer(value)
                   WHERE jsonb_typeof(value) <> 'string'
                      OR NOT (OLD.opzioni_sondaggio->'opzioni' @> jsonb_build_array(value))
               ) THEN
                RAISE EXCEPTION 'Risposta al sondaggio non valida.' USING ERRCODE = '22023';
            END IF;
        END IF;
    END LOOP;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS communications_guard_recipient_update ON public.communications;
CREATE TRIGGER communications_guard_recipient_update BEFORE UPDATE ON public.communications
FOR EACH ROW EXECUTE FUNCTION public.guard_communication_recipient_update();

NOTIFY pgrst, 'reload schema';
COMMIT;
