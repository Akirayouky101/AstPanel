-- Native warehouse products. Apply manually after the existing products,
-- multi-supplier, secondary-barcode and size-group migrations. No stock trigger
-- is replaced: production aggiorna_giacenza_da_movimento owns physical stock.
BEGIN;

CREATE OR REPLACE FUNCTION public.admin_warehouse_products_action(
    p_actor UUID, p_action TEXT, p_body JSONB
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    actor_auth UUID;
    checks JSONB := '[]'::JSONB;
    item JSONB;
    expected JSONB;
    actual JSONB;
    aliases JSONB;
    suppliers JSONB;
    product JSONB;
    variants JSONB;
    variant JSONB;
    principal JSONB;
    component public.components%ROWTYPE;
    target UUID;
    source_id UUID;
    group_id UUID;
    ids UUID[] := ARRAY[]::UUID[];
    quantity NUMERIC;
    stock NUMERIC;
    product_name TEXT;
    product_code TEXT;
    product_barcode TEXT;
    alias_values TEXT[];
    saved_sub TEXT := current_setting('request.jwt.claim.sub', true);
BEGIN
    -- EXECUTE is service_role-only. Recheck the actor and grant under row locks
    -- so disabling access cannot race a transaction already checking its actor.
    SELECT u.auth_id INTO actor_auth
    FROM public.users u JOIN public.admin_app_access a ON a.user_id = u.id
    WHERE u.id = p_actor AND lower(u.stato) = 'attivo'
      AND u.first_login IS FALSE AND a.enabled
    FOR SHARE OF u, a;
    IF actor_auth IS NULL THEN
        RAISE EXCEPTION 'Accesso App amministratori revocato o primo accesso incompleto.' USING ERRCODE = '42501';
    END IF;
    PERFORM set_config('request.jwt.claim.sub', actor_auth::TEXT, true);
    IF NOT public.can_access_admin_app() THEN
        RAISE EXCEPTION 'Accesso App amministratori richiesto.' USING ERRCODE = '42501';
    END IF;
    IF p_action NOT IN ('products-save', 'products-delete', 'products-move', 'products-bulk-load', 'products-supplier-create', 'products-supplier-logo')
       OR jsonb_typeof(p_body) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Azione prodotti non valida.' USING ERRCODE = '22023';
    END IF;
    IF p_action = 'products-supplier-create' THEN
        product := p_body->'supplier';
        IF NULLIF(trim(product->>'ragione_sociale'), '') IS NULL THEN
            RAISE EXCEPTION 'Ragione sociale obbligatoria.' USING ERRCODE = '22023';
        END IF;
        INSERT INTO public.fornitori(ragione_sociale, partita_iva, telefono, email, citta, logo_url, attivo)
        VALUES (trim(product->>'ragione_sociale'), NULLIF(product->>'partita_iva', ''),
            NULLIF(product->>'telefono', ''), NULLIF(product->>'email', ''), NULLIF(product->>'citta', ''),
            NULLIF(product->>'logo_url', ''), true)
        RETURNING to_jsonb(fornitori) INTO actual;
        PERFORM set_config('request.jwt.claim.sub', COALESCE(saved_sub, ''), true);
        RETURN jsonb_build_object('ok', true, 'supplier', actual);
    END IF;
    IF p_action = 'products-supplier-logo' THEN
        target := (p_body->>'id')::UUID;
        SELECT to_jsonb(f) INTO actual FROM public.fornitori f WHERE f.id = target FOR UPDATE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Fornitore non trovato.' USING ERRCODE = 'P0002'; END IF;
        IF NULLIF(actual->>'logo_url', '') IS DISTINCT FROM NULLIF(p_body->>'expected_logo', '') THEN
            RAISE EXCEPTION 'Logo modificato da un altro operatore: ricaricare.' USING ERRCODE = '40001';
        END IF;
        UPDATE public.fornitori SET logo_url = NULLIF(p_body->>'logo_url', '') WHERE id = target;
        PERFORM set_config('request.jwt.claim.sub', COALESCE(saved_sub, ''), true);
        RETURN jsonb_build_object('ok', true, 'id', target);
    END IF;

    IF p_action IN ('products-move', 'products-bulk-load') THEN
        checks := p_body->'items';
        IF jsonb_typeof(checks) IS DISTINCT FROM 'array' OR jsonb_array_length(checks) NOT BETWEEN 1 AND 500 THEN
            RAISE EXCEPTION 'Movimenti mancanti o troppi prodotti.' USING ERRCODE = '22023';
        END IF;
        IF (SELECT count(*) <> count(DISTINCT value->>'id') FROM jsonb_array_elements(checks)) THEN
            RAISE EXCEPTION 'Prodotti duplicati nel carico.' USING ERRCODE = '22023';
        END IF;
    ELSIF NULLIF(p_body->>'id', '') IS NOT NULL THEN
        checks := jsonb_build_array(jsonb_build_object('id', p_body->>'id', 'expected', p_body->'expected'));
    ELSIF NULLIF(p_body->>'source_id', '') IS NOT NULL THEN
        checks := jsonb_build_array(jsonb_build_object('id', p_body->>'source_id', 'expected', p_body->'expected'));
    END IF;

    -- Fixed lock ordering makes multi-product receipts atomic without deadlocks.
    PERFORM c.id FROM public.components c
    WHERE c.id IN (SELECT (value->>'id')::UUID FROM jsonb_array_elements(checks))
    ORDER BY c.id FOR UPDATE;
    FOR item IN SELECT value FROM jsonb_array_elements(checks) LOOP
        target := (item->>'id')::UUID;
        SELECT * INTO component FROM public.components WHERE id = target;
        IF NOT FOUND OR component.stato IS DISTINCT FROM 'attivo' THEN
            RAISE EXCEPTION 'Prodotto non trovato o già eliminato.' USING ERRCODE = 'P0002';
        END IF;
        expected := item->'expected';
        SELECT COALESCE(jsonb_agg(b.barcode ORDER BY b.barcode), '[]'::JSONB)
        INTO aliases FROM public.component_barcodes b WHERE b.component_id = target;
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
            'fornitore_id', f.fornitore_id, 'prezzo_acquisto', f.prezzo_acquisto,
            'codice_fornitore', f.codice_fornitore, 'principale', f.principale
        ) ORDER BY f.fornitore_id), '[]'::JSONB)
        INTO suppliers FROM public.component_fornitori f WHERE f.component_id = target AND f.attivo;
        IF expected IS NULL OR to_jsonb(component) IS DISTINCT FROM expected->'component'
           OR NOT (aliases @> COALESCE(expected->'barcodes', 'null') AND aliases <@ COALESCE(expected->'barcodes', 'null'))
           OR NOT (suppliers @> COALESCE(expected->'suppliers', 'null') AND suppliers <@ COALESCE(expected->'suppliers', 'null')) THEN
            RAISE EXCEPTION 'Prodotto modificato da un altro operatore: ricaricare prima di continuare.' USING ERRCODE = '40001';
        END IF;
    END LOOP;

    IF p_action IN ('products-move', 'products-bulk-load') THEN
        FOR item IN SELECT value FROM jsonb_array_elements(checks) LOOP
            quantity := (item->>'quantity')::NUMERIC;
            IF quantity IS NULL OR quantity <= 0 OR quantity <> trunc(quantity) OR quantity > 99999999
               OR COALESCE(item->>'type', '') NOT IN ('carico', 'scarico')
               OR (p_action = 'products-bulk-load' AND item->>'type' <> 'carico') THEN
                RAISE EXCEPTION 'Quantità fisiche intere positive e tipo movimento validi richiesti.' USING ERRCODE = '22023';
            END IF;
            IF EXISTS (SELECT 1 FROM public.components c WHERE c.id = (item->>'id')::UUID AND c.giacenza <> trunc(c.giacenza)) THEN
                RAISE EXCEPTION 'Giacenza fisica frazionaria preesistente: rettificare dal sistema gestionale prima del movimento.' USING ERRCODE = '23514';
            END IF;
            -- Never also UPDATE giacenza: the BEFORE INSERT production trigger
            -- updates giacenza and sync_giacenza_to_quantita updates its mirror.
            INSERT INTO public.movimenti_magazzino(prodotto_id, tipo_movimento, quantita, causale, created_by, data_movimento)
            VALUES ((item->>'id')::UUID, item->>'type',
                CASE WHEN item->>'type' = 'scarico' THEN -quantity ELSE quantity END,
                COALESCE(NULLIF(trim(item->>'reason'), ''), 'Movimento App amministratori'), p_actor, now());
        END LOOP;
        PERFORM set_config('request.jwt.claim.sub', COALESCE(saved_sub, ''), true);
        RETURN jsonb_build_object('ok', true, 'count', jsonb_array_length(checks));
    END IF;

    IF p_action = 'products-delete' THEN
        target := (p_body->>'id')::UUID;
        IF target IS NULL THEN RAISE EXCEPTION 'Prodotto obbligatorio.' USING ERRCODE = '22023'; END IF;
        IF EXISTS (SELECT 1 FROM public.impegni_magazzino WHERE prodotto_id = target AND stato = 'attivo') THEN
            RAISE EXCEPTION 'Il prodotto ha impegni attivi: liberarli prima di eliminarlo.' USING ERRCODE = '23514';
        END IF;
        UPDATE public.components SET stato = 'eliminato', deleted_at = now(), deleted_by = p_actor WHERE id = target;
        PERFORM set_config('request.jwt.claim.sub', COALESCE(saved_sub, ''), true);
        RETURN jsonb_build_object('ok', true, 'id', target);
    END IF;

    product := p_body->'product';
    variants := COALESCE(p_body->'variants', '[]'::JSONB);
    IF jsonb_typeof(product) IS DISTINCT FROM 'object' OR NULLIF(trim(product->>'nome'), '') IS NULL
       OR NULLIF(trim(product->>'categoria'), '') IS NULL OR NULLIF(trim(product->>'um'), '') IS NULL
       OR (product->>'prezzo_acquisto')::NUMERIC < 0 OR (product->>'giacenza_minima')::NUMERIC < 0
       OR jsonb_typeof(product->'suppliers') IS DISTINCT FROM 'array'
       OR jsonb_typeof(product->'barcodes') IS DISTINCT FROM 'array'
       OR jsonb_typeof(variants) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Dati prodotto non validi.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(product->'suppliers') f
        LEFT JOIN public.fornitori s ON s.id = (f->>'fornitore_id')::UUID
        WHERE s.id IS NULL OR (f->>'prezzo_acquisto')::NUMERIC < 0
    ) OR (SELECT count(*) <> count(DISTINCT value->>'fornitore_id') FROM jsonb_array_elements(product->'suppliers'))
      OR (jsonb_array_length(product->'suppliers') > 0 AND
          (SELECT count(*) FROM jsonb_array_elements(product->'suppliers') f WHERE (f->>'principale')::BOOLEAN) <> 1) THEN
        RAISE EXCEPTION 'Fornitori inesistenti, duplicati o principale non valido.' USING ERRCODE = '22023';
    END IF;
    SELECT value INTO principal FROM jsonb_array_elements(product->'suppliers') WHERE (value->>'principale')::BOOLEAN;
    target := NULLIF(p_body->>'id', '')::UUID;
    source_id := NULLIF(p_body->>'source_id', '')::UUID;
    group_id := NULLIF(p_body->>'group_id', '')::UUID;
    IF source_id IS NOT NULL THEN
        SELECT * INTO component FROM public.components WHERE id = source_id;
        IF component.categoria <> 'Vestiario' OR group_id IS NULL OR
           (component.gruppo_taglia_id IS NOT NULL AND component.gruppo_taglia_id <> group_id) THEN
            RAISE EXCEPTION 'Gruppo taglie sorgente non valido.' USING ERRCODE = '23514';
        END IF;
        UPDATE public.components SET gruppo_taglia_id = group_id WHERE id = source_id;
    ELSIF group_id IS NOT NULL THEN
        RAISE EXCEPTION 'Prodotto sorgente richiesto per una nuova taglia.' USING ERRCODE = '22023';
    END IF;
    IF target IS NOT NULL THEN
        SELECT c.gruppo_taglia_id INTO group_id FROM public.components c WHERE c.id = target;
    END IF;
    IF target IS NOT NULL AND jsonb_array_length(variants) > 0 THEN
        RAISE EXCEPTION 'Non aggiungere taglie durante la modifica.' USING ERRCODE = '22023';
    END IF;
    IF jsonb_array_length(variants) > 0 THEN
        IF product->>'categoria' <> 'Vestiario' OR group_id IS NOT NULL OR jsonb_array_length(variants) > 100 THEN
            RAISE EXCEPTION 'Gruppo taglie non valido.' USING ERRCODE = '22023';
        END IF;
        group_id := gen_random_uuid();
        IF EXISTS (SELECT 1 FROM jsonb_array_elements(variants) v WHERE NULLIF(trim(v->>'taglia'), '') IS NULL)
           OR (SELECT count(*) <> count(DISTINCT upper(trim(value->>'taglia'))) FROM jsonb_array_elements(variants)) THEN
            RAISE EXCEPTION 'Taglie mancanti o duplicate.' USING ERRCODE = '22023';
        END IF;
    ELSE
        variants := jsonb_build_array(jsonb_build_object('taglia', NULL, 'barcode', product->>'barcode', 'giacenza', p_body->'initial_stock'));
    END IF;

    FOR variant IN SELECT value FROM jsonb_array_elements(variants) LOOP
        stock := COALESCE((variant->>'giacenza')::NUMERIC, 0);
        IF stock <> trunc(stock) OR abs(stock) > 99999999 THEN
            RAISE EXCEPTION 'La giacenza fisica deve essere intera.' USING ERRCODE = '22023';
        END IF;
        product_name := trim(product->>'nome') ||
            CASE WHEN variant->>'taglia' IS NULL THEN '' ELSE ' - Tg. ' || trim(variant->>'taglia') END;
        product_code := NULLIF(trim(product->>'codice'), '');
        IF product_code IS NOT NULL AND variant->>'taglia' IS NOT NULL THEN product_code := product_code || '-' || trim(variant->>'taglia'); END IF;
        product_barcode := NULLIF(trim(variant->>'barcode'), '');
        IF target IS NULL THEN
            -- Starting from zero and recording the initial stock also gives the
            -- history/chart a complete audit trail, without double increments.
            INSERT INTO public.components(nome, descrizione, categoria, codice, barcode,
                quantita_disponibile, giacenza, unita_misura, um, prezzo_unitario, prezzo_acquisto,
                giacenza_minima, fornitore_id, stato, foto_url, ha_seriale, gruppo_taglia_id)
            VALUES (product_name, product->>'descrizione', product->>'categoria', product_code, product_barcode,
                0, 0, product->>'um', product->>'um', (product->>'prezzo_acquisto')::NUMERIC,
                (product->>'prezzo_acquisto')::NUMERIC, (product->>'giacenza_minima')::NUMERIC,
                (principal->>'fornitore_id')::UUID, 'attivo', NULLIF(product->>'foto_url', ''),
                (product->>'ha_seriale')::BOOLEAN, group_id)
            RETURNING id INTO target;
        ELSE
            UPDATE public.components SET nome = product_name, descrizione = product->>'descrizione',
                categoria = product->>'categoria', codice = product_code, barcode = product_barcode,
                unita_misura = product->>'um', um = product->>'um',
                prezzo_unitario = (product->>'prezzo_acquisto')::NUMERIC,
                prezzo_acquisto = (product->>'prezzo_acquisto')::NUMERIC,
                giacenza_minima = (product->>'giacenza_minima')::NUMERIC,
                fornitore_id = (principal->>'fornitore_id')::UUID,
                foto_url = NULLIF(product->>'foto_url', ''), ha_seriale = (product->>'ha_seriale')::BOOLEAN
            WHERE id = target;
        END IF;
        IF group_id IS NOT NULL AND EXISTS (
            SELECT 1 FROM public.components c WHERE c.gruppo_taglia_id = group_id AND c.id <> target
              AND c.stato = 'attivo' AND lower(c.nome) = lower(product_name)
        ) THEN RAISE EXCEPTION 'Questa taglia è già presente.' USING ERRCODE = '23505'; END IF;
        SELECT COALESCE(array_agg(value), ARRAY[]::TEXT[]) INTO alias_values FROM jsonb_array_elements_text(product->'barcodes');
        PERFORM public.set_component_secondary_barcodes(target, alias_values);
        PERFORM public.set_component_fornitori(target, product->'suppliers');
        -- The legacy setter zeroes prices when no supplier is supplied.
        IF jsonb_array_length(product->'suppliers') = 0 THEN
            UPDATE public.components SET prezzo_acquisto = (product->>'prezzo_acquisto')::NUMERIC,
                prezzo_unitario = (product->>'prezzo_acquisto')::NUMERIC WHERE id = target;
        END IF;
        IF NULLIF(p_body->>'id', '') IS NULL AND stock <> 0 THEN
            INSERT INTO public.movimenti_magazzino(prodotto_id, tipo_movimento, quantita, causale, created_by, data_movimento)
            VALUES (target, 'rettifica', stock, 'Giacenza iniziale App amministratori', p_actor, now());
        END IF;
        ids := array_append(ids, target);
        target := NULL;
    END LOOP;
    PERFORM set_config('request.jwt.claim.sub', COALESCE(saved_sub, ''), true);
    RETURN jsonb_build_object('ok', true, 'ids', to_jsonb(ids));
END;
$$;

REVOKE ALL ON FUNCTION public.admin_warehouse_products_action(UUID, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_warehouse_products_action(UUID, TEXT, JSONB) TO service_role;
COMMENT ON FUNCTION public.admin_warehouse_products_action(UUID, TEXT, JSONB) IS
    'Service-role-only native product transactions; actor grant/first-login check, optimistic snapshots, signed integer physical movements.';

COMMIT;
