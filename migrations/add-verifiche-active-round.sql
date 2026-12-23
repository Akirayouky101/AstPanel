-- Dopo add-verifiche-rounds.sql. Nessuna tornata viene attivata automaticamente.
BEGIN;
-- Inclusa anche qui per gli impianti con la prima versione della migrazione tornate.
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

CREATE TABLE IF NOT EXISTS public.verifiche_active_round (
    singleton BOOLEAN PRIMARY KEY DEFAULT true CHECK (singleton),
    group_id UUID REFERENCES public.gruppi_schede(id) ON DELETE SET NULL
);
ALTER TABLE public.verifiche_active_round ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.verifiche_active_round FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.set_active_verifiche_round(round_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF NOT public.can_manage_verifiche_access() OR NOT public.can_access_verifiche() THEN
        RAISE EXCEPTION 'Solo i gestori abilitati possono scegliere la tornata attiva.' USING ERRCODE = '42501';
    END IF;
    PERFORM pg_advisory_xact_lock(731602, 1);
    IF round_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.gruppi_schede WHERE id = round_id
        AND public.verifiche_group_round_date(nome, round_date) IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Scegliere una cartella con la data della tornata.';
    END IF;
    INSERT INTO public.verifiche_active_round(singleton, group_id) VALUES(true, round_id)
    ON CONFLICT(singleton) DO UPDATE SET group_id = excluded.group_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_active_verifiche_archive()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = public AS $$
DECLARE active_id UUID;
BEGIN
    IF NOT public.can_access_verifiche() THEN
        RAISE EXCEPTION 'Accesso Verifiche non abilitato.' USING ERRCODE = '42501';
    END IF;
    SELECT group_id INTO active_id FROM public.verifiche_active_round WHERE singleton;
    RETURN (
        WITH RECURSIVE tree AS (
            SELECT id, nome, note, NULL::uuid AS parent_id FROM public.gruppi_schede WHERE id = active_id
            UNION
            SELECT g.id, g.nome, g.note, g.parent_id FROM public.gruppi_schede g JOIN tree t ON g.parent_id = t.id
            WHERE public.verifiche_group_round_date(g.nome, g.round_date) IS NULL
        )
        SELECT jsonb_build_object(
            'active_round_id', active_id,
            'groups', coalesce((SELECT jsonb_agg(to_jsonb(t)) FROM tree t), '[]'::jsonb),
            'sheets', coalesce((SELECT jsonb_agg(to_jsonb(s)) FROM public.schede_verifica s WHERE gruppo_id IN (SELECT id FROM tree)), '[]'::jsonb)
        )
    );
END;
$$;
GRANT SELECT ON public.verifiche_active_round TO authenticated;
DROP POLICY IF EXISTS verifiche_active_read ON public.verifiche_active_round;
CREATE POLICY verifiche_active_read ON public.verifiche_active_round FOR SELECT TO authenticated
USING (public.can_access_verifiche());

CREATE OR REPLACE FUNCTION public.save_active_verifiche_sheet(sheet_id UUID, expected_updated_at TIMESTAMPTZ, sheet_data JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE saved public.schede_verifica;
BEGIN
    -- La scelta dell'ufficio non puo cambiare tra controllo e salvataggio.
    PERFORM pg_advisory_xact_lock(731602, 1);
    IF NOT EXISTS (
        SELECT 1 FROM jsonb_array_elements(public.get_active_verifiche_archive()->'sheets') s
        WHERE (s->>'id')::uuid = sheet_id
    ) THEN
        RAISE EXCEPTION 'La tornata attiva e cambiata. Ricaricare le verifiche.';
    END IF;
    UPDATE public.schede_verifica SET luogo = sheet_data->>'luogo', quadro = sheet_data->>'quadro',
        righe = sheet_data->'righe'
    WHERE id = sheet_id AND updated_at = expected_updated_at
    RETURNING * INTO saved;
    IF NOT FOUND THEN RAISE EXCEPTION 'Scheda modificata da un altro utente. Ricaricare prima di salvare.'; END IF;
    RETURN to_jsonb(saved);
END;
$$;
REVOKE ALL ON FUNCTION public.set_active_verifiche_round(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_active_verifiche_archive() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.save_active_verifiche_sheet(UUID, TIMESTAMPTZ, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_active_verifiche_round(UUID), public.get_active_verifiche_archive(),
    public.save_active_verifiche_sheet(UUID, TIMESTAMPTZ, JSONB) TO authenticated;
COMMIT;
