-- Ciclo condiviso dai client che aggiornano direttamente kits e dall'API amministratori.
-- Conserva il valore storico "pronto" nel database, visualizzato come "In consegna".
BEGIN;

LOCK TABLE public.kits, public.kit_items IN ACCESS EXCLUSIVE MODE;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM public.kits WHERE stato = 'pronto')
        AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.kits'::regclass
            AND tgname = 'trigger_kit_lifecycle_transition' AND NOT tgisinternal) THEN
        RAISE EXCEPTION 'Esistono kit pronti precedenti alla migrazione. Riconciliarli prima di installare il nuovo ciclo.';
    END IF;
END;
$$;

ALTER TABLE public.kits ADD COLUMN IF NOT EXISTS stato_pre_eliminazione text;

-- Il precedente trigger reintegrava anche materiali soltanto impegnati.
DROP TRIGGER IF EXISTS trigger_ripristina_componenti_eliminato ON public.kits;

CREATE OR REPLACE FUNCTION public.kit_lifecycle_transition()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE
    r record;
    actor uuid;
    marker text := '[kit:' || OLD.id || ']';
    kit_pattern text := '(^|[^A-Za-z0-9-])' || regexp_replace(OLD.codice_kit, '([^A-Za-z0-9])', '\\\1', 'g') || '($|[^A-Za-z0-9-])';
    shortages text;
    outstanding numeric;
    target text := NEW.stato;
    restore_state text;
BEGIN
    IF NEW.stato IS NOT DISTINCT FROM OLD.stato THEN
        RAISE EXCEPTION 'Il kit si trova gia nello stato richiesto. Aggiornare e verificare prima di riprovare.'
            USING ERRCODE = 'KT409';
    END IF;
    IF OLD.stato = 'consegnato' THEN
        RAISE EXCEPTION 'Un kit consegnato non puo essere riaperto o eliminato.' USING ERRCODE = 'KT409';
    END IF;
    IF OLD.stato = 'eliminato' THEN
        restore_state := OLD.stato_pre_eliminazione;
        IF restore_state NOT IN ('preparazione', 'pronto') OR restore_state IS NULL THEN
            RAISE EXCEPTION 'Stato precedente non disponibile: riconciliare il kit prima del ripristino.'
                USING ERRCODE = 'KT409';
        END IF;
        IF target <> restore_state THEN
            RAISE EXCEPTION 'Ripristinare il kit nello stato precedente.' USING ERRCODE = 'KT409';
        END IF;
    ELSIF target = 'eliminato' AND OLD.stato IN ('preparazione', 'pronto', 'annullato') THEN
        NEW.stato_pre_eliminazione := OLD.stato;
    ELSIF NOT ((OLD.stato = 'preparazione' AND target = 'pronto')
        OR (OLD.stato = 'pronto' AND target IN ('preparazione', 'consegnato'))) THEN
        RAISE EXCEPTION 'Passaggio di stato non consentito: % -> %.', OLD.stato, target USING ERRCODE = 'KT409';
    END IF;

    SELECT id INTO actor FROM public.users WHERE auth_id = auth.uid();
    IF actor IS NULL AND nullif(current_setting('app.admin_kit_actor', true), '') IS NOT NULL THEN
        actor := current_setting('app.admin_kit_actor', true)::uuid;
    END IF;
    actor := coalesce(actor, NEW.deleted_by);

    PERFORM 1 FROM public.components c WHERE c.id IN (
        SELECT prodotto_id FROM public.kit_items WHERE kit_id = OLD.id AND deleted_at IS NULL
    ) ORDER BY c.id FOR UPDATE;

    IF target IN ('preparazione', 'pronto') AND EXISTS (
        SELECT 1 FROM public.kit_items i LEFT JOIN public.components c ON c.id = i.prodotto_id
        WHERE i.kit_id = OLD.id AND i.deleted_at IS NULL AND c.id IS NULL
    ) THEN
        RAISE EXCEPTION 'Il kit contiene prodotti non piu presenti nel catalogo.' USING ERRCODE = 'KT409';
    END IF;

    IF OLD.stato = 'pronto' OR target = 'pronto' THEN
        IF NOT EXISTS (SELECT 1 FROM public.kit_items WHERE kit_id = OLD.id AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'Il kit non contiene prodotti.' USING ERRCODE = 'KT409';
        END IF;
        IF EXISTS (SELECT 1 FROM public.kit_items i LEFT JOIN public.components c ON c.id = i.prodotto_id
            WHERE i.kit_id = OLD.id AND i.deleted_at IS NULL
              AND (c.id IS NULL OR i.quantita <> trunc(i.quantita))) THEN
            RAISE EXCEPTION 'Il kit contiene prodotti mancanti dal catalogo o quantita frazionarie.'
                USING ERRCODE = 'KT409';
        END IF;
        IF EXISTS (SELECT 1 FROM public.movimenti_magazzino m WHERE m.quantita < 0
            AND coalesce(m.causale, '') ~* kit_pattern
            AND position(marker IN coalesce(m.causale, '')) = 0) THEN
            RAISE EXCEPTION 'Scarichi precedenti non riconciliati per il kit %. Verificare il magazzino.', OLD.codice_kit
                USING ERRCODE = 'KT409';
        END IF;
        FOR r IN
            SELECT i.prodotto_id, sum(i.quantita) AS q
            FROM public.kit_items i WHERE i.kit_id = OLD.id AND i.deleted_at IS NULL
            GROUP BY i.prodotto_id ORDER BY i.prodotto_id
        LOOP
            SELECT coalesce(-sum(m.quantita), 0) INTO outstanding FROM public.movimenti_magazzino m
            WHERE m.prodotto_id = r.prodotto_id AND m.tipo_movimento IN ('scarico', 'reintegro')
              AND position(marker IN coalesce(m.causale, '')) > 0;
            IF (OLD.stato = 'pronto' AND outstanding <> r.q)
                OR (OLD.stato <> 'pronto' AND outstanding <> 0) THEN
                RAISE EXCEPTION 'Movimenti del kit % non riconciliati per il prodotto %. Verificare il magazzino.',
                    OLD.codice_kit, r.prodotto_id USING ERRCODE = 'KT409';
            END IF;
        END LOOP;
        IF EXISTS (SELECT 1 FROM public.movimenti_magazzino m
            WHERE m.tipo_movimento IN ('scarico', 'reintegro') AND position(marker IN coalesce(m.causale, '')) > 0
              AND NOT EXISTS (SELECT 1 FROM public.kit_items i WHERE i.kit_id = OLD.id AND i.deleted_at IS NULL
                  AND i.prodotto_id = m.prodotto_id)
            GROUP BY m.prodotto_id HAVING sum(m.quantita) <> 0) THEN
            RAISE EXCEPTION 'Movimenti del kit % non riconciliati. Verificare il magazzino.', OLD.codice_kit
                USING ERRCODE = 'KT409';
        END IF;
    END IF;

    IF target = 'consegnato' THEN
        RETURN NEW;
    END IF;

    IF OLD.stato = 'pronto' AND target IN ('preparazione', 'eliminato') THEN
        INSERT INTO public.movimenti_magazzino(prodotto_id, tipo_movimento, quantita, causale, created_by, codice, descrizione)
        SELECT i.prodotto_id, 'reintegro', sum(i.quantita), 'Rientro kit ' || OLD.codice_kit || ' ' || marker,
            actor, c.codice, c.nome
        FROM public.kit_items i JOIN public.components c ON c.id = i.prodotto_id
        WHERE i.kit_id = OLD.id AND i.deleted_at IS NULL
        GROUP BY i.prodotto_id, c.codice, c.nome ORDER BY i.prodotto_id;
    END IF;

    IF target IN ('preparazione', 'pronto') AND (OLD.stato <> 'pronto' OR target = 'preparazione') THEN
        SELECT string_agg(coalesce(c.nome, c.codice, i.prodotto_id::text) || ' mancano ' ||
            greatest(i.q - greatest(coalesce(c.quantita_disponibile, 0) - coalesce((
                SELECT sum(im.quantita_impegnata) FROM public.impegni_magazzino im
                WHERE im.prodotto_id = i.prodotto_id AND im.stato = 'attivo' AND im.kit_id IS DISTINCT FROM OLD.id
            ), 0), 0), 0), '; ' ORDER BY i.prodotto_id)
        INTO shortages
        FROM (SELECT prodotto_id, sum(quantita) q FROM public.kit_items
            WHERE kit_id = OLD.id AND deleted_at IS NULL GROUP BY prodotto_id) i
        LEFT JOIN public.components c ON c.id = i.prodotto_id
        WHERE c.id IS NULL OR i.q > greatest(coalesce(c.quantita_disponibile, 0) - coalesce((
            SELECT sum(im.quantita_impegnata) FROM public.impegni_magazzino im
            WHERE im.prodotto_id = i.prodotto_id AND im.stato = 'attivo' AND im.kit_id IS DISTINCT FROM OLD.id
        ), 0), 0);
        IF shortages IS NOT NULL THEN
            RAISE EXCEPTION 'Disponibilita insufficiente: %.', shortages USING ERRCODE = 'KT409';
        END IF;
    END IF;

    IF target = 'pronto' THEN
        INSERT INTO public.movimenti_magazzino(prodotto_id, tipo_movimento, quantita, causale, created_by, codice, descrizione)
        SELECT i.prodotto_id, 'scarico', -sum(i.quantita), 'Preparazione kit ' || OLD.codice_kit || ' ' || marker,
            actor, c.codice, c.nome
        FROM public.kit_items i JOIN public.components c ON c.id = i.prodotto_id
        WHERE i.kit_id = OLD.id AND i.deleted_at IS NULL
        GROUP BY i.prodotto_id, c.codice, c.nome ORDER BY i.prodotto_id;
        UPDATE public.impegni_magazzino SET stato = 'completato', completed_at = now()
        WHERE kit_id = OLD.id AND stato = 'attivo';
    ELSIF target = 'eliminato' THEN
        UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
        WHERE kit_id = OLD.id AND stato = 'attivo';
    ELSIF target = 'preparazione' THEN
        UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
        WHERE kit_id = OLD.id AND stato = 'attivo';
        INSERT INTO public.impegni_magazzino(prodotto_id, quantita_impegnata, tipo_impegno, kit_id, stato, created_by, note)
        SELECT i.prodotto_id, sum(i.quantita), 'kit', OLD.id, 'attivo', actor, 'Impegno automatico per kit ' || OLD.codice_kit
        FROM public.kit_items i WHERE i.kit_id = OLD.id AND i.deleted_at IS NULL AND i.prodotto_id IS NOT NULL
        GROUP BY i.prodotto_id ORDER BY i.prodotto_id;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trigger_kit_lifecycle_transition ON public.kits;
CREATE TRIGGER trigger_kit_lifecycle_transition
    BEFORE UPDATE OF stato ON public.kits
    FOR EACH ROW EXECUTE FUNCTION public.kit_lifecycle_transition();

CREATE OR REPLACE FUNCTION public.kit_lifecycle_metadata_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.stato <> 'preparazione' OR NEW.stato_pre_eliminazione IS NOT NULL
            OR NEW.deleted_at IS NOT NULL OR NEW.deleted_by IS NOT NULL THEN
            RAISE EXCEPTION 'Un nuovo kit deve iniziare in preparazione.' USING ERRCODE = 'KT409';
        END IF;
    ELSE
        IF NEW.stato_pre_eliminazione IS DISTINCT FROM OLD.stato_pre_eliminazione THEN
            RAISE EXCEPTION 'Lo stato precedente viene gestito dal ciclo del kit.' USING ERRCODE = 'KT409';
        END IF;
        IF (NEW.deleted_at IS DISTINCT FROM OLD.deleted_at OR NEW.deleted_by IS DISTINCT FROM OLD.deleted_by)
            AND NOT ((NEW.stato = 'eliminato' AND OLD.stato <> 'eliminato')
                OR (OLD.stato = 'eliminato' AND NEW.stato IN ('preparazione', 'pronto'))) THEN
            RAISE EXCEPTION 'Metadati di eliminazione non modificabili separatamente.' USING ERRCODE = 'KT409';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trigger_kit_lifecycle_metadata_guard ON public.kits;
CREATE TRIGGER trigger_kit_lifecycle_metadata_guard BEFORE INSERT OR UPDATE OF stato_pre_eliminazione, deleted_at, deleted_by
    ON public.kits FOR EACH ROW EXECUTE FUNCTION public.kit_lifecycle_metadata_guard();

CREATE OR REPLACE FUNCTION public.kit_forbid_hard_delete()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
BEGIN
    RAISE EXCEPTION 'Eliminare il kit dalla gestione kit; la cancellazione definitiva non e consentita.'
        USING ERRCODE = 'KT409';
END;
$$;
DROP TRIGGER IF EXISTS trigger_kit_forbid_hard_delete ON public.kits;
CREATE TRIGGER trigger_kit_forbid_hard_delete BEFORE DELETE ON public.kits
    FOR EACH ROW EXECUTE FUNCTION public.kit_forbid_hard_delete();

CREATE OR REPLACE FUNCTION public.kit_item_preparation_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE kit uuid; kit_state text;
BEGIN
    IF TG_OP = 'UPDATE' AND pg_trigger_depth() > 1
        AND (to_jsonb(OLD) - 'quantita_mancante') = (to_jsonb(NEW) - 'quantita_mancante') THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE' AND (OLD.kit_id IS DISTINCT FROM NEW.kit_id OR OLD.prodotto_id IS DISTINCT FROM NEW.prodotto_id) THEN
        RAISE EXCEPTION 'Non e possibile spostare una riga tra kit o prodotti.' USING ERRCODE = 'KT409';
    END IF;
    kit := CASE WHEN TG_OP = 'DELETE' THEN OLD.kit_id ELSE NEW.kit_id END;
    SELECT stato INTO kit_state FROM public.kits WHERE id = kit FOR UPDATE;
    IF kit_state IS DISTINCT FROM 'preparazione' THEN
        RAISE EXCEPTION 'Prodotti modificabili solo per kit in preparazione.' USING ERRCODE = 'KT409';
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

CREATE OR REPLACE FUNCTION public.kit_item_sync_reservation()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE
    kit uuid;
    product uuid;
    actor uuid;
    quantity numeric;
    keep_id uuid;
    code text;
BEGIN
    IF TG_OP = 'UPDATE' AND pg_trigger_depth() > 1
        AND (to_jsonb(OLD) - 'quantita_mancante') = (to_jsonb(NEW) - 'quantita_mancante') THEN
        RETURN NULL;
    END IF;
    kit := CASE WHEN TG_OP = 'DELETE' THEN OLD.kit_id ELSE NEW.kit_id END;
    product := CASE WHEN TG_OP = 'DELETE' THEN OLD.prodotto_id ELSE NEW.prodotto_id END;
    actor := CASE WHEN TG_OP = 'DELETE' THEN OLD.aggiunto_da ELSE NEW.aggiunto_da END;
    IF product IS NULL THEN RETURN NULL; END IF;
    PERFORM 1 FROM public.components WHERE id = product FOR UPDATE;
    SELECT codice_kit INTO code FROM public.kits WHERE id = kit;
    SELECT coalesce(sum(quantita), 0) INTO quantity FROM public.kit_items
    WHERE kit_id = kit AND prodotto_id = product AND deleted_at IS NULL;
    SELECT id INTO keep_id FROM public.impegni_magazzino WHERE kit_id = kit AND prodotto_id = product AND stato = 'attivo'
        ORDER BY created_at, id LIMIT 1;
    IF quantity = 0 THEN
        UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
        WHERE kit_id = kit AND prodotto_id = product AND stato = 'attivo';
    ELSIF keep_id IS NULL THEN
        INSERT INTO public.impegni_magazzino(prodotto_id, quantita_impegnata, tipo_impegno, kit_id, stato, created_by, note)
        VALUES (product, quantity, 'kit', kit, 'attivo', actor, 'Impegno automatico per kit ' || code);
    ELSE
        UPDATE public.impegni_magazzino SET quantita_impegnata = quantity
        WHERE id = keep_id AND quantita_impegnata IS DISTINCT FROM quantity;
        UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
        WHERE kit_id = kit AND prodotto_id = product AND stato = 'attivo' AND id <> keep_id;
    END IF;
    UPDATE public.kits SET updated_at = clock_timestamp() WHERE id = kit;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trigger_impegna_kit ON public.kit_items;
DROP TRIGGER IF EXISTS trigger_libera_impegno_kit ON public.kit_items;
DROP TRIGGER IF EXISTS trigger_update_impegno_kit ON public.kit_items;
DROP TRIGGER IF EXISTS trigger_kit_item_preparation_guard ON public.kit_items;
DROP TRIGGER IF EXISTS trigger_kit_item_sync_reservation ON public.kit_items;
CREATE TRIGGER trigger_kit_item_preparation_guard BEFORE INSERT OR UPDATE OR DELETE ON public.kit_items
    FOR EACH ROW EXECUTE FUNCTION public.kit_item_preparation_guard();
CREATE TRIGGER trigger_kit_item_sync_reservation AFTER INSERT OR UPDATE OR DELETE ON public.kit_items
    FOR EACH ROW EXECUTE FUNCTION public.kit_item_sync_reservation();

CREATE OR REPLACE FUNCTION public.kit_lifecycle_clear_shortages()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
BEGIN
    IF NEW.stato IS DISTINCT FROM OLD.stato AND NEW.stato IN ('preparazione', 'pronto') THEN
        UPDATE public.kit_items SET quantita_mancante = 0
        WHERE kit_id = NEW.id AND deleted_at IS NULL AND coalesce(quantita_mancante, 0) <> 0;
    END IF;
    RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS trigger_kit_lifecycle_clear_shortages ON public.kits;
CREATE TRIGGER trigger_kit_lifecycle_clear_shortages AFTER UPDATE OF stato ON public.kits
    FOR EACH ROW EXECUTE FUNCTION public.kit_lifecycle_clear_shortages();

COMMIT;
