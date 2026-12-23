-- Transazioni native Magazzino: nessuna modifica alle autorizzazioni web.
BEGIN;
CREATE TABLE IF NOT EXISTS public.admin_warehouse_email_requests (
    id uuid PRIMARY KEY,
    ordine_id uuid REFERENCES public.ordini_fornitore(id) ON DELETE CASCADE,
    actor_id uuid NOT NULL,
    status text NOT NULL CHECK (status IN ('pending','sent')),
    created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.admin_warehouse_email_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_warehouse_email_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.admin_warehouse_email_requests TO service_role;

CREATE TABLE IF NOT EXISTS public.admin_warehouse_order_operations (
    id uuid PRIMARY KEY,
    actor_id uuid NOT NULL,
    action text NOT NULL,
    request jsonb NOT NULL,
    result jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.admin_warehouse_order_operations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_warehouse_order_operations FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.admin_warehouse_order_operations TO service_role;

CREATE OR REPLACE FUNCTION public.admin_warehouse_order(p_actor uuid, p_action text, p_data jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
    o public.ordini_fornitore%ROWTYPE;
    old_item public.ordini_fornitore_items%ROWTYPE;
    f public.fornitori%ROWTYPE;
    p public.components%ROWTYPE;
    offer public.component_fornitori%ROWTYPE;
    saved_op public.admin_warehouse_order_operations%ROWTYPE;
    order_id uuid := nullif(p_data->>'id','')::uuid;
    op_id uuid := nullif(p_data->>'operationId','')::uuid;
    row_id uuid;
    item jsonb;
    data jsonb := p_data->'record';
    qty numeric;
    price numeric;
    delta numeric;
    total numeric := 0;
    kept uuid[] := '{}';
    serials text[];
    result jsonb;
    new_state text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.users u JOIN public.admin_app_access a ON a.user_id=u.id AND a.enabled
        WHERE u.id=p_actor AND lower(u.stato)='attivo' AND NOT coalesce(u.first_login,false)) THEN
        RAISE EXCEPTION 'Accesso App amministratori revocato.' USING ERRCODE='42501';
    END IF;
    IF op_id IS NOT NULL THEN
        PERFORM pg_advisory_xact_lock(hashtextextended(op_id::text,0));
        SELECT * INTO saved_op FROM public.admin_warehouse_order_operations WHERE id=op_id;
        IF FOUND THEN
            IF saved_op.actor_id<>p_actor OR saved_op.action<>p_action OR saved_op.request<>p_data THEN
                RAISE EXCEPTION 'Identificativo operazione gia utilizzato con altri dati.' USING ERRCODE='22023';
            END IF;
            RETURN saved_op.result;
        END IF;
    END IF;
    IF order_id IS NOT NULL THEN
        SELECT * INTO o FROM public.ordini_fornitore WHERE id=order_id FOR UPDATE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Ordine non trovato.' USING ERRCODE='P0002'; END IF;
        IF p_action<>'email-complete' AND (p_data->>'expectedUpdatedAt' IS NULL OR
            o.updated_at IS DISTINCT FROM (p_data->>'expectedUpdatedAt')::timestamptz) THEN
            RAISE EXCEPTION 'Ordine modificato. Ricaricare prima di continuare.' USING ERRCODE='40001';
        END IF;
    ELSIF p_action<>'save' THEN
        RAISE EXCEPTION 'Ordine obbligatorio.' USING ERRCODE='22023';
    END IF;

    IF p_action='save' THEN
        SELECT * INTO f FROM public.fornitori WHERE id=(data->>'fornitore_id')::uuid;
        IF NOT FOUND OR f.attivo IS DISTINCT FROM true THEN RAISE EXCEPTION 'Fornitore attivo obbligatorio.' USING ERRCODE='22023'; END IF;
        IF jsonb_typeof(p_data->'items')<>'array' OR jsonb_array_length(p_data->'items')=0
            OR length(trim(coalesce(data->>'oggetto','')))=0 THEN
            RAISE EXCEPTION 'Oggetto e articoli obbligatori.' USING ERRCODE='22023';
        END IF;
        IF data->>'stato' NOT IN ('da_ordinare','ordinato','in_arrivo','ricevuto','parzialmente_ricevuto','annullato') THEN
            RAISE EXCEPTION 'Stato non valido.' USING ERRCODE='22023';
        END IF;
        IF order_id IS NULL THEN
            -- La numerazione web usa MAX: lock condiviso fra le nuove creazioni native.
            PERFORM pg_advisory_xact_lock(hashtextextended('admin-order-number',0));
            order_id:=gen_random_uuid();
            INSERT INTO public.ordini_fornitore(id,numero,fornitore_id,fornitore_nome,fornitore_email,fornitore_telefono,
                oggetto,data_ordine,data_consegna_prevista,stato,note_interne,created_by)
            VALUES(order_id,public.generate_ordine_numero(),f.id,f.ragione_sociale,f.email,f.telefono,
                trim(data->>'oggetto'),(data->>'data_ordine')::date,nullif(data->>'data_consegna_prevista','')::date,
                data->>'stato',nullif(data->>'note_interne',''),p_actor);
        ELSE
            IF o.fornitore_id IS DISTINCT FROM f.id AND EXISTS (SELECT 1 FROM public.ordini_fornitore_items
                WHERE ordine_id=order_id AND coalesce(quantita_ricevuta,0)>0) THEN
                RAISE EXCEPTION 'Non cambiare fornitore dopo una ricezione.' USING ERRCODE='22023';
            END IF;
        END IF;
        FOR item IN SELECT value FROM jsonb_array_elements(p_data->'items') LOOP
            row_id:=coalesce(nullif(item->>'id','')::uuid,gen_random_uuid());
            IF row_id=ANY(kept) THEN RAISE EXCEPTION 'Riga duplicata.' USING ERRCODE='22023'; END IF;
            kept:=array_append(kept,row_id);
            qty:=(item->>'quantita_ordinata')::numeric;
            price:=round((item->>'prezzo_acquisto')::numeric,2);
            IF qty IS NULL OR price IS NULL OR qty<=0 OR qty<>trunc(qty) OR price<0 OR coalesce(trim(item->>'descrizione'),'')='' THEN
                RAISE EXCEPTION 'Quantita, prezzo o descrizione non validi.' USING ERRCODE='22023';
            END IF;
            SELECT * INTO old_item FROM public.ordini_fornitore_items WHERE id=row_id FOR UPDATE;
            IF FOUND AND old_item.ordine_id<>order_id THEN RAISE EXCEPTION 'Riga di un altro ordine.' USING ERRCODE='22023'; END IF;
            IF FOUND AND coalesce(old_item.quantita_ricevuta,0)>0 AND
                (qty<old_item.quantita_ricevuta OR old_item.prodotto_id IS DISTINCT FROM nullif(item->>'prodotto_id','')::uuid) THEN
                RAISE EXCEPTION 'Non rimuovere o sostituire prodotti gia ricevuti.' USING ERRCODE='22023';
            END IF;
            IF nullif(item->>'prodotto_id','') IS NOT NULL AND (old_item.id IS NULL OR
                old_item.prodotto_id IS DISTINCT FROM (item->>'prodotto_id')::uuid) THEN
                IF NOT EXISTS (SELECT 1 FROM public.components c WHERE c.id=(item->>'prodotto_id')::uuid AND coalesce(c.stato,'attivo')='attivo'
                    AND (c.fornitore_id=f.id OR EXISTS (SELECT 1 FROM public.component_fornitori cf
                        WHERE cf.component_id=c.id AND cf.fornitore_id=f.id AND cf.attivo))) THEN
                    RAISE EXCEPTION 'Prodotto non disponibile presso il fornitore.' USING ERRCODE='22023';
                END IF;
            END IF;
            INSERT INTO public.ordini_fornitore_items(id,ordine_id,prodotto_id,codice,descrizione,um,quantita_ordinata,prezzo_acquisto,importo,destinazione_id)
            VALUES(row_id,order_id,nullif(item->>'prodotto_id','')::uuid,item->>'codice',trim(item->>'descrizione'),
                coalesce(nullif(item->>'um',''),'pz'),qty,price,round(qty*price,2),nullif(item->>'destinazione_id',''))
            ON CONFLICT(id) DO UPDATE SET codice=EXCLUDED.codice,descrizione=EXCLUDED.descrizione,um=EXCLUDED.um,
                prodotto_id=EXCLUDED.prodotto_id,quantita_ordinata=EXCLUDED.quantita_ordinata,
                prezzo_acquisto=EXCLUDED.prezzo_acquisto,importo=EXCLUDED.importo,destinazione_id=EXCLUDED.destinazione_id;
            UPDATE public.ordini_fornitore_items SET stato=CASE
                WHEN coalesce(quantita_ricevuta,0)>=quantita_ordinata THEN 'ricevuto'
                WHEN coalesce(quantita_ricevuta,0)>0 THEN 'parzialmente_ricevuto' ELSE 'da_ricevere' END WHERE id=row_id;
            total:=total+round(qty*price,2);
        END LOOP;
        IF EXISTS(SELECT 1 FROM public.ordini_fornitore_items WHERE ordine_id=order_id AND NOT(id=ANY(kept)) AND coalesce(quantita_ricevuta,0)>0) THEN
            RAISE EXCEPTION 'Non eliminare righe gia ricevute.' USING ERRCODE='22023';
        END IF;
        DELETE FROM public.ordini_fornitore_items WHERE ordine_id=order_id AND NOT(id=ANY(kept));
        IF data->>'stato'='ricevuto' AND EXISTS(SELECT 1 FROM public.ordini_fornitore_items WHERE ordine_id=order_id AND coalesce(quantita_ricevuta,0)<quantita_ordinata) THEN
            RAISE EXCEPTION 'Usare Ricevi merce per registrare il carico prima di completare l''ordine.' USING ERRCODE='22023';
        END IF;
        UPDATE public.ordini_fornitore SET fornitore_id=f.id,fornitore_nome=f.ragione_sociale,
            fornitore_email=f.email,fornitore_telefono=f.telefono,oggetto=trim(data->>'oggetto'),
            data_ordine=(data->>'data_ordine')::date,data_consegna_prevista=nullif(data->>'data_consegna_prevista','')::date,
            stato=data->>'stato',note_interne=nullif(data->>'note_interne',''),totale_ordine=total,
            destinazioni=coalesce(data->'destinazioni','[]'::jsonb)
        WHERE id=order_id RETURNING * INTO o;

    ELSIF p_action='receive' THEN
        IF o.stato NOT IN ('ordinato','in_arrivo','parzialmente_ricevuto') THEN
            RAISE EXCEPTION 'Ordine non ricevibile nello stato corrente.' USING ERRCODE='22023';
        END IF;
        -- Ordine fisso sui prodotti per evitare deadlock tra ordini concorrenti.
        PERFORM 1 FROM public.components WHERE id IN (SELECT prodotto_id FROM public.ordini_fornitore_items WHERE ordine_id=order_id) ORDER BY id FOR UPDATE;
        FOR item IN SELECT value FROM jsonb_array_elements(p_data->'items') LOOP
            row_id:=(item->>'id')::uuid;
            IF row_id=ANY(kept) THEN RAISE EXCEPTION 'Riga duplicata.' USING ERRCODE='22023'; END IF;
            kept:=array_append(kept,row_id);
            SELECT * INTO old_item FROM public.ordini_fornitore_items WHERE id=row_id AND ordine_id=order_id FOR UPDATE;
            IF NOT FOUND THEN RAISE EXCEPTION 'Riga non appartenente all''ordine.' USING ERRCODE='22023'; END IF;
            qty:=(item->>'quantity')::numeric;
            delta:=qty-coalesce(old_item.quantita_ricevuta,0);
            IF delta<0 OR qty>old_item.quantita_ordinata OR qty<>trunc(qty) THEN RAISE EXCEPTION 'Quantita ricevuta non valida.' USING ERRCODE='22023'; END IF;
            SELECT coalesce(array_agg(value), '{}') INTO serials FROM jsonb_array_elements_text(item->'serials');
            IF cardinality(serials)<> (SELECT count(DISTINCT value) FROM unnest(serials) value) OR EXISTS
                (SELECT 1 FROM unnest(serials) value WHERE trim(value)='' OR length(value)>200) THEN
                RAISE EXCEPTION 'Seriali duplicati o non validi.' USING ERRCODE='22023';
            END IF;
            IF NOT coalesce(old_item.seriali,'{}'::text[]) <@ serials THEN RAISE EXCEPTION 'Non eliminare seriali gia ricevuti.' USING ERRCODE='22023'; END IF;
            IF old_item.prodotto_id IS NOT NULL THEN
                SELECT * INTO p FROM public.components WHERE id=old_item.prodotto_id;
                IF p.ha_seriale AND cardinality(serials)<>qty THEN RAISE EXCEPTION 'Un seriale per ogni unita ricevuta e obbligatorio.' USING ERRCODE='22023'; END IF;
                IF delta>0 THEN
                    INSERT INTO public.movimenti_magazzino(prodotto_id,ordine_fornitore_id,codice,descrizione,tipo_movimento,
                        quantita,causale,created_by,note)
                    VALUES(p.id,o.id,old_item.codice,old_item.descrizione,'carico',delta,'Carico da ordine fornitore '||o.numero,p_actor,'Ordine: '||o.numero);
                END IF;
            END IF;
            UPDATE public.ordini_fornitore_items SET quantita_ricevuta=qty,seriali=serials,
                stato=CASE WHEN qty>=quantita_ordinata THEN 'ricevuto' WHEN qty>0 THEN 'parzialmente_ricevuto' ELSE 'da_ricevere' END WHERE id=row_id;
        END LOOP;
        SELECT CASE WHEN bool_and(coalesce(quantita_ricevuta,0)>=quantita_ordinata) THEN 'ricevuto'
            WHEN bool_or(coalesce(quantita_ricevuta,0)>0) THEN 'parzialmente_ricevuto' ELSE o.stato END INTO new_state
        FROM public.ordini_fornitore_items WHERE ordine_id=order_id;
        UPDATE public.ordini_fornitore SET stato=new_state,
            ricevuto_at=CASE WHEN new_state='ricevuto' THEN now() ELSE ricevuto_at END,
            data_consegna_effettiva=CASE WHEN new_state='ricevuto' THEN current_date ELSE data_consegna_effettiva END
        WHERE id=order_id RETURNING * INTO o;

    ELSIF p_action='substitute' THEN
        SELECT * INTO old_item FROM public.ordini_fornitore_items WHERE id=(p_data->>'itemId')::uuid AND ordine_id=order_id FOR UPDATE;
        IF NOT FOUND OR coalesce(old_item.quantita_ricevuta,0)>0 OR o.stato IN ('ricevuto','annullato') THEN
            RAISE EXCEPTION 'Sostituire solo articoli non ricevuti di ordini aperti.' USING ERRCODE='22023';
        END IF;
        SELECT * INTO p FROM public.components WHERE id=(p_data->>'productId')::uuid AND coalesce(stato,'attivo')='attivo';
        IF NOT FOUND THEN RAISE EXCEPTION 'Prodotto non disponibile.' USING ERRCODE='22023'; END IF;
        SELECT * INTO offer FROM public.component_fornitori WHERE component_id=p.id AND fornitore_id=o.fornitore_id AND attivo;
        IF NOT FOUND AND p.fornitore_id IS DISTINCT FROM o.fornitore_id THEN RAISE EXCEPTION 'Prodotto non associato al fornitore.' USING ERRCODE='22023'; END IF;
        price:=coalesce(offer.prezzo_acquisto,p.prezzo_acquisto,0);
        UPDATE public.ordini_fornitore_items SET prodotto_id=p.id,codice=coalesce(offer.codice_fornitore,p.codice),
            descrizione=coalesce(p.descrizione,p.nome),um=coalesce(p.um,p.unita_misura,'pz'),prezzo_acquisto=price,
            importo=round(quantita_ordinata*price,2) WHERE id=old_item.id;
        UPDATE public.ordini_fornitore SET totale_ordine=(SELECT sum(importo) FROM public.ordini_fornitore_items WHERE ordine_id=order_id)
            WHERE id=order_id RETURNING * INTO o;

    ELSIF p_action='delete' THEN
        IF (p_data->>'reverseStock')::boolean THEN
            PERFORM 1 FROM public.components WHERE id IN (SELECT prodotto_id FROM public.ordini_fornitore_items WHERE ordine_id=order_id) ORDER BY id FOR UPDATE;
            FOR old_item IN SELECT * FROM public.ordini_fornitore_items WHERE ordine_id=order_id AND quantita_ricevuta>0 AND prodotto_id IS NOT NULL LOOP
                SELECT * INTO p FROM public.components WHERE id=old_item.prodotto_id;
                IF coalesce(p.giacenza,0)<old_item.quantita_ricevuta THEN RAISE EXCEPTION 'Giacenza insufficiente per lo storno: %',p.nome USING ERRCODE='22023'; END IF;
                INSERT INTO public.movimenti_magazzino(prodotto_id,ordine_fornitore_id,codice,descrizione,tipo_movimento,quantita,causale,created_by,note)
                VALUES(p.id,o.id,old_item.codice,old_item.descrizione,'scarico',-old_item.quantita_ricevuta,
                    'Storno per eliminazione ordine '||o.numero,p_actor,'Ordine eliminato: '||o.numero);
            END LOOP;
        END IF;
        IF o.richiesta_id IS NOT NULL THEN UPDATE public.richieste_preventivo_fornitori SET stato='accettato',ordine_fornitore_id=NULL WHERE id=o.richiesta_id; END IF;
        IF o.ordine_interno_id IS NOT NULL THEN UPDATE public.ordini_interni SET stato='approvato',numero_ordine_fornitore=NULL WHERE id=o.ordine_interno_id; END IF;
        DELETE FROM public.ordini_fornitore_items WHERE ordine_id=order_id;
        DELETE FROM public.ordini_fornitore WHERE id=order_id;

    ELSIF p_action='email-prepare' THEN
        IF o.stato='annullato' THEN RAISE EXCEPTION 'Non inviare un ordine annullato.' USING ERRCODE='22023'; END IF;
        INSERT INTO public.admin_warehouse_email_requests(id,ordine_id,actor_id,status)
        VALUES((p_data->>'requestId')::uuid,o.id,p_actor,'pending');
    ELSIF p_action='email-complete' THEN
        IF NOT EXISTS(SELECT 1 FROM public.admin_warehouse_email_requests WHERE id=(p_data->>'requestId')::uuid AND ordine_id=o.id AND actor_id=p_actor AND status='pending') THEN
            RAISE EXCEPTION 'Invio non registrabile.' USING ERRCODE='22023';
        END IF;
        INSERT INTO public.ordini_email_log(ordine_id,ordine_numero,destinatari,cc,inviato_da,inviato_da_nome)
        VALUES(o.id,o.numero,p_data->'recipients',(SELECT string_agg(value,', ') FROM jsonb_array_elements_text(p_data->'cc')),
            (SELECT auth_id FROM public.users WHERE id=p_actor),p_data->>'actorName');
        UPDATE public.admin_warehouse_email_requests SET status='sent' WHERE id=(p_data->>'requestId')::uuid;
        UPDATE public.ordini_fornitore SET stato=CASE WHEN stato='da_ordinare' THEN 'ordinato' ELSE stato END
            WHERE id=order_id RETURNING * INTO o;
    ELSE RAISE EXCEPTION 'Operazione non valida.' USING ERRCODE='22023';
    END IF;
    IF p_action IN ('save','receive') AND o.stato='ricevuto' THEN
        IF o.richiesta_id IS NOT NULL THEN UPDATE public.richieste_preventivo_fornitori SET stato='chiuso' WHERE id=o.richiesta_id; END IF;
        IF o.ordine_interno_id IS NOT NULL THEN UPDATE public.ordini_interni SET stato='chiuso' WHERE id=o.ordine_interno_id;
        ELSE UPDATE public.ordini_interni SET stato='chiuso' WHERE numero_ordine_fornitore=o.numero AND stato IN ('evaso','approvato','da_evadere'); END IF;
    END IF;
    result:=jsonb_build_object('id',order_id,'message',CASE WHEN p_action='delete' THEN 'Ordine eliminato.' WHEN p_action='receive' THEN 'Ricezione registrata e magazzino aggiornato.' ELSE 'Ordine salvato.' END);
    IF op_id IS NOT NULL THEN INSERT INTO public.admin_warehouse_order_operations(id,actor_id,action,request,result) VALUES(op_id,p_actor,p_action,p_data,result); END IF;
    RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_warehouse_order(uuid,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_warehouse_order(uuid,text,jsonb) TO service_role;
COMMIT;
