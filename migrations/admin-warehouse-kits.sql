-- Kit magazzino App amministratori: mutazioni atomiche eseguibili solo da service_role.
-- L'attore e verificato dal backend (accesso app + primo accesso) e ricontrollato qui.
-- Invarianti, compatibili con i trigger di produzione su kits/kit_items/movimenti_magazzino:
--  * kit in preparazione: un solo impegno attivo per prodotto pari alla somma delle righe;
--  * nessuna riga kit viene aggiornata in quantita (il trigger registrerebbe movimenti fisici):
--    le variazioni usano DELETE+INSERT con stesso id dopo aver annullato l'impegno;
--  * i cambi di stato e i movimenti fisici sono gestiti dalla migrazione
--    admin-warehouse-kit-lifecycle.sql, condivisa con il pannello web.
BEGIN;

CREATE TABLE IF NOT EXISTS public.admin_warehouse_kit_operations (
    id uuid PRIMARY KEY,
    actor_id uuid NOT NULL REFERENCES public.users(id),
    action text NOT NULL,
    result jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.admin_warehouse_kit_operations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_warehouse_kit_operations FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.admin_warehouse_kit_operations TO service_role;

CREATE OR REPLACE FUNCTION public.admin_kit_fail(p_status integer, p_message text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION '%', p_message USING ERRCODE = 'KT' || p_status::text;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_kit_uuid(p_value text, p_label text DEFAULT 'Identificativo')
RETURNS uuid LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    IF p_value IS NULL OR p_value !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        PERFORM public.admin_kit_fail(400, p_label || ' non valido.');
    END IF;
    RETURN p_value::uuid;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_kit_qty(p_value jsonb)
RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v text := p_value #>> '{}';
BEGIN
    IF p_value IS NULL OR jsonb_typeof(p_value) NOT IN ('number', 'string') OR v !~ '^[0-9]{1,6}(\.0+)?$'
        OR v::numeric < 1 OR v::numeric > 100000 THEN
        PERFORM public.admin_kit_fail(400, 'Quantita non valida: usare un numero intero da 1 a 100000.');
    END IF;
    RETURN v::numeric::integer;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_kit_serials(p_value jsonb)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE result text[] := '{}'; s text;
BEGIN
    IF p_value IS NULL OR jsonb_typeof(p_value) = 'null' THEN RETURN result; END IF;
    IF jsonb_typeof(p_value) <> 'array' OR jsonb_array_length(p_value) > 1000 THEN
        PERFORM public.admin_kit_fail(400, 'Elenco seriali non valido.');
    END IF;
    FOR s IN SELECT CASE WHEN jsonb_typeof(e) = 'string' THEN btrim(e #>> '{}') END FROM jsonb_array_elements(p_value) e LOOP
        IF s IS NULL OR s = '' OR length(s) > 100 THEN
            PERFORM public.admin_kit_fail(400, 'Ogni seriale deve essere un testo da 1 a 100 caratteri.');
        END IF;
        IF EXISTS (SELECT 1 FROM unnest(result) x WHERE lower(x) = lower(s)) THEN
            PERFORM public.admin_kit_fail(400, 'Seriale ripetuto: ' || s);
        END IF;
        result := result || s;
    END LOOP;
    RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_kit_text(p_data jsonb, p_key text, p_max integer, p_required boolean DEFAULT false)
RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v jsonb := p_data -> p_key; t text;
BEGIN
    IF v IS NOT NULL AND jsonb_typeof(v) NOT IN ('string', 'null') THEN
        PERFORM public.admin_kit_fail(400, 'Campo ' || p_key || ' non valido.');
    END IF;
    t := nullif(btrim(coalesce(v #>> '{}', '')), '');
    IF p_required AND t IS NULL THEN PERFORM public.admin_kit_fail(400, 'Campo ' || p_key || ' obbligatorio.'); END IF;
    IF length(t) > p_max THEN PERFORM public.admin_kit_fail(400, 'Campo ' || p_key || ': massimo ' || p_max || ' caratteri.'); END IF;
    RETURN t;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_kit_audit(p_kit uuid, p_actor uuid, p_operation text, p_description text,
    p_extra jsonb DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO public.kit_audit(kit_id, user_id, user_name, operation, description, extra_data)
    SELECT p_kit, p_actor, nullif(btrim(concat_ws(' ', u.nome, u.cognome)), ''), p_operation, p_description,
        coalesce(p_extra, '{}'::jsonb) || jsonb_build_object('origine', 'app_amministratori')
    FROM public.users u WHERE u.id = p_actor;
END;
$$;

-- Allinea gli impegni attivi del kit alle righe presenti (una riga attiva per prodotto).
CREATE OR REPLACE FUNCTION public.admin_kit_reconcile(p_kit uuid, p_actor uuid)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE k public.kits%ROWTYPE; r record; keep_id uuid;
BEGIN
    SELECT * INTO k FROM public.kits WHERE id = p_kit;
    IF k.stato = 'preparazione' THEN
        FOR r IN SELECT prodotto_id, sum(quantita) AS q FROM public.kit_items
            WHERE kit_id = p_kit AND deleted_at IS NULL AND prodotto_id IS NOT NULL GROUP BY prodotto_id LOOP
            SELECT id INTO keep_id FROM public.impegni_magazzino
                WHERE kit_id = p_kit AND prodotto_id = r.prodotto_id AND stato = 'attivo'
                ORDER BY created_at, id LIMIT 1;
            IF keep_id IS NULL THEN
                INSERT INTO public.impegni_magazzino(prodotto_id, quantita_impegnata, tipo_impegno, kit_id, stato, created_by, note)
                VALUES (r.prodotto_id, r.q, 'kit', p_kit, 'attivo', p_actor, 'Impegno automatico per kit ' || k.codice_kit);
            ELSE
                UPDATE public.impegni_magazzino SET quantita_impegnata = r.q,
                    note = 'Impegno automatico per kit ' || k.codice_kit
                WHERE id = keep_id AND quantita_impegnata IS DISTINCT FROM r.q;
                UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
                WHERE kit_id = p_kit AND prodotto_id = r.prodotto_id AND stato = 'attivo' AND id <> keep_id;
            END IF;
        END LOOP;
        UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
        WHERE kit_id = p_kit AND stato = 'attivo' AND prodotto_id NOT IN (
            SELECT prodotto_id FROM public.kit_items
            WHERE kit_id = p_kit AND deleted_at IS NULL AND prodotto_id IS NOT NULL);
    ELSIF k.stato IS DISTINCT FROM 'consegnato' THEN
        UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
        WHERE kit_id = p_kit AND stato = 'attivo';
    END IF;
END;
$$;

-- Disponibilita libera di un prodotto escludendo gli impegni del kit indicato.
CREATE OR REPLACE FUNCTION public.admin_kit_free(p_product uuid, p_kit uuid)
RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT coalesce((SELECT quantita_disponibile FROM public.components WHERE id = p_product), 0)
        - coalesce((SELECT sum(quantita_impegnata) FROM public.impegni_magazzino
            WHERE prodotto_id = p_product AND stato = 'attivo' AND kit_id IS DISTINCT FROM p_kit), 0);
$$;

CREATE OR REPLACE FUNCTION public.admin_kit_lock_products(p_ids uuid[])
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM 1 FROM public.components WHERE id = ANY(p_ids) ORDER BY id FOR UPDATE;
END;
$$;

-- Riga d'ordine fornitore per componenti mancanti (ordine 'da_ordinare' del fornitore, creato se assente).
-- Il web riusa anche ordini 'ordinato'/'in_transito' gia inviati al fornitore: qui non vengono mai modificati
-- (quantita non comunicate al fornitore e ricezioni incoerenti); sono solo segnalati in 'sent_orders'.
CREATE OR REPLACE FUNCTION public.admin_kit_supplier_order(p_kit uuid, p_actor uuid, p_product uuid, p_qty numeric)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE c public.components%ROWTYPE; k public.kits%ROWTYPE; f record; order_id uuid; line_id uuid;
    created boolean := false; price numeric; sent jsonb;
BEGIN
    SELECT * INTO c FROM public.components WHERE id = p_product;
    SELECT * INTO k FROM public.kits WHERE id = p_kit;
    SELECT id, ragione_sociale, email, telefono INTO f FROM public.fornitori
        WHERE id = coalesce(c.fornitore_id, c.fornitore_preferito_id) FOR UPDATE;
    IF f.id IS NULL THEN RETURN jsonb_build_object('order_id', NULL, 'created', false, 'sent_orders', '[]'::jsonb); END IF;
    SELECT coalesce(jsonb_agg(o.numero ORDER BY o.created_at DESC, o.id), '[]') INTO sent FROM public.ordini_fornitore o
        WHERE o.fornitore_id = f.id AND o.stato IN ('ordinato', 'in_transito');
    SELECT id INTO order_id FROM public.ordini_fornitore
        WHERE fornitore_id = f.id AND stato = 'da_ordinare' ORDER BY created_at DESC, id LIMIT 1 FOR UPDATE;
    IF order_id IS NULL THEN
        INSERT INTO public.ordini_fornitore(numero, fornitore_id, fornitore_nome, fornitore_email, fornitore_telefono,
            oggetto, descrizione, data_ordine, stato, totale_ordine, created_by)
        VALUES ('ORD-KIT-' || to_char(now(), 'YYYYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10)),
            f.id, f.ragione_sociale, f.email, f.telefono, 'Ordine automatico per Kit ' || k.codice_kit,
            'Componenti mancanti per il kit ' || k.codice_kit || ' - ' || k.nome_kit,
            current_date, 'da_ordinare', 0, p_actor)
        RETURNING id INTO order_id;
        created := true;
    ELSE
        UPDATE public.ordini_fornitore SET updated_at = now(),
            descrizione = concat_ws(E'\n', nullif(descrizione, ''), 'Componenti mancanti per il kit ' || k.codice_kit || ' - ' || k.nome_kit)
        WHERE id = order_id AND position(k.codice_kit IN coalesce(descrizione, '')) = 0;
    END IF;
    price := coalesce(c.prezzo_acquisto, 0);
    SELECT id INTO line_id FROM public.ordini_fornitore_items
        WHERE ordine_id = order_id AND prodotto_id = p_product AND coalesce(stato, 'da_ricevere') = 'da_ricevere'
        ORDER BY created_at, id LIMIT 1 FOR UPDATE;
    IF line_id IS NULL THEN
        INSERT INTO public.ordini_fornitore_items(ordine_id, prodotto_id, codice, descrizione, um,
            quantita_ordinata, prezzo_acquisto, importo, stato)
        VALUES (order_id, p_product, c.codice, coalesce(nullif(c.nome, ''), c.codice, 'Componente'),
            coalesce(c.um, c.unita_misura, 'pz'), p_qty, price, round(p_qty * price, 2), 'da_ricevere');
    ELSE
        UPDATE public.ordini_fornitore_items SET quantita_ordinata = quantita_ordinata + p_qty,
            importo = round((quantita_ordinata + p_qty) * prezzo_acquisto, 2)
        WHERE id = line_id;
    END IF;
    UPDATE public.ordini_fornitore SET totale_ordine = (
        SELECT coalesce(sum(importo), 0) FROM public.ordini_fornitore_items WHERE ordine_id = order_id)
    WHERE id = order_id;
    RETURN jsonb_build_object('order_id', order_id, 'created', created, 'sent_orders', sent);
END;
$$;

-- Sostituisce una riga kit con la stessa identita senza attivare movimenti fisici dei trigger legacy.
CREATE OR REPLACE FUNCTION public.admin_kit_replace_item(p_item public.kit_items, p_qty numeric,
    p_missing numeric, p_serials text[])
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
    WHERE kit_id = p_item.kit_id AND prodotto_id = p_item.prodotto_id AND stato = 'attivo';
    DELETE FROM public.kit_items WHERE id = p_item.id;
    INSERT INTO public.kit_items(id, kit_id, prodotto_id, quantita, prodotto_nome, prodotto_codice, prodotto_barcode,
        aggiunto_da, aggiunto_il, quantita_mancante, seriali)
    VALUES (p_item.id, p_item.kit_id, p_item.prodotto_id, p_qty, p_item.prodotto_nome, p_item.prodotto_codice,
        p_item.prodotto_barcode, p_item.aggiunto_da, p_item.aggiunto_il, greatest(p_missing, 0), p_serials);
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_kit_check_serials(p_kit uuid, p_product uuid, p_exclude uuid, p_serials text[])
RETURNS void LANGUAGE plpgsql AS $$
DECLARE dup text;
BEGIN
    SELECT s INTO dup FROM unnest(p_serials) s WHERE EXISTS (
        SELECT 1 FROM public.kit_items ki, unnest(coalesce(ki.seriali, '{}')) x
        WHERE ki.kit_id = p_kit AND ki.prodotto_id = p_product AND ki.deleted_at IS NULL
          AND ki.id IS DISTINCT FROM p_exclude AND lower(x) = lower(s)) LIMIT 1;
    IF dup IS NOT NULL THEN PERFORM public.admin_kit_fail(409, 'Seriale gia presente nel kit: ' || dup); END IF;
END;
$$;

-- Aggiunge prodotti (unendo righe dello stesso prodotto); gestisce mancanze e ordini fornitore.
CREATE OR REPLACE FUNCTION public.admin_kit_add(p_kit uuid, p_actor uuid, p_items jsonb, p_allow boolean, p_source text)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE k public.kits%ROWTYPE; e jsonb; pid uuid; req jsonb := '{}'; r record; c public.components%ROWTYPE;
    it public.kit_items%ROWTYPE; current_total numeric; free numeric; added numeric; serials text[];
    shortages jsonb := '[]'; orders jsonb := '[]'; created integer := 0; no_supplier jsonb := '[]'; o jsonb;
    lines integer := 0; sent jsonb := '[]'; sent_number jsonb;
BEGIN
    SELECT * INTO k FROM public.kits WHERE id = p_kit;
    IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0
        OR jsonb_array_length(p_items) > 200 THEN
        PERFORM public.admin_kit_fail(400, 'Indicare da 1 a 200 prodotti da aggiungere.');
    END IF;
    FOR e IN SELECT * FROM jsonb_array_elements(p_items) LOOP
        IF jsonb_typeof(e) <> 'object' THEN PERFORM public.admin_kit_fail(400, 'Riga prodotto non valida.'); END IF;
        pid := public.admin_kit_uuid(e ->> 'prodotto_id', 'Prodotto');
        serials := public.admin_kit_serials(e -> 'seriali');
        req := jsonb_set(req, ARRAY[pid::text], jsonb_build_object(
            'q', coalesce((req -> pid::text ->> 'q')::numeric, 0) + public.admin_kit_qty(e -> 'quantita'),
            's', coalesce(req -> pid::text -> 's', '[]'::jsonb) || to_jsonb(serials)));
    END LOOP;
    PERFORM public.admin_kit_lock_products(ARRAY(SELECT key::uuid FROM jsonb_object_keys(req) key));
    -- Prima verifica tutto, poi scrive: nessuna scrittura parziale.
    FOR r IN SELECT key::uuid AS pid, (value ->> 'q')::numeric AS q, value -> 's' AS s FROM jsonb_each(req) LOOP
        SELECT * INTO c FROM public.components WHERE id = r.pid;
        IF c.id IS NULL OR c.deleted_at IS NOT NULL OR coalesce(c.stato, 'attivo') <> 'attivo' THEN
            PERFORM public.admin_kit_fail(404, 'Prodotto non trovato o non attivo. Aggiornare il catalogo.');
        END IF;
        serials := ARRAY(SELECT jsonb_array_elements_text(r.s));
        IF (SELECT count(DISTINCT lower(x)) FROM unnest(serials) x) <> cardinality(serials) THEN
            PERFORM public.admin_kit_fail(400, 'Seriali ripetuti per ' || c.nome || '.');
        END IF;
        PERFORM public.admin_kit_check_serials(p_kit, r.pid, NULL, serials);
        SELECT coalesce(sum(quantita), 0) INTO current_total FROM public.kit_items
            WHERE kit_id = p_kit AND prodotto_id = r.pid AND deleted_at IS NULL;
        IF cardinality(serials) > 0 AND cardinality(serials) + (SELECT coalesce(sum(cardinality(seriali)), 0)
            FROM public.kit_items WHERE kit_id = p_kit AND prodotto_id = r.pid AND deleted_at IS NULL) > current_total + r.q THEN
            PERFORM public.admin_kit_fail(400, 'Seriali superiori alla quantita per ' || c.nome || '.');
        END IF;
        free := greatest(public.admin_kit_free(r.pid, p_kit), 0);
        added := greatest(current_total + r.q - free, 0) - greatest(current_total - free, 0);
        IF added > 0 THEN
            shortages := shortages || jsonb_build_object('prodotto_id', r.pid, 'nome', c.nome, 'codice', c.codice,
                'richiesto', r.q, 'disponibile', greatest(free - current_total, 0), 'mancante', added);
        END IF;
    END LOOP;
    IF jsonb_array_length(shortages) > 0 AND NOT coalesce(p_allow, false) THEN
        RAISE EXCEPTION '%', 'Disponibilita insufficiente: ' || (SELECT string_agg((x ->> 'nome') || ' mancano ' || (x ->> 'mancante'), '; ')
            FROM jsonb_array_elements(shortages) x) || '. Confermare per aggiungere comunque e ordinare.'
            USING ERRCODE = 'KT409', DETAIL = shortages::text;
    END IF;
    FOR r IN SELECT key::uuid AS pid, (value ->> 'q')::numeric AS q, value -> 's' AS s FROM jsonb_each(req) ORDER BY key LOOP
        SELECT * INTO c FROM public.components WHERE id = r.pid;
        serials := ARRAY(SELECT jsonb_array_elements_text(r.s));
        added := coalesce((SELECT (x ->> 'mancante')::numeric FROM jsonb_array_elements(shortages) x
            WHERE x ->> 'prodotto_id' = r.pid::text), 0);
        SELECT * INTO it FROM public.kit_items WHERE kit_id = p_kit AND prodotto_id = r.pid AND deleted_at IS NULL
            ORDER BY aggiunto_il, id LIMIT 1 FOR UPDATE;
        IF it.id IS NOT NULL THEN
            PERFORM public.admin_kit_replace_item(it, it.quantita + r.q, coalesce(it.quantita_mancante, 0) + added,
                coalesce(it.seriali, '{}') || serials);
        ELSE
            INSERT INTO public.kit_items(kit_id, prodotto_id, quantita, prodotto_nome, prodotto_codice, prodotto_barcode,
                aggiunto_da, quantita_mancante, seriali)
            VALUES (p_kit, r.pid, r.q, coalesce(nullif(c.nome, ''), c.descrizione), c.codice, c.barcode, p_actor, added, serials);
        END IF;
        lines := lines + 1;
        IF added > 0 THEN
            o := public.admin_kit_supplier_order(p_kit, p_actor, r.pid, added);
            IF o ->> 'order_id' IS NULL THEN no_supplier := no_supplier || to_jsonb(c.nome);
            ELSE
                IF NOT orders ? (o ->> 'order_id') THEN orders := orders || to_jsonb(o ->> 'order_id'); END IF;
                IF (o ->> 'created')::boolean THEN created := created + 1; END IF;
                FOR sent_number IN SELECT * FROM jsonb_array_elements(coalesce(o -> 'sent_orders', '[]')) LOOP
                    IF NOT sent @> jsonb_build_array(sent_number) THEN sent := sent || jsonb_build_array(sent_number); END IF;
                END LOOP;
            END IF;
        END IF;
    END LOOP;
    PERFORM public.admin_kit_reconcile(p_kit, p_actor);
    PERFORM public.admin_kit_audit(p_kit, p_actor, 'admin_components_added',
        lines || ' prodotti aggiunti (' || coalesce(p_source, 'manuale') || ')',
        jsonb_build_object('items', req, 'shortages', shortages));
    RETURN jsonb_build_object('lines', lines, 'shortages', shortages, 'supplier_orders', orders,
        'orders_created', created, 'without_supplier', no_supplier, 'sent_orders', sent,
        'returned_to_preparation', false);
END;
$$;

-- Righe da ordine interno: rilette sotto lock dal database. Le giacenze di produzione sono intere:
-- una quantita sorgente frazionaria viene rifiutata (mai arrotondata) prima di qualsiasi scrittura.
CREATE OR REPLACE FUNCTION public.admin_kit_order_items(p_order uuid, p_lines jsonb)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE o record; l record; e jsonb; lid uuid; q integer; pid uuid; label text; seen uuid[] := '{}'; items jsonb := '[]';
BEGIN
    SELECT id, stato, coalesce(numero, codice_ordine) AS numero INTO o FROM public.ordini_interni WHERE id = p_order FOR SHARE;
    IF o.id IS NULL THEN PERFORM public.admin_kit_fail(404, 'Ordine interno non trovato.'); END IF;
    IF o.stato = 'annullato' THEN PERFORM public.admin_kit_fail(409, 'Ordine interno annullato.'); END IF;
    IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) = 0 OR jsonb_array_length(p_lines) > 500 THEN
        PERFORM public.admin_kit_fail(400, 'Indicare da 1 a 500 righe dell''ordine interno.');
    END IF;
    FOR e IN SELECT * FROM jsonb_array_elements(p_lines) LOOP
        IF jsonb_typeof(e) <> 'object' THEN PERFORM public.admin_kit_fail(400, 'Riga ordine non valida.'); END IF;
        lid := public.admin_kit_uuid(e ->> 'line_id', 'Riga ordine');
        IF lid = ANY(seen) THEN PERFORM public.admin_kit_fail(400, 'Riga ordine ripetuta.'); END IF;
        seen := seen || lid;
        SELECT * INTO l FROM public.ordini_interni_items WHERE id = lid AND ordine_id = p_order FOR SHARE;
        IF l.id IS NULL THEN PERFORM public.admin_kit_fail(404, 'Riga non piu presente nell''ordine interno. Ricaricare l''ordine.'); END IF;
        label := coalesce(nullif(l.codice, ''), nullif(l.descrizione, ''), 'riga');
        IF l.quantita IS NULL OR l.quantita <= 0 THEN
            PERFORM public.admin_kit_fail(400, 'Riga ' || label || ': quantita ordine non valida.');
        END IF;
        IF l.quantita <> trunc(l.quantita) THEN
            PERFORM public.admin_kit_fail(400, 'Riga ' || label || ': quantita ' || l.quantita::text
                || ' frazionaria non compatibile con le giacenze intere del magazzino. Correggere l''ordine interno: nessuna riga aggiunta.');
        END IF;
        q := public.admin_kit_qty(e -> 'quantita');
        IF q > l.quantita THEN
            PERFORM public.admin_kit_fail(400, 'Riga ' || label || ': richiesti ' || q || ' oltre la quantita ordinata ' || l.quantita::integer || '.');
        END IF;
        pid := l.prodotto_id;
        IF pid IS NULL AND nullif(btrim(l.codice), '') IS NOT NULL THEN
            IF (SELECT count(*) FROM public.components c WHERE lower(c.codice) = lower(btrim(l.codice)) AND c.deleted_at IS NULL) = 1 THEN
                SELECT c.id INTO pid FROM public.components c WHERE lower(c.codice) = lower(btrim(l.codice)) AND c.deleted_at IS NULL;
            END IF;
        END IF;
        IF pid IS NULL THEN PERFORM public.admin_kit_fail(400, 'Riga ' || label || ' senza prodotto di magazzino: crearlo o collegarlo prima.'); END IF;
        items := items || jsonb_build_object('prodotto_id', pid, 'quantita', q);
    END LOOP;
    RETURN items;
END;
$$;

-- Lavorazione da kit: stessi campi/relazioni del wizard web (tasks + task_assignments + task_preventivi, kit_id).
-- I materiali restano impegnati dal kit: nessuna riga task_components (creerebbe un secondo impegno).
-- Notifiche lavorazione: i trigger di produzione unified_firebase_push (tasks/task_assignments) accodano gia in push_outbox,
-- nella stessa transazione, un job per ogni INSERT/UPDATE e destinatario; il dispatch esterno e asincrono (pg_net + cron con retry)
-- e non puo annullare la lavorazione. Qui nessun invio aggiuntivo: si riducono a uno per destinatario i job ancora pendenti
-- creati da questa stessa transazione per la nuova lavorazione e si riporta chi non sara notificato.
CREATE OR REPLACE FUNCTION public.admin_kit_task_notifications(p_task uuid, p_users uuid[])
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE enabled boolean; queued uuid[]; missing text[];
BEGIN
    IF to_regclass('public.push_outbox') IS NULL OR to_regclass('public.push_settings') IS NULL THEN
        RETURN jsonb_build_object('disponibili', false, 'accodate', 0);
    END IF;
    EXECUTE 'SELECT coalesce((SELECT enabled FROM public.push_settings WHERE singleton), false)' INTO enabled;
    IF NOT enabled THEN RETURN jsonb_build_object('disponibili', true, 'attive', false, 'accodate', 0); END IF;
    EXECUTE $q$DELETE FROM public.push_outbox o WHERE o.entity_id = $1 AND o.kind = 'task' AND o.status = 'pending'
        AND o.attempts = 0 AND o.created_at = now() AND EXISTS (SELECT 1 FROM public.push_outbox x
            WHERE x.entity_id = o.entity_id AND x.kind = 'task' AND x.user_id = o.user_id AND x.status = 'pending'
              AND x.created_at = now() AND x.event_key < o.event_key)$q$ USING p_task;
    EXECUTE $q$SELECT coalesce(array_agg(DISTINCT user_id), '{}') FROM public.push_outbox
        WHERE entity_id = $1 AND kind = 'task' AND status = 'pending'$q$ INTO queued USING p_task;
    SELECT coalesce(array_agg(btrim(concat_ws(' ', u.nome, u.cognome)) ORDER BY u.nome), '{}') INTO missing
        FROM public.users u WHERE u.id = ANY(p_users) AND NOT u.id = ANY(queued);
    RETURN jsonb_build_object('disponibili', true, 'attive', true, 'accodate', cardinality(queued), 'non_notificati', to_jsonb(missing));
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_kit_create_task(p_kit uuid, p_actor uuid, p_data jsonb)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE k public.kits%ROWTYPE; client uuid; priority text; start_date date; due date; e jsonb; d date; s text; f text;
    full_day boolean; days json[] := '{}'; seen date[] := '{}'; hours numeric := 0; first_start text; first_end text;
    users uuid[] := '{}'; uid uuid; quotes uuid[] := '{}'; qid uuid; parent uuid; t public.tasks%ROWTYPE; minutes integer; notices jsonb;
BEGIN
    SELECT * INTO k FROM public.kits WHERE id = p_kit;
    IF k.stato = 'eliminato' THEN PERFORM public.admin_kit_fail(409, 'Kit eliminato: ripristinarlo prima di creare una lavorazione.'); END IF;
    client := public.admin_kit_uuid(p_data ->> 'cliente_id', 'Cliente');
    IF NOT EXISTS (SELECT 1 FROM public.clients WHERE id = client) THEN PERFORM public.admin_kit_fail(400, 'Seleziona un cliente esistente.'); END IF;
    priority := coalesce(public.admin_kit_text(p_data, 'priorita', 10), 'media');
    IF priority NOT IN ('bassa', 'media', 'alta') THEN PERFORM public.admin_kit_fail(400, 'Priorita non valida.'); END IF;
    IF coalesce(p_data ->> 'data_inizio', '') !~ '^\d{4}-\d{2}-\d{2}$' OR coalesce(p_data ->> 'scadenza', '') !~ '^\d{4}-\d{2}-\d{2}$' THEN
        PERFORM public.admin_kit_fail(400, 'Inserisci data di inizio e scadenza.');
    END IF;
    start_date := (p_data ->> 'data_inizio')::date; due := (p_data ->> 'scadenza')::date;
    IF due < start_date OR due - start_date > 366 THEN PERFORM public.admin_kit_fail(400, 'Intervallo date non valido (massimo un anno).'); END IF;
    IF jsonb_typeof(p_data -> 'giornate') IS DISTINCT FROM 'array' OR jsonb_array_length(p_data -> 'giornate') = 0 THEN
        PERFORM public.admin_kit_fail(400, 'La lavorazione deve avere almeno una giornata.');
    END IF;
    FOR e IN SELECT x FROM jsonb_array_elements(p_data -> 'giornate') x ORDER BY x ->> 'data' LOOP
        IF jsonb_typeof(e) <> 'object' OR coalesce(e ->> 'data', '') !~ '^\d{4}-\d{2}-\d{2}$' THEN
            PERFORM public.admin_kit_fail(400, 'Giornata non valida.');
        END IF;
        d := (e ->> 'data')::date;
        IF d < start_date OR d > due THEN PERFORM public.admin_kit_fail(400, 'Giornata ' || d || ' fuori dall''intervallo.'); END IF;
        IF d = ANY(seen) THEN PERFORM public.admin_kit_fail(400, 'Giornata ' || d || ' ripetuta.'); END IF;
        seen := seen || d;
        full_day := coalesce((e ->> 'giornata_intera')::boolean, false);
        s := CASE WHEN full_day THEN '08:00' ELSE coalesce(e ->> 'ora_inizio', '') END;
        f := CASE WHEN full_day THEN '17:00' ELSE coalesce(e ->> 'ora_fine', '') END;
        IF NOT (s = '' AND f = '') THEN
            IF s !~ '^([01]\d|2[0-3]):[0-5]\d$' OR f !~ '^([01]\d|2[0-3]):[0-5]\d$' OR f <= s THEN
                PERFORM public.admin_kit_fail(400, 'Orari non validi per il ' || d || ': ora fine successiva all''ora inizio.');
            END IF;
            minutes := (split_part(f, ':', 1)::integer * 60 + split_part(f, ':', 2)::integer)
                - (split_part(s, ':', 1)::integer * 60 + split_part(s, ':', 2)::integer) - CASE WHEN full_day THEN 60 ELSE 0 END;
            hours := hours + greatest(minutes, 0) / 60.0;
        END IF;
        IF cardinality(days) = 0 THEN first_start := nullif(s, ''); first_end := nullif(f, ''); END IF;
        days := days || json_build_object('data', d::text, 'ora_inizio', s, 'ora_fine', f, 'giornata_intera', full_day,
            'pausa_minuti', CASE WHEN full_day THEN 60 ELSE 0 END);
    END LOOP;
    IF jsonb_typeof(p_data -> 'dipendenti') IS DISTINCT FROM 'array' OR jsonb_array_length(p_data -> 'dipendenti') = 0
        OR jsonb_array_length(p_data -> 'dipendenti') > 50 THEN
        PERFORM public.admin_kit_fail(400, 'Seleziona almeno un dipendente.');
    END IF;
    FOR e IN SELECT * FROM jsonb_array_elements(p_data -> 'dipendenti') LOOP
        uid := public.admin_kit_uuid(e #>> '{}', 'Dipendente');
        IF uid = ANY(users) THEN PERFORM public.admin_kit_fail(400, 'Dipendente ripetuto.'); END IF;
        -- Come il wizard web: qualsiasi stato utente; l'assegnazione non modifica accessi o credenziali.
        IF NOT EXISTS (SELECT 1 FROM public.users WHERE id = uid
            AND lower(ruolo) IN ('dipendente', 'tecnico', 'titolare', 'segreteria', 'esterno')) THEN
            PERFORM public.admin_kit_fail(400, 'Dipendente non assegnabile.');
        END IF;
        users := users || uid;
    END LOOP;
    IF p_data ->> 'parent_task_id' IS NOT NULL THEN
        parent := public.admin_kit_uuid(p_data ->> 'parent_task_id', 'Lavorazione collegata');
        IF NOT EXISTS (SELECT 1 FROM public.tasks WHERE id = parent AND parent_task_id IS NULL AND client_id = client
            AND coalesce(stato, 'da_fare') NOT IN ('completato', 'annullato')) THEN
            PERFORM public.admin_kit_fail(400, 'Lavorazione collegata non valida per il cliente.');
        END IF;
    END IF;
    IF p_data -> 'preventivi' IS NOT NULL AND jsonb_typeof(p_data -> 'preventivi') <> 'null' THEN
        IF jsonb_typeof(p_data -> 'preventivi') <> 'array' OR jsonb_array_length(p_data -> 'preventivi') > 20 THEN
            PERFORM public.admin_kit_fail(400, 'Preventivi non validi.');
        END IF;
        FOR e IN SELECT * FROM jsonb_array_elements(p_data -> 'preventivi') LOOP
            qid := public.admin_kit_uuid(e #>> '{}', 'Preventivo');
            IF qid = ANY(quotes) THEN CONTINUE; END IF;
            IF NOT EXISTS (SELECT 1 FROM public.preventivi WHERE id = qid AND cliente_id = client AND stato IN ('accettato', 'inviato', 'bozza')) THEN
                PERFORM public.admin_kit_fail(400, 'Preventivo non collegabile a questo cliente.');
            END IF;
            quotes := quotes || qid;
        END LOOP;
    END IF;
    INSERT INTO public.tasks(titolo, descrizione, client_id, assigned_user_id, assigned_team_id, priorita, scadenza, data_inizio,
        ora_inizio, ora_fine, giornate_json, categoria, ore_stimate, costo_stimato, stato, wizard_completed, progresso,
        note_progresso, parent_task_id, kit_id, created_by)
    VALUES (public.admin_kit_text(p_data, 'titolo', 255, true), public.admin_kit_text(p_data, 'descrizione', 10000), client, users[1], NULL,
        priority, due, start_date, first_start::time, first_end::time, array_to_json(days)::text,
        public.admin_kit_text(p_data, 'categoria', 100), round(hours, 2), 0, 'da_fare', true, 0, NULL, parent, k.id, p_actor)
    RETURNING * INTO t;
    INSERT INTO public.task_assignments(task_id, user_id, ruolo_assegnazione, ore_assegnate)
    SELECT t.id, u, 'membro', round(hours, 2) FROM unnest(users) u;
    IF cardinality(quotes) > 0 THEN
        INSERT INTO public.task_preventivi(task_id, preventivo_id) SELECT t.id, q FROM unnest(quotes) q;
        -- Come il web: preventivo_id impostato dopo l'inserimento (il trigger di trasferimento impegni e solo AFTER INSERT).
        UPDATE public.tasks SET preventivo_id = quotes[1] WHERE id = t.id;
    END IF;
    notices := public.admin_kit_task_notifications(t.id, users);
    PERFORM public.admin_kit_audit(k.id, p_actor, 'admin_task_created',
        'Lavorazione ' || coalesce(t.codice_lavorazione, t.titolo) || ' creata dal kit', jsonb_build_object('task_id', t.id));
    RETURN jsonb_build_object('task_id', t.id, 'codice_lavorazione', t.codice_lavorazione, 'titolo', t.titolo,
        'ore_stimate', round(hours, 2), 'dipendenti', cardinality(users), 'notifiche', notices);
END;
$$;

-- Evidenza di scarico per riapertura/eliminazione di un kit consegnato. Solo gli scarichi nativi (marcatore [kit:<id>])
-- vengono reintegrati: consegne legacy/app dipendente aggiornano solo lo stato e non scaricano giacenza, quindi nulla rientra.
-- Movimenti negativi non nativi che citano il codice kit rendono ambiguo il caso: errore di riconciliazione, nessuna scrittura.
CREATE OR REPLACE FUNCTION public.admin_kit_delivery_evidence(p_kit uuid)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE k public.kits%ROWTYPE; marker text; pattern text; ambiguous integer; native jsonb;
BEGIN
    SELECT * INTO k FROM public.kits WHERE id = p_kit;
    marker := '[kit:' || k.id || ']';
    pattern := '(^|[^A-Za-z0-9-])' || regexp_replace(k.codice_kit, '([^A-Za-z0-9])', '\\\1', 'g') || '($|[^A-Za-z0-9-])';
    SELECT count(*) INTO ambiguous FROM public.movimenti_magazzino
        WHERE quantita < 0 AND coalesce(causale, '') ~* pattern AND position(marker IN coalesce(causale, '')) = 0;
    IF ambiguous > 0 THEN
        PERFORM public.admin_kit_fail(409, 'Kit ' || k.codice_kit || ': trovati ' || ambiguous
            || ' scarichi di magazzino non registrati dall''app. Riconciliare manualmente le giacenze prima di riaprire o eliminare il kit.');
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('prodotto_id', prodotto_id, 'quantita', outstanding) ORDER BY prodotto_id), '[]') INTO native
    FROM (SELECT prodotto_id, -sum(quantita) AS outstanding FROM public.movimenti_magazzino
        WHERE position(marker IN coalesce(causale, '')) > 0 AND tipo_movimento IN ('scarico', 'reintegro')
        GROUP BY prodotto_id HAVING -sum(quantita) > 0) x;
    RETURN native;
END;
$$;

-- Ricalcola mancanze dell'intero kit prima di riattivare impegni (ripristino/riattivazione).
CREATE OR REPLACE FUNCTION public.admin_kit_require_free(p_kit uuid, p_actor uuid, p_allow boolean)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r record; shortages jsonb := '[]'; first_id uuid; previous numeric; o jsonb; nome text;
BEGIN
    PERFORM public.admin_kit_lock_products(ARRAY(SELECT DISTINCT prodotto_id FROM public.kit_items
        WHERE kit_id = p_kit AND deleted_at IS NULL AND prodotto_id IS NOT NULL));
    FOR r IN SELECT prodotto_id, sum(quantita) AS q, sum(coalesce(quantita_mancante, 0)) AS m FROM public.kit_items
        WHERE kit_id = p_kit AND deleted_at IS NULL AND prodotto_id IS NOT NULL GROUP BY prodotto_id ORDER BY prodotto_id LOOP
        previous := greatest(r.q - greatest(public.admin_kit_free(r.prodotto_id, p_kit), 0), 0);
        IF previous > 0 THEN
            SELECT c.nome INTO nome FROM public.components c WHERE c.id = r.prodotto_id;
            shortages := shortages || jsonb_build_object('prodotto_id', r.prodotto_id, 'nome', nome, 'mancante', previous);
        END IF;
        IF previous > 0 AND NOT coalesce(p_allow, false) THEN CONTINUE; END IF;
        SELECT id INTO first_id FROM public.kit_items WHERE kit_id = p_kit AND prodotto_id = r.prodotto_id
            AND deleted_at IS NULL ORDER BY aggiunto_il, id LIMIT 1;
        UPDATE public.kit_items SET quantita_mancante = CASE WHEN id = first_id THEN previous ELSE 0 END
        WHERE kit_id = p_kit AND prodotto_id = r.prodotto_id AND deleted_at IS NULL;
        IF previous > r.m THEN
            o := public.admin_kit_supplier_order(p_kit, p_actor, r.prodotto_id, previous - r.m);
        END IF;
    END LOOP;
    IF jsonb_array_length(shortages) > 0 AND NOT coalesce(p_allow, false) THEN
        RAISE EXCEPTION '%', 'Disponibilita insufficiente per riattivare il kit: ' ||
            (SELECT string_agg((x ->> 'nome') || ' mancano ' || (x ->> 'mancante'), '; ') FROM jsonb_array_elements(shortages) x) ||
            '. Confermare per riattivare comunque con componenti mancanti.' USING ERRCODE = 'KT409', DETAIL = shortages::text;
    END IF;
    RETURN shortages;
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_warehouse_kit(p_actor uuid, p_action text, p_data jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
    actor public.users%ROWTYPE; actor_name text; request_id uuid; prior record; result jsonb;
    k public.kits%ROWTYPE; it public.kit_items%ROWTYPE; v_kit uuid; target text; tipo text;
    qty integer; serials text[]; free numeric; total numeric; added numeric; missing numeric;
    r record; snapshot jsonb; ids uuid[]; marker text; lat numeric; lng numeric; shortages jsonb := '[]';
    product public.components%ROWTYPE; v_code text; v_barcode text; info jsonb; previous text; returned jsonb := '[]';
    v_items jsonb; v_source text;
BEGIN
    IF p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN PERFORM public.admin_kit_fail(400, 'Dati non validi.'); END IF;
    SELECT * INTO actor FROM public.users WHERE id = p_actor;
    IF actor.id IS NULL OR lower(coalesce(actor.stato, '')) <> 'attivo' OR coalesce(actor.first_login, false)
        OR NOT EXISTS (SELECT 1 FROM public.admin_app_access a WHERE a.user_id = actor.id AND a.enabled) THEN
        RAISE EXCEPTION 'Operazione non autorizzata.' USING ERRCODE = '42501';
    END IF;
    actor_name := nullif(btrim(concat_ws(' ', actor.nome, actor.cognome)), '');
    PERFORM set_config('app.admin_kit_actor', p_actor::text, true);
    request_id := public.admin_kit_uuid(p_data ->> 'requestId', 'Richiesta');
    PERFORM pg_advisory_xact_lock(hashtextextended('admin_warehouse_kit:' || request_id::text, 0));
    SELECT * INTO prior FROM public.admin_warehouse_kit_operations WHERE id = request_id;
    IF prior.id IS NOT NULL THEN
        IF prior.actor_id <> p_actor OR prior.action <> p_action THEN
            PERFORM public.admin_kit_fail(409, 'Identificativo richiesta gia usato.');
        END IF;
        RETURN prior.result || jsonb_build_object('replayed', true);
    END IF;

    IF p_action <> 'kits-save' OR p_data ? 'kit_id' THEN
        IF p_action = 'kits-create-product' AND NOT p_data ? 'kit_id' THEN
            v_kit := NULL;
        ELSE
            v_kit := public.admin_kit_uuid(p_data ->> 'kit_id', 'Kit');
            SELECT * INTO k FROM public.kits WHERE id = v_kit FOR UPDATE;
            IF k.id IS NULL THEN PERFORM public.admin_kit_fail(404, 'Kit non trovato. Aggiornare l''elenco.'); END IF;
            IF p_data ->> 'expected_updated_at' IS NULL
                OR k.updated_at IS DISTINCT FROM (p_data ->> 'expected_updated_at')::timestamptz THEN
                PERFORM public.admin_kit_fail(409, 'Il kit e stato modificato da un''altra operazione. Aggiornare e riprovare.');
            END IF;
        END IF;
    END IF;

    IF p_action IN ('kits-add-items', 'kits-update-item', 'kits-remove-item') AND k.stato <> 'preparazione' THEN
        PERFORM public.admin_kit_fail(409, 'Componenti modificabili solo per kit in preparazione.');
    END IF;

    IF p_action = 'kits-save' THEN
        tipo := public.admin_kit_text(p_data, 'destinatario_tipo', 20, true);
        IF tipo NOT IN ('cliente', 'dipendente', 'altro') THEN PERFORM public.admin_kit_fail(400, 'Tipo destinatario non valido.'); END IF;
        IF tipo = 'cliente' AND (p_data ->> 'cliente_id' IS NULL OR NOT EXISTS (
            SELECT 1 FROM public.clients WHERE id = public.admin_kit_uuid(p_data ->> 'cliente_id', 'Cliente'))) THEN
            PERFORM public.admin_kit_fail(400, 'Selezionare un cliente esistente.');
        END IF;
        IF tipo = 'dipendente' AND (p_data ->> 'dipendente_id' IS NULL OR NOT EXISTS (
            SELECT 1 FROM public.users WHERE id = public.admin_kit_uuid(p_data ->> 'dipendente_id', 'Dipendente'))) THEN
            PERFORM public.admin_kit_fail(400, 'Selezionare un dipendente esistente.');
        END IF;
        IF tipo = 'altro' AND public.admin_kit_text(p_data, 'destinatario_altro', 255) IS NULL THEN
            PERFORM public.admin_kit_fail(400, 'Indicare il destinatario.');
        END IF;
        IF k.id IS NULL THEN
            INSERT INTO public.kits(nome_kit, descrizione, destinatario_tipo, cliente_id, dipendente_id, destinatario_altro, stato, created_by)
            VALUES (public.admin_kit_text(p_data, 'nome_kit', 255, true), public.admin_kit_text(p_data, 'descrizione', 5000), tipo,
                CASE WHEN tipo = 'cliente' THEN (p_data ->> 'cliente_id')::uuid END,
                CASE WHEN tipo = 'dipendente' THEN (p_data ->> 'dipendente_id')::uuid END,
                CASE WHEN tipo = 'altro' THEN public.admin_kit_text(p_data, 'destinatario_altro', 255) END,
                'preparazione', p_actor)
            RETURNING * INTO k;
            PERFORM public.admin_kit_audit(k.id, p_actor, 'admin_created', 'Kit creato da app amministratori');
        ELSE
            IF k.stato IN ('consegnato', 'eliminato') THEN
                PERFORM public.admin_kit_fail(409, 'Kit consegnato o eliminato: modifica non consentita.');
            END IF;
            UPDATE public.kits SET nome_kit = public.admin_kit_text(p_data, 'nome_kit', 255, true),
                descrizione = public.admin_kit_text(p_data, 'descrizione', 5000), destinatario_tipo = tipo,
                cliente_id = CASE WHEN tipo = 'cliente' THEN (p_data ->> 'cliente_id')::uuid END,
                dipendente_id = CASE WHEN tipo = 'dipendente' THEN (p_data ->> 'dipendente_id')::uuid END,
                destinatario_altro = CASE WHEN tipo = 'altro' THEN public.admin_kit_text(p_data, 'destinatario_altro', 255) END
            WHERE id = k.id RETURNING * INTO k;
            PERFORM public.admin_kit_audit(k.id, p_actor, 'admin_updated', 'Dati kit modificati');
        END IF;
        result := jsonb_build_object('kit_id', k.id, 'codice_kit', k.codice_kit);

    ELSIF p_action = 'kits-add-items' THEN
        v_source := public.admin_kit_text(p_data, 'source', 120);
        IF p_data ? 'order_id' THEN
            v_items := public.admin_kit_order_items(public.admin_kit_uuid(p_data ->> 'order_id', 'Ordine interno'), p_data -> 'order_lines');
            SELECT 'ordine interno ' || coalesce(numero, codice_ordine, id::text) INTO v_source FROM public.ordini_interni
                WHERE id = (p_data ->> 'order_id')::uuid;
        ELSE
            v_items := p_data -> 'items';
        END IF;
        result := public.admin_kit_add(k.id, p_actor, v_items, (p_data ->> 'allow_shortage')::boolean, v_source);

    ELSIF p_action = 'kits-update-item' THEN
        SELECT * INTO it FROM public.kit_items WHERE id = public.admin_kit_uuid(p_data ->> 'item_id', 'Componente')
            AND kit_id = k.id AND deleted_at IS NULL FOR UPDATE;
        IF it.id IS NULL THEN PERFORM public.admin_kit_fail(404, 'Componente non piu presente nel kit.'); END IF;
        IF it.prodotto_id IS NULL THEN PERFORM public.admin_kit_fail(409, 'Riga senza prodotto: rimuoverla e aggiungere il prodotto.'); END IF;
        qty := public.admin_kit_qty(p_data -> 'quantita');
        serials := public.admin_kit_serials(p_data -> 'seriali');
        IF cardinality(serials) > qty THEN PERFORM public.admin_kit_fail(400, 'Seriali superiori alla quantita.'); END IF;
        PERFORM public.admin_kit_check_serials(k.id, it.prodotto_id, it.id, serials);
        PERFORM public.admin_kit_lock_products(ARRAY[it.prodotto_id]);
        missing := coalesce(it.quantita_mancante, 0);
        IF qty > it.quantita THEN
            SELECT coalesce(sum(quantita), 0) INTO total FROM public.kit_items
                WHERE kit_id = k.id AND prodotto_id = it.prodotto_id AND deleted_at IS NULL;
            free := greatest(public.admin_kit_free(it.prodotto_id, k.id), 0);
            added := greatest(total + qty - it.quantita - free, 0) - greatest(total - free, 0);
            IF added > 0 AND NOT coalesce((p_data ->> 'allow_shortage')::boolean, false) THEN
                RAISE EXCEPTION '%', 'Disponibilita insufficiente: mancano ' || added || ' ' || coalesce(it.prodotto_nome, '') ||
                    '. Confermare per aumentare comunque e ordinare.' USING ERRCODE = 'KT409';
            END IF;
            missing := missing + added;
            IF added > 0 THEN info := public.admin_kit_supplier_order(k.id, p_actor, it.prodotto_id, added); END IF;
        ELSE
            missing := greatest(missing - (it.quantita - qty), 0);
        END IF;
        IF qty <> it.quantita THEN
            PERFORM public.admin_kit_replace_item(it, qty, missing, serials);
        ELSE
            UPDATE public.kit_items SET seriali = serials WHERE id = it.id;
        END IF;
        PERFORM public.admin_kit_reconcile(k.id, p_actor);
        PERFORM public.admin_kit_audit(k.id, p_actor, 'admin_component_updated',
            coalesce(it.prodotto_nome, 'Componente') || ': quantita ' || it.quantita || ' -> ' || qty,
            jsonb_build_object('item_id', it.id, 'seriali', serials));
        result := jsonb_build_object('item_id', it.id, 'mancante', missing, 'supplier_order', info,
            'returned_to_preparation', false);

    ELSIF p_action = 'kits-remove-item' THEN
        SELECT * INTO it FROM public.kit_items WHERE id = public.admin_kit_uuid(p_data ->> 'item_id', 'Componente')
            AND kit_id = k.id AND deleted_at IS NULL FOR UPDATE;
        IF it.id IS NULL THEN PERFORM public.admin_kit_fail(404, 'Componente non piu presente nel kit.'); END IF;
        UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
        WHERE kit_id = k.id AND prodotto_id IS NOT DISTINCT FROM it.prodotto_id AND stato = 'attivo';
        DELETE FROM public.kit_items WHERE id = it.id;
        PERFORM public.admin_kit_reconcile(k.id, p_actor);
        PERFORM public.admin_kit_audit(k.id, p_actor, 'admin_component_removed',
            coalesce(it.prodotto_nome, 'Componente') || ' rimosso (' || it.quantita || ')');
        result := jsonb_build_object('item_id', it.id, 'returned_to_preparation', false);

    ELSIF p_action = 'kits-set-state' THEN
        target := public.admin_kit_text(p_data, 'stato', 20, true);
        IF k.stato = 'preparazione' AND target = 'pronto' OR k.stato = 'pronto' AND target = 'preparazione' THEN
            IF target = 'pronto' AND NOT EXISTS (SELECT 1 FROM public.kit_items WHERE kit_id = k.id AND deleted_at IS NULL) THEN
                PERFORM public.admin_kit_fail(409, 'Aggiungere almeno un componente prima di segnare il kit pronto.');
            END IF;
            UPDATE public.kits SET stato = target WHERE id = k.id;
        ELSE
            PERFORM public.admin_kit_fail(409, 'Passaggio di stato non consentito: ' || k.stato || ' -> ' || coalesce(target, '?'));
        END IF;
        PERFORM public.admin_kit_reconcile(k.id, p_actor);
        PERFORM public.admin_kit_audit(k.id, p_actor, 'admin_state_changed', 'Stato ' || k.stato || ' -> ' || target,
            jsonb_build_object('picking_verificato', coalesce((p_data ->> 'picking_verified')::boolean, false)));
        result := jsonb_build_object('stato', target, 'shortages', shortages);

    ELSIF p_action = 'kits-deliver' THEN
        IF k.stato <> 'pronto' THEN PERFORM public.admin_kit_fail(409, 'Mettere il kit In consegna prima di consegnarlo.'); END IF;
        IF lower(btrim(coalesce(p_data ->> 'kit_code', ''))) NOT IN (lower(k.codice_kit), lower(k.qr_kit))
            OR lower(btrim(coalesce(p_data ->> 'delivery_code', ''))) NOT IN (lower(k.codice_consegna), lower(k.qr_consegna)) THEN
            PERFORM public.admin_kit_fail(409, 'Verifica QR non superata: scansionare QR kit e QR consegna di questo kit.');
        END IF;
        IF NOT EXISTS (SELECT 1 FROM public.kit_items WHERE kit_id = k.id AND deleted_at IS NULL) THEN
            PERFORM public.admin_kit_fail(409, 'Kit senza componenti.');
        END IF;
        IF EXISTS (SELECT 1 FROM public.kit_items WHERE kit_id = k.id AND deleted_at IS NULL AND prodotto_id IS NULL) THEN
            PERFORM public.admin_kit_fail(409, 'Righe senza prodotto: correggere prima della consegna.');
        END IF;
        IF p_data -> 'latitudine' IS NOT NULL AND jsonb_typeof(p_data -> 'latitudine') <> 'null' THEN
            lat := (p_data ->> 'latitudine')::numeric; lng := (p_data ->> 'longitudine')::numeric;
            IF lat NOT BETWEEN -90 AND 90 OR lng IS NULL OR lng NOT BETWEEN -180 AND 180 THEN
                PERFORM public.admin_kit_fail(400, 'Coordinate non valide.');
            END IF;
        END IF;
        UPDATE public.kits SET stato = 'consegnato', consegnato_a = now(), consegnato_da_user = p_actor,
            consegnato_da_nome = coalesce(public.admin_kit_text(p_data, 'consegnato_da_nome', 200), actor_name),
            consegna_latitudine = lat, consegna_longitudine = lng, note_consegna = public.admin_kit_text(p_data, 'note', 2000)
        WHERE id = k.id;
        PERFORM public.admin_kit_audit(k.id, p_actor, 'admin_delivered', 'Kit consegnato con verifica QR');
        result := jsonb_build_object('stato', 'consegnato');

    ELSIF p_action = 'kits-delete' THEN
        IF k.stato = 'consegnato' THEN
            PERFORM public.admin_kit_fail(409, 'Un kit consegnato non puo essere eliminato.');
        ELSIF k.stato NOT IN ('preparazione', 'pronto', 'annullato') THEN
            PERFORM public.admin_kit_fail(409, 'Kit gia eliminato.');
        END IF;
        IF k.stato = 'pronto' THEN returned := public.admin_kit_delivery_evidence(k.id); END IF;
        UPDATE public.kits SET stato = 'eliminato', deleted_at = now(), deleted_by = p_actor WHERE id = k.id;
        PERFORM public.admin_kit_audit(k.id, p_actor, 'admin_deleted', 'Kit eliminato (ripristinabile)',
            jsonb_build_object('materiali_rientrati', returned));
        result := jsonb_build_object('stato', 'eliminato', 'returned', returned);

    ELSIF p_action = 'kits-restore' THEN
        IF k.stato <> 'eliminato' THEN PERFORM public.admin_kit_fail(409, 'Il kit non e eliminato.'); END IF;
        SELECT stato_pre_eliminazione INTO target FROM public.kits WHERE id = k.id;
        IF target IS NULL OR target NOT IN ('preparazione', 'pronto') THEN
            PERFORM public.admin_kit_fail(409, 'Stato precedente non disponibile: riconciliare il kit prima del ripristino.');
        END IF;
        UPDATE public.kits SET stato = target, deleted_at = NULL, deleted_by = NULL WHERE id = k.id;
        PERFORM public.admin_kit_audit(k.id, p_actor, 'admin_restored', 'Kit ripristinato: ' || target);
        result := jsonb_build_object('stato', target);

    ELSIF p_action = 'kits-create-product' THEN
        v_barcode := public.admin_kit_text(p_data, 'barcode', 100, true);
        v_code := coalesce(public.admin_kit_text(p_data, 'codice', 100), v_barcode);
        PERFORM pg_advisory_xact_lock(hashtextextended('admin_kit_product:' || lower(v_barcode), 0));
        PERFORM pg_advisory_xact_lock(hashtextextended('admin_kit_product:' || lower(v_code), 0));
        SELECT * INTO product FROM public.components WHERE lower(codice) IN (lower(v_code), lower(v_barcode))
            OR lower(barcode) IN (lower(v_code), lower(v_barcode)) LIMIT 1;
        IF product.id IS NULL THEN
            SELECT c.* INTO product FROM public.component_barcodes b JOIN public.components c ON c.id = b.component_id
            WHERE lower(btrim(b.barcode)) IN (lower(v_code), lower(v_barcode)) LIMIT 1;
        END IF;
        IF product.id IS NOT NULL THEN
            PERFORM public.admin_kit_fail(409, 'Codice gia associato a ' || coalesce(product.nome, 'un prodotto') || '. Usare il prodotto esistente.');
        END IF;
        IF p_data ->> 'fornitore_id' IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fornitori
            WHERE id = public.admin_kit_uuid(p_data ->> 'fornitore_id', 'Fornitore')) THEN
            PERFORM public.admin_kit_fail(400, 'Fornitore non trovato.');
        END IF;
        INSERT INTO public.components(nome, codice, barcode, categoria, descrizione, quantita_disponibile, giacenza,
            unita_misura, um, stato, fornitore_id, ha_seriale)
        VALUES (public.admin_kit_text(p_data, 'nome', 255, true), v_code, v_barcode, public.admin_kit_text(p_data, 'categoria', 100, true),
            public.admin_kit_text(p_data, 'descrizione', 5000), 0, 0, 'pz', 'pz', 'attivo',
            (p_data ->> 'fornitore_id')::uuid, coalesce((p_data ->> 'ha_seriale')::boolean, false))
        RETURNING * INTO product;
        result := jsonb_build_object('product', jsonb_build_object('id', product.id, 'nome', product.nome,
            'codice', product.codice, 'barcode', product.barcode));
        IF k.id IS NOT NULL THEN
            IF k.stato <> 'preparazione' THEN
                PERFORM public.admin_kit_fail(409, 'Componenti modificabili solo per kit in preparazione.');
            END IF;
            result := result || jsonb_build_object('added', public.admin_kit_add(k.id, p_actor, jsonb_build_array(jsonb_build_object(
                'prodotto_id', product.id, 'quantita', coalesce(p_data -> 'quantita', '1'::jsonb), 'seriali', p_data -> 'seriali')),
                true, 'prodotto non disponibile creato'));
        END IF;
    ELSIF p_action = 'kits-create-task' THEN
        result := public.admin_kit_create_task(k.id, p_actor, p_data);
    ELSE
        PERFORM public.admin_kit_fail(400, 'Operazione kit non valida.');
    END IF;

    IF k.id IS NOT NULL AND p_action = 'kits-create-task' THEN
        result := result || jsonb_build_object('kit_id', k.id);
    ELSIF k.id IS NOT NULL THEN
        UPDATE public.kits SET updated_at = now() WHERE id = k.id;
        result := result || jsonb_build_object('kit_id', k.id);
    END IF;
    INSERT INTO public.admin_warehouse_kit_operations(id, actor_id, action, result) VALUES (request_id, p_actor, p_action, result);
    RETURN result;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_kit_fail(integer, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_uuid(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_qty(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_serials(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_text(jsonb, text, integer, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_audit(uuid, uuid, text, text, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_reconcile(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_free(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_lock_products(uuid[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_supplier_order(uuid, uuid, uuid, numeric) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_replace_item(public.kit_items, numeric, numeric, text[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_check_serials(uuid, uuid, uuid, text[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_add(uuid, uuid, jsonb, boolean, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_require_free(uuid, uuid, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_order_items(uuid, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_delivery_evidence(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_create_task(uuid, uuid, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_kit_task_notifications(uuid, uuid[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_warehouse_kit(uuid, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_warehouse_kit(uuid, text, jsonb) TO service_role;

COMMIT;
