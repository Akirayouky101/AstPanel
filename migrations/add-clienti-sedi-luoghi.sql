-- Collegamenti facoltativi per sedi e luoghi di aziende e privati.
-- I collegamenti azienda_id e comune_id esistenti non vengono modificati.
BEGIN;

ALTER TABLE public.clients
    ADD COLUMN IF NOT EXISTS soggetto_id uuid REFERENCES public.clients(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS sede_id uuid REFERENCES public.clients(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS clients_soggetto_id_idx ON public.clients(soggetto_id);
CREATE INDEX IF NOT EXISTS clients_sede_id_idx ON public.clients(sede_id);

COMMIT;
