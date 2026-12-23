-- Dopo add-verifiche-active-round.sql. Conserva la selezione precedente.
BEGIN;
CREATE TABLE IF NOT EXISTS public.verifiche_visible_folders (
    group_id UUID PRIMARY KEY REFERENCES public.gruppi_schede(id) ON DELETE CASCADE
);
ALTER TABLE public.verifiche_visible_folders ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.verifiche_visible_folders FROM anon, authenticated;
GRANT SELECT ON public.verifiche_visible_folders TO authenticated;
DROP POLICY IF EXISTS verifiche_visible_read ON public.verifiche_visible_folders;
CREATE POLICY verifiche_visible_read ON public.verifiche_visible_folders FOR SELECT TO authenticated
USING (public.can_access_verifiche());
INSERT INTO public.verifiche_visible_folders(group_id)
SELECT group_id FROM public.verifiche_active_round WHERE group_id IS NOT NULL ON CONFLICT DO NOTHING;
UPDATE public.verifiche_active_round SET group_id = NULL WHERE group_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.set_verifiche_folder_visible(folder_id UUID, visible BOOLEAN)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF NOT public.can_manage_verifiche_access() OR NOT public.can_access_verifiche() THEN
        RAISE EXCEPTION 'Solo i gestori abilitati possono scegliere le cartelle visibili.' USING ERRCODE = '42501';
    END IF;
    IF folder_id IS NULL OR visible IS NULL THEN RAISE EXCEPTION 'Cartella e visibilita obbligatorie.'; END IF;
    PERFORM pg_advisory_xact_lock(731602, 1);
    IF NOT EXISTS (SELECT 1 FROM public.gruppi_schede WHERE id = folder_id) THEN
        RAISE EXCEPTION 'Cartella non trovata.';
    END IF;
    IF visible THEN
        INSERT INTO public.verifiche_visible_folders VALUES(folder_id) ON CONFLICT DO NOTHING;
    ELSE
        DELETE FROM public.verifiche_visible_folders WHERE group_id = folder_id;
    END IF;
END;
$$;

-- Compatibilita con il pannello precedente: la scelta singola sostituisce tutte le selezioni.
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
    ) THEN RAISE EXCEPTION 'Scegliere una cartella con la data della tornata.'; END IF;
    DELETE FROM public.verifiche_visible_folders;
    IF round_id IS NOT NULL THEN INSERT INTO public.verifiche_visible_folders VALUES(round_id); END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_active_verifiche_archive()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = public AS $$
BEGIN
    IF NOT public.can_access_verifiche() THEN
        RAISE EXCEPTION 'Accesso Verifiche non abilitato.' USING ERRCODE = '42501';
    END IF;
    RETURN (
        WITH RECURSIVE tree AS (
            SELECT g.id FROM public.gruppi_schede g JOIN public.verifiche_visible_folders v ON v.group_id = g.id
            UNION
            SELECT g.id FROM public.gruppi_schede g JOIN tree t ON g.parent_id = t.id
            WHERE public.verifiche_group_round_date(g.nome, g.round_date) IS NULL
        ), visible_groups AS (
            SELECT g.id, g.nome, g.note,
                CASE WHEN g.parent_id IN (SELECT id FROM tree) THEN g.parent_id ELSE NULL END AS parent_id
            FROM public.gruppi_schede g WHERE g.id IN (SELECT id FROM tree)
        ), roots AS (SELECT id FROM visible_groups WHERE parent_id IS NULL)
        SELECT jsonb_build_object(
            'active_round_id', (SELECT CASE WHEN count(*) = 1 THEN (array_agg(id))[1] ELSE NULL END FROM roots),
            'groups', coalesce((SELECT jsonb_agg(to_jsonb(g)) FROM visible_groups g), '[]'::jsonb),
            'sheets', coalesce((SELECT jsonb_agg(to_jsonb(s)) FROM public.schede_verifica s WHERE gruppo_id IN (SELECT id FROM tree)), '[]'::jsonb)
        )
    );
END;
$$;
REVOKE ALL ON FUNCTION public.set_verifiche_folder_visible(UUID, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_verifiche_folder_visible(UUID, BOOLEAN) TO authenticated;
COMMIT;
