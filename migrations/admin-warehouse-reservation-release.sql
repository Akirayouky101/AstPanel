-- Rilascio atomico degli impegni dal pannello e dall'app amministratori.
-- SECURITY INVOKER mantiene i permessi e le policy dell'utente web.
BEGIN;

CREATE OR REPLACE FUNCTION public.release_warehouse_reservation(p_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE
    initial public.impegni_magazzino%ROWTYPE;
    current_reservation public.impegni_magazzino%ROWTYPE;
    kit_state text;
    removed integer;
BEGIN
    SELECT * INTO initial FROM public.impegni_magazzino WHERE id = p_id;
    IF initial.id IS NULL THEN
        RAISE EXCEPTION 'Impegno non trovato.' USING ERRCODE = 'KT404';
    END IF;

    IF initial.kit_id IS NOT NULL THEN
        SELECT stato INTO kit_state FROM public.kits WHERE id = initial.kit_id FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Kit non trovato o non accessibile.' USING ERRCODE = 'KT409';
        END IF;
        IF kit_state <> 'preparazione' THEN
            RAISE EXCEPTION 'Il prodotto puo essere rimosso solo da un kit in preparazione.' USING ERRCODE = 'KT409';
        END IF;
        PERFORM 1 FROM public.components WHERE id = initial.prodotto_id FOR UPDATE;
    END IF;

    SELECT * INTO current_reservation FROM public.impegni_magazzino WHERE id = p_id FOR UPDATE;
    IF current_reservation.id IS NULL OR current_reservation.stato IS DISTINCT FROM 'attivo'
        OR current_reservation.kit_id IS DISTINCT FROM initial.kit_id
        OR current_reservation.prodotto_id IS DISTINCT FROM initial.prodotto_id THEN
        RAISE EXCEPTION 'Impegno non piu attivo o modificato. Aggiorna l''elenco prima di continuare.'
            USING ERRCODE = 'KT409';
    END IF;

    IF initial.kit_id IS NULL THEN
        UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
        WHERE id = p_id RETURNING * INTO current_reservation;
    ELSE
        -- Annullare prima tutti gli impegni evita il reintegro del trigger legacy su DELETE.
        UPDATE public.impegni_magazzino SET stato = 'annullato', completed_at = now()
        WHERE kit_id = initial.kit_id AND prodotto_id = initial.prodotto_id AND stato = 'attivo';
        DELETE FROM public.kit_items WHERE kit_id = initial.kit_id
            AND prodotto_id = initial.prodotto_id AND deleted_at IS NULL;
        GET DIAGNOSTICS removed = ROW_COUNT;
        IF removed = 0 THEN
            RAISE EXCEPTION 'Prodotto non presente o non accessibile nel kit. Aggiorna e verifica gli impegni.'
                USING ERRCODE = 'KT409';
        END IF;
        UPDATE public.kits SET updated_at = now() WHERE id = initial.kit_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Kit non aggiornato. Verificare i permessi.' USING ERRCODE = 'KT409';
        END IF;
        SELECT * INTO current_reservation FROM public.impegni_magazzino WHERE id = p_id;
    END IF;

    IF current_reservation.stato IS DISTINCT FROM 'annullato' THEN
        RAISE EXCEPTION 'Impegno non aggiornato. Verificare i permessi.' USING ERRCODE = 'KT409';
    END IF;
    RETURN jsonb_build_object('id', current_reservation.id, 'stato', current_reservation.stato,
        'completed_at', current_reservation.completed_at);
END;
$$;

REVOKE ALL ON FUNCTION public.release_warehouse_reservation(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.release_warehouse_reservation(uuid) TO authenticated, service_role;

COMMIT;
