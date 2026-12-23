-- Dopo add-verifiche-access.sql. Non modifica le verifiche gia salvate.
BEGIN;
ALTER TABLE public.gruppi_schede ADD COLUMN IF NOT EXISTS round_date DATE;
CREATE UNIQUE INDEX IF NOT EXISTS gruppi_schede_round_date_unique
ON public.gruppi_schede(parent_id, round_date) WHERE round_date IS NOT NULL;

-- Riconosce anche le cartelle datate create a mano prima delle tornate.
CREATE OR REPLACE FUNCTION public.verifiche_group_round_date(group_name TEXT, explicit_date DATE)
RETURNS DATE LANGUAGE plpgsql IMMUTABLE SET search_path = public AS $$
DECLARE
    parts TEXT[];
    d INT;
    m INT;
    y INT;
    days_in_month INT;
BEGIN
    IF explicit_date IS NOT NULL THEN RETURN explicit_date; END IF;
    parts := regexp_match(trim(group_name), '^([0-9]{1,2})/([0-9]{1,2})/([0-9]{4}|[0-9]{2})$');
    IF parts IS NULL THEN RETURN NULL; END IF;
    d := parts[1]::int; m := parts[2]::int; y := parts[3]::int;
    IF length(parts[3]) = 2 THEN y := y + 2000; END IF;
    IF y < 1000 OR m NOT BETWEEN 1 AND 12 OR d < 1 THEN RETURN NULL; END IF;
    days_in_month := extract(day FROM (make_date(y, m, 1) + interval '1 month - 1 day'));
    IF d > days_in_month THEN RETURN NULL; END IF;
    RETURN make_date(y, m, d);
END;
$$;
REVOKE ALL ON FUNCTION public.verifiche_group_round_date(TEXT, DATE) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.verifiche_group_round_date(TEXT, DATE) TO authenticated;

CREATE OR REPLACE FUNCTION public.create_verifiche_round(
    destination_id UUID, verification_date DATE,
    source_group_id UUID DEFAULT NULL, source_sheet_ids UUID[] DEFAULT NULL,
    previous_date DATE DEFAULT NULL
) RETURNS UUID LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE
    new_round UUID;
    old_round UUID;
    source_ids UUID[];
    group_ids UUID[];
    group_map JSONB := '{}'::jsonb;
    item RECORD;
    copied_id UUID;
    copied_parent UUID;
    source_is_round BOOLEAN;
BEGIN
    IF NOT public.can_manage_verifiche_access() OR NOT public.can_access_verifiche() THEN
        RAISE EXCEPTION 'Solo i gestori abilitati alle Verifiche possono creare una tornata.'
            USING ERRCODE = '42501';
    END IF;
    IF destination_id IS NULL OR verification_date IS NULL THEN
        RAISE EXCEPTION 'Scegliere il gruppo di destinazione e la data della tornata.';
    END IF;
    -- Evita copie parziali se un altro client sposta o elimina schede durante la creazione.
    LOCK TABLE public.gruppi_schede, public.schede_verifica IN SHARE ROW EXCLUSIVE MODE;
    -- Serializza le creazioni nello stesso contenitore (anche il doppio clic).
    PERFORM 1 FROM public.gruppi_schede WHERE id = destination_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Gruppo di destinazione non trovato.'; END IF;
    IF EXISTS (SELECT 1 FROM public.gruppi_schede WHERE id = destination_id
        AND public.verifiche_group_round_date(nome, round_date) IS NOT NULL) THEN
        RAISE EXCEPTION 'La destinazione deve essere il contenitore, non una tornata datata.';
    END IF;
    IF (source_group_id IS NULL) = (coalesce(cardinality(source_sheet_ids), 0) = 0) THEN
        RAISE EXCEPTION 'Scegliere un gruppo di origine oppure le schede selezionate.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.gruppi_schede
        WHERE parent_id = destination_id AND public.verifiche_group_round_date(nome, round_date) = verification_date) THEN
        RAISE EXCEPTION 'Esiste gia una tornata con questa data nel gruppo.';
    END IF;
    IF source_group_id IS NOT NULL THEN
        SELECT public.verifiche_group_round_date(nome, round_date) IS NOT NULL
        INTO source_is_round FROM public.gruppi_schede WHERE id = source_group_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Gruppo di origine non trovato.'; END IF;
        -- Non ricopia le altre tornate contenute nello stesso archivio annuale.
        WITH RECURSIVE tree AS (
            SELECT id FROM public.gruppi_schede WHERE id = source_group_id
            UNION
            SELECT g.id FROM public.gruppi_schede g JOIN tree t ON g.parent_id = t.id
            WHERE public.verifiche_group_round_date(g.nome, g.round_date) IS NULL
        ) SELECT array_agg(id) INTO group_ids FROM tree;
        SELECT array_agg(id ORDER BY id) INTO source_ids FROM public.schede_verifica WHERE gruppo_id = ANY(group_ids);
    ELSE
        SELECT array_agg(DISTINCT id ORDER BY id) INTO source_ids
        FROM public.schede_verifica WHERE id = ANY(source_sheet_ids);
        IF cardinality(source_ids) IS DISTINCT FROM
            (SELECT count(DISTINCT x)::int FROM unnest(source_sheet_ids) x) THEN
            RAISE EXCEPTION 'Una o piu schede selezionate non sono disponibili.';
        END IF;
    END IF;
    IF coalesce(cardinality(source_ids), 0) = 0 THEN
        RAISE EXCEPTION 'Nessuna scheda da copiare. Selezionare la tornata precedente come origine.';
    END IF;
    IF previous_date IS NOT NULL THEN
        IF source_group_id IS DISTINCT FROM destination_id OR source_is_round
            OR previous_date >= verification_date THEN
            RAISE EXCEPTION 'Archiviazione origine: scegliere lo stesso contenitore e una data precedente.';
        END IF;
        IF EXISTS (SELECT 1 FROM public.gruppi_schede WHERE parent_id = destination_id
            AND public.verifiche_group_round_date(nome, round_date) = previous_date) THEN
            RAISE EXCEPTION 'Esiste gia il gruppo della data precedente.';
        END IF;
    END IF;
    PERFORM id FROM public.schede_verifica WHERE id = ANY(source_ids) ORDER BY id FOR UPDATE;
    INSERT INTO public.gruppi_schede(nome, parent_id, round_date, note)
    VALUES(to_char(verification_date, 'DD/MM/YYYY'), destination_id, verification_date,
        (SELECT note FROM public.gruppi_schede WHERE id = source_group_id)) RETURNING id INTO new_round;
    IF source_group_id IS NOT NULL THEN
        group_map := jsonb_build_object(source_group_id::text, new_round);
        FOR item IN
            WITH RECURSIVE tree AS (
                SELECT id, parent_id, nome, note, 0 AS depth FROM public.gruppi_schede WHERE id = source_group_id
                UNION ALL
                SELECT g.id, g.parent_id, g.nome, g.note, t.depth + 1
                FROM public.gruppi_schede g JOIN tree t ON g.parent_id = t.id
                WHERE g.id = ANY(group_ids) AND t.depth < cardinality(group_ids)
            ) SELECT * FROM tree WHERE depth > 0 ORDER BY depth, id
        LOOP
            copied_parent := (group_map ->> item.parent_id::text)::uuid;
            INSERT INTO public.gruppi_schede(nome, note, parent_id)
            VALUES(item.nome, item.note, copied_parent) RETURNING id INTO copied_id;
            group_map := group_map || jsonb_build_object(item.id::text, copied_id);
        END LOOP;
    END IF;
    INSERT INTO public.schede_verifica(luogo, quadro, data_verifica, gruppo_id, righe)
    SELECT s.luogo, s.quadro, verification_date,
        CASE WHEN source_group_id IS NULL THEN new_round ELSE (group_map ->> s.gruppo_id::text)::uuid END,
        coalesce((SELECT jsonb_agg(
            CASE WHEN r.value->>'tipo' = 'divisore' THEN r.value
            ELSE r.value || jsonb_build_object('esito', '') END ORDER BY r.ordinality
        ) FROM jsonb_array_elements(s.righe) WITH ORDINALITY r(value, ordinality)), '[]'::jsonb)
    FROM public.schede_verifica s WHERE s.id = ANY(source_ids);
    IF previous_date IS NOT NULL THEN
        INSERT INTO public.gruppi_schede(nome, parent_id, round_date)
        VALUES(to_char(previous_date, 'DD/MM/YYYY'), destination_id, previous_date) RETURNING id INTO old_round;
        -- Cambia solo la collocazione: ID, dati, date ed esiti storici restano invariati.
        UPDATE public.gruppi_schede SET parent_id = old_round
        WHERE parent_id = source_group_id AND id = ANY(group_ids);
        UPDATE public.schede_verifica SET gruppo_id = old_round
        WHERE id = ANY(source_ids) AND gruppo_id = source_group_id;
    END IF;
    RETURN new_round;
END;
$$;
REVOKE ALL ON FUNCTION public.create_verifiche_round(UUID, DATE, UUID, UUID[], DATE) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_verifiche_round(UUID, DATE, UUID, UUID[], DATE) TO authenticated;
COMMIT;
