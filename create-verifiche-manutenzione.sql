-- Schede di manutenzione impianti Tecnoalarm.
-- Eseguire una volta nel Supabase SQL Editor prima di usare la nuova pagina.

CREATE TABLE IF NOT EXISTS public.verifiche_manutenzione (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    cliente TEXT NOT NULL,
    indirizzo TEXT,
    id_centrale TEXT,
    attivita JSONB NOT NULL DEFAULT '{}'::jsonb,
    controlli JSONB NOT NULL DEFAULT '[]'::jsonb,
    controlli_testo JSONB NOT NULL DEFAULT '[]'::jsonb,
    misure JSONB NOT NULL DEFAULT '[]'::jsonb,
    note TEXT,
    livello_gsm TEXT,
    operatore TEXT,
    versione_firmware TEXT,
    luogo_data TEXT,
    cliente_firma TEXT,
    data_verifica DATE NOT NULL DEFAULT CURRENT_DATE,
    created_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_verifiche_manutenzione_data
    ON public.verifiche_manutenzione(data_verifica DESC);
CREATE INDEX IF NOT EXISTS idx_verifiche_manutenzione_cliente
    ON public.verifiche_manutenzione(cliente);

CREATE OR REPLACE FUNCTION public.update_verifiche_manutenzione_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_verifiche_manutenzione_updated_at
    ON public.verifiche_manutenzione;
CREATE TRIGGER trg_verifiche_manutenzione_updated_at
    BEFORE UPDATE ON public.verifiche_manutenzione
    FOR EACH ROW
    EXECUTE FUNCTION public.update_verifiche_manutenzione_updated_at();

ALTER TABLE public.verifiche_manutenzione ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS verifiche_manutenzione_authenticated
    ON public.verifiche_manutenzione;
CREATE POLICY verifiche_manutenzione_authenticated
    ON public.verifiche_manutenzione
    FOR ALL TO authenticated
    USING (true)
    WITH CHECK (true);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.verifiche_manutenzione
    TO authenticated;