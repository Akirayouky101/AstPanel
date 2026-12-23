-- Collega un danno prima all'ordine interno e poi all'ordine fornitore.
ALTER TABLE public.danni_lavorazione
    ADD COLUMN IF NOT EXISTS ordine_interno_id UUID
    REFERENCES public.ordini_interni(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_danni_lavorazione_ordine_interno
    ON public.danni_lavorazione(ordine_interno_id);

COMMENT ON COLUMN public.danni_lavorazione.ordine_interno_id IS
    'Ordine interno che avvia il riapprovvigionamento; resta da completare finche manca l ordine fornitore';