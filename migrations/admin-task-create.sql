-- Apply after admin-app-access-by-grant.sql and the task wizard/assignment migrations.
BEGIN;

CREATE TABLE IF NOT EXISTS public.admin_task_create_receipts (
    id uuid PRIMARY KEY,
    actor_id uuid NOT NULL,
    payload jsonb NOT NULL,
    result jsonb
);
ALTER TABLE public.admin_task_create_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_task_create_receipts FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_create_task(p_id uuid, p_data jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    actor uuid;
    client uuid;
    users uuid[] := '{}';
    uid uuid;
    item jsonb;
    first_date date;
    last_date date;
    day_date date;
    seen date[] := '{}';
    days jsonb := '[]'::jsonb;
    start_time text;
    end_time text;
    full_day boolean;
    minutes integer;
    hours numeric := 0;
    first_start text;
    first_end text;
    created_task public.tasks%ROWTYPE;
    receipt public.admin_task_create_receipts%ROWTYPE;
    products uuid[] := '{}';
    product uuid;
    quantity integer;
    parent uuid;
    quote uuid;
    quotes uuid[] := '{}';
BEGIN
    IF public.task_auth_is_admin() IS NOT TRUE THEN
        RAISE EXCEPTION 'Accesso alle lavorazioni non consentito.' USING ERRCODE = '42501';
    END IF;
    SELECT u.id INTO STRICT actor FROM public.users u
    WHERE u.auth_id = auth.uid() FOR SHARE;
    IF actor IS NULL THEN RAISE EXCEPTION 'Accesso alle lavorazioni non consentito.' USING ERRCODE = '42501'; END IF;
    IF p_id IS NULL OR jsonb_typeof(p_data) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Dati della lavorazione non validi.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.admin_task_create_receipts(id, actor_id, payload)
    VALUES (p_id, actor, p_data) ON CONFLICT (id) DO NOTHING;
    SELECT * INTO receipt FROM public.admin_task_create_receipts WHERE id = p_id FOR UPDATE;
    IF receipt.actor_id <> actor OR receipt.payload IS DISTINCT FROM p_data THEN
        RAISE EXCEPTION 'Identificativo gia usato per una richiesta diversa.' USING ERRCODE = '22023';
    END IF;
    IF receipt.result IS NOT NULL THEN
        PERFORM 1 FROM public.tasks WHERE id = p_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'La lavorazione creata non esiste piu.' USING ERRCODE = '40001'; END IF;
        RETURN receipt.result;
    END IF;
    IF p_id IS NULL OR jsonb_typeof(p_data) IS DISTINCT FROM 'object'
       OR EXISTS (SELECT 1 FROM jsonb_object_keys(p_data) k WHERE k NOT IN
           ('titolo', 'descrizione', 'categoria', 'cliente_id', 'priorita', 'data_inizio',
           'scadenza', 'giornate', 'dipendenti', 'materiali', 'preventivi', 'parent_task_id',
           'visit_kind'))
       OR jsonb_typeof(p_data->'titolo') IS DISTINCT FROM 'string'
       OR jsonb_typeof(p_data->'descrizione') IS DISTINCT FROM 'string'
       OR jsonb_typeof(p_data->'categoria') IS DISTINCT FROM 'string'
       OR jsonb_typeof(p_data->'cliente_id') IS DISTINCT FROM 'string'
       OR length(btrim(coalesce(p_data->>'titolo', ''))) NOT BETWEEN 1 AND 255
       OR length(coalesce(p_data->>'descrizione', '')) > 10000
       OR length(coalesce(p_data->>'categoria', '')) > 100
       OR coalesce(p_data->>'priorita', '') NOT IN ('bassa', 'media', 'alta')
       OR coalesce(p_data->>'data_inizio', '') !~ '^\d{4}-\d{2}-\d{2}$'
       OR coalesce(p_data->>'scadenza', '') !~ '^\d{4}-\d{2}-\d{2}$' THEN
        RAISE EXCEPTION 'Dati della lavorazione non validi.' USING ERRCODE = '22023';
    END IF;
    first_date := (p_data->>'data_inizio')::date;
    last_date := (p_data->>'scadenza')::date;
    IF last_date < first_date OR last_date - first_date > 366 THEN
        RAISE EXCEPTION 'Intervallo date non valido.' USING ERRCODE = '22023';
    END IF;
    client := (p_data->>'cliente_id')::uuid;
    PERFORM 1 FROM public.clients WHERE id = client FOR KEY SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cliente non disponibile.' USING ERRCODE = '22023'; END IF;
    IF p_data ? 'parent_task_id' THEN
        IF jsonb_typeof(p_data->'parent_task_id') IS DISTINCT FROM 'string' THEN
            RAISE EXCEPTION 'Lavorazione madre non valida.' USING ERRCODE = '22023';
        END IF;
        parent := (p_data->>'parent_task_id')::uuid;
        PERFORM 1 FROM public.tasks WHERE id = parent AND client_id = client AND parent_task_id IS NULL
            AND lower(coalesce(stato, 'da_fare')) NOT IN ('annullato', 'annullata')
            AND (p_data->>'visit_kind' = 'maintenance'
                 OR lower(coalesce(stato, 'da_fare')) NOT IN ('completato', 'completata')) FOR SHARE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Lavorazione madre non disponibile per questo cliente.' USING ERRCODE = '22023'; END IF;
    END IF;
    IF jsonb_typeof(p_data->'preventivi') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_data->'preventivi') > 20 THEN
        RAISE EXCEPTION 'Preventivi non validi.' USING ERRCODE = '22023';
    END IF;
    IF p_data ? 'visit_kind' AND p_data->>'visit_kind' NOT IN ('initial', 'return', 'maintenance') THEN
        RAISE EXCEPTION 'Tipo visita non valido.' USING ERRCODE = '22023';
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(p_data->'preventivi') LOOP
        IF jsonb_typeof(item) <> 'string' THEN RAISE EXCEPTION 'Preventivo non valido.' USING ERRCODE = '22023'; END IF;
        quote := (item #>> '{}')::uuid;
        IF quote = ANY(quotes) THEN RAISE EXCEPTION 'Preventivo duplicato.' USING ERRCODE = '22023'; END IF;
        PERFORM 1 FROM public.preventivi WHERE id = quote AND cliente_id = client
            AND stato IN ('accettato', 'inviato', 'bozza') FOR SHARE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Preventivo non disponibile per questo cliente.' USING ERRCODE = '22023'; END IF;
        quotes := array_append(quotes, quote);
    END LOOP;
    IF jsonb_typeof(p_data->'dipendenti') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_data->'dipendenti') NOT BETWEEN 1 AND 50 THEN
        RAISE EXCEPTION 'Selezionare da 1 a 50 dipendenti.' USING ERRCODE = '22023';
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(p_data->'dipendenti') LOOP
        IF jsonb_typeof(item) <> 'string' THEN RAISE EXCEPTION 'Dipendente non valido.' USING ERRCODE = '22023'; END IF;
        uid := (item #>> '{}')::uuid;
        IF uid = ANY(users) THEN RAISE EXCEPTION 'Dipendente duplicato.' USING ERRCODE = '22023'; END IF;
        PERFORM 1 FROM public.users WHERE id = uid AND lower(ruolo) IN ('dipendente', 'tecnico', 'titolare', 'segreteria', 'esterno') FOR KEY SHARE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Dipendente non assegnabile.' USING ERRCODE = '22023'; END IF;
        users := array_append(users, uid);
    END LOOP;
    IF jsonb_typeof(p_data->'materiali') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_data->'materiali') > 200 THEN
        RAISE EXCEPTION 'Materiali non validi.' USING ERRCODE = '22023';
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(p_data->'materiali') LOOP
        IF jsonb_typeof(item) <> 'object'
           OR EXISTS (SELECT 1 FROM jsonb_object_keys(item) k WHERE k NOT IN ('component_id', 'quantita'))
           OR jsonb_typeof(item->'component_id') IS DISTINCT FROM 'string'
           OR jsonb_typeof(item->'quantita') IS DISTINCT FROM 'number'
           OR coalesce(item->>'quantita', '') !~ '^[1-9][0-9]{0,6}$' THEN
            RAISE EXCEPTION 'Quantita materiale non valida.' USING ERRCODE = '22023';
        END IF;
        product := (item->>'component_id')::uuid;
        IF product IS NULL OR product = ANY(products) THEN
            RAISE EXCEPTION 'Materiale non valido o duplicato.' USING ERRCODE = '22023';
        END IF;
        PERFORM 1 FROM public.components WHERE id = product AND deleted_at IS NULL FOR KEY SHARE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Materiale non disponibile.' USING ERRCODE = '22023'; END IF;
        products := array_append(products, product);
    END LOOP;
    IF jsonb_typeof(p_data->'giornate') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_data->'giornate') NOT BETWEEN 1 AND 367 THEN
        RAISE EXCEPTION 'Selezionare almeno una giornata.' USING ERRCODE = '22023';
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(p_data->'giornate') ORDER BY value->>'data' LOOP
        IF jsonb_typeof(item) <> 'object'
           OR EXISTS (SELECT 1 FROM jsonb_object_keys(item) k WHERE k NOT IN ('data', 'ora_inizio', 'ora_fine', 'giornata_intera'))
           OR jsonb_typeof(item->'data') IS DISTINCT FROM 'string'
           OR jsonb_typeof(item->'ora_inizio') IS DISTINCT FROM 'string'
           OR jsonb_typeof(item->'ora_fine') IS DISTINCT FROM 'string'
           OR coalesce(item->>'data', '') !~ '^\d{4}-\d{2}-\d{2}$'
           OR jsonb_typeof(item->'giornata_intera') IS DISTINCT FROM 'boolean' THEN
            RAISE EXCEPTION 'Giornata non valida.' USING ERRCODE = '22023';
        END IF;
        day_date := (item->>'data')::date;
        IF day_date < first_date OR day_date > last_date OR day_date = ANY(seen) THEN
            RAISE EXCEPTION 'Giornata fuori intervallo o duplicata.' USING ERRCODE = '22023';
        END IF;
        seen := array_append(seen, day_date);
        full_day := (item->>'giornata_intera')::boolean;
        start_time := CASE WHEN full_day THEN '08:00' ELSE coalesce(item->>'ora_inizio', '') END;
        end_time := CASE WHEN full_day THEN '17:00' ELSE coalesce(item->>'ora_fine', '') END;
        IF NOT (start_time = '' AND end_time = '') THEN
            IF start_time !~ '^([01]\d|2[0-3]):[0-5]\d$' OR end_time !~ '^([01]\d|2[0-3]):[0-5]\d$' OR end_time <= start_time THEN
                RAISE EXCEPTION 'Orario della giornata non valido.' USING ERRCODE = '22023';
            END IF;
            minutes := extract(epoch FROM (end_time::time - start_time::time))::integer / 60 - CASE WHEN full_day THEN 60 ELSE 0 END;
            hours := hours + greatest(minutes, 0) / 60.0;
        END IF;
        IF cardinality(seen) = 1 THEN first_start := nullif(start_time, ''); first_end := nullif(end_time, ''); END IF;
        days := days || jsonb_build_array(jsonb_build_object('data', day_date::text, 'ora_inizio', start_time,
            'ora_fine', end_time, 'giornata_intera', full_day, 'pausa_minuti', CASE WHEN full_day THEN 60 ELSE 0 END));
    END LOOP;
    IF hours > 999.99 THEN RAISE EXCEPTION 'Ore stimate superiori al limite.' USING ERRCODE = '22003'; END IF;
    INSERT INTO public.tasks(id, titolo, descrizione, categoria, client_id, assigned_user_id, assigned_team_id,
        priorita, data_inizio, scadenza, ora_inizio, ora_fine, giornate_json, ore_stimate, costo_stimato,
        stato, wizard_completed, progresso, created_by, parent_task_id, visit_kind)
    VALUES (p_id, btrim(p_data->>'titolo'), nullif(btrim(p_data->>'descrizione'), ''),
        nullif(btrim(p_data->>'categoria'), ''), client, users[1], NULL, p_data->>'priorita', first_date, last_date,
        first_start::time, first_end::time, days::text,         round(hours, 2), 0, 'da_fare', true, 0, actor, parent,
        coalesce(p_data->>'visit_kind', CASE WHEN parent IS NULL THEN 'initial' ELSE 'return' END))
    RETURNING * INTO created_task;
    INSERT INTO public.task_assignments(task_id, user_id, ruolo_assegnazione, ore_assegnate)
    SELECT p_id, u, 'membro', round(hours, 2) FROM unnest(users) u;
    FOR item IN SELECT value FROM jsonb_array_elements(p_data->'materiali') LOOP
        quantity := (item->>'quantita')::integer;
        INSERT INTO public.task_components(task_id, component_id, quantita)
        VALUES (p_id, (item->>'component_id')::uuid, quantity);
    END LOOP;
    IF cardinality(quotes) > 0 THEN
        INSERT INTO public.task_preventivi(task_id, preventivo_id)
        SELECT p_id, q FROM unnest(quotes) q;
        UPDATE public.tasks SET preventivo_id = quotes[1] WHERE id = p_id RETURNING * INTO created_task;
    END IF;
    -- Task and assignment triggers can enqueue multiple jobs for the same recipient.
    IF to_regclass('public.push_outbox') IS NOT NULL THEN
        EXECUTE $q$DELETE FROM public.push_outbox o WHERE o.entity_id = $1 AND o.kind = 'task'
            AND o.status = 'pending' AND o.attempts = 0 AND o.created_at = now()
            AND EXISTS (SELECT 1 FROM public.push_outbox x WHERE x.entity_id = o.entity_id
                AND x.kind = 'task' AND x.user_id = o.user_id AND x.status = 'pending'
                AND x.created_at = now() AND x.event_key < o.event_key)$q$ USING p_id;
    END IF;
    UPDATE public.admin_task_create_receipts SET result = to_jsonb(created_task) WHERE id = p_id;
    RETURN to_jsonb(created_task);
END;
$$;
REVOKE ALL ON FUNCTION public.admin_create_task(uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_create_task(uuid, jsonb) TO authenticated;
COMMIT;
