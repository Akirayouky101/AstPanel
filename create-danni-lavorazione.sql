-- Componenti danneggiati durante una lavorazione e relativo scarico magazzino.
CREATE TABLE IF NOT EXISTS public.danni_lavorazione (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    lavorazione_id UUID NOT NULL REFERENCES public.tasks(id) ON DELETE RESTRICT,
    prodotto_id UUID NOT NULL REFERENCES public.components(id) ON DELETE RESTRICT,
    responsabile_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
    ordine_interno_id UUID REFERENCES public.ordini_interni(id) ON DELETE SET NULL,
    ordine_fornitore_id UUID REFERENCES public.ordini_fornitore(id) ON DELETE SET NULL,
    codice VARCHAR(100),
    descrizione TEXT NOT NULL,
    quantita INTEGER NOT NULL CHECK (quantita > 0),
    causa VARCHAR(40) NOT NULL CHECK (causa IN (
        'errore_installazione', 'collegamento_errato', 'urto_caduta',
        'sovratensione', 'uso_improprio', 'difetto_rilevato', 'altro'
    )),
    dinamica TEXT,
    stato VARCHAR(30) NOT NULL DEFAULT 'da_riordinare' CHECK (stato IN (
        'da_riordinare', 'riordinato', 'reintegrato', 'annullato'
    )),
    data_danno DATE NOT NULL DEFAULT CURRENT_DATE,
    registrato_da UUID REFERENCES public.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.movimenti_magazzino
    ADD COLUMN IF NOT EXISTS danno_lavorazione_id UUID
    REFERENCES public.danni_lavorazione(id) ON DELETE SET NULL;

DROP INDEX IF EXISTS public.idx_movimenti_danno_lavorazione;
CREATE INDEX idx_movimenti_danno_lavorazione
    ON public.movimenti_magazzino(danno_lavorazione_id)
    WHERE danno_lavorazione_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_danni_lavorazione_task ON public.danni_lavorazione(lavorazione_id);
CREATE INDEX IF NOT EXISTS idx_danni_lavorazione_prodotto ON public.danni_lavorazione(prodotto_id);
CREATE INDEX IF NOT EXISTS idx_danni_lavorazione_ordine_interno ON public.danni_lavorazione(ordine_interno_id);
CREATE INDEX IF NOT EXISTS idx_danni_lavorazione_stato ON public.danni_lavorazione(stato);
CREATE INDEX IF NOT EXISTS idx_danni_lavorazione_data ON public.danni_lavorazione(data_danno DESC);

CREATE OR REPLACE FUNCTION public.registra_danno_lavorazione()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    giacenza_prima_valore DECIMAL(10,2);
    giacenza_dopo_valore DECIMAL(10,2);
    lavorazione_titolo TEXT;
BEGIN
    SELECT COALESCE(giacenza, 0)
    INTO giacenza_prima_valore
    FROM public.components
    WHERE id = NEW.prodotto_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Prodotto non trovato in magazzino';
    END IF;
    IF giacenza_prima_valore < NEW.quantita THEN
        RAISE EXCEPTION 'Giacenza insufficiente: disponibili %, danneggiati %',
            giacenza_prima_valore, NEW.quantita;
    END IF;

    SELECT titolo INTO lavorazione_titolo
    FROM public.tasks WHERE id = NEW.lavorazione_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lavorazione non trovata';
    END IF;

    giacenza_dopo_valore := giacenza_prima_valore - NEW.quantita;
    UPDATE public.components
    SET giacenza = giacenza_dopo_valore
    WHERE id = NEW.prodotto_id;

    INSERT INTO public.movimenti_magazzino (
        prodotto_id, lavorazione_id, danno_lavorazione_id,
        codice, descrizione, tipo_movimento, quantita,
        giacenza_prima, giacenza_dopo, causale,
        data_movimento, created_by, note
    ) VALUES (
        NEW.prodotto_id, NEW.lavorazione_id, NEW.id,
        NEW.codice, NEW.descrizione, 'danno_lavorazione', -NEW.quantita,
        giacenza_prima_valore, giacenza_dopo_valore,
        'Componente danneggiato durante la lavorazione: ' || lavorazione_titolo,
        NEW.data_danno::TIMESTAMP AT TIME ZONE 'Europe/Rome',
        NEW.registrato_da, NEW.dinamica
    );

    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.gestisci_modifica_danno_lavorazione()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    giacenza_prima_valore DECIMAL(10,2);
    giacenza_dopo_valore DECIMAL(10,2);
BEGIN
    IF NEW.lavorazione_id IS DISTINCT FROM OLD.lavorazione_id
       OR NEW.prodotto_id IS DISTINCT FROM OLD.prodotto_id
       OR NEW.quantita IS DISTINCT FROM OLD.quantita
       OR NEW.data_danno IS DISTINCT FROM OLD.data_danno THEN
        RAISE EXCEPTION 'Lavorazione, prodotto, quantità e data non sono modificabili dopo lo scarico';
    END IF;

    IF NEW.stato IN ('riordinato', 'reintegrato')
       AND NEW.ordine_fornitore_id IS NULL THEN
        RAISE EXCEPTION 'Per lo stato % è obbligatorio collegare un ordine fornitore', NEW.stato;
    END IF;

    IF OLD.stato = 'reintegrato' AND NEW.stato = 'annullato' THEN
        RAISE EXCEPTION 'Un danno già reintegrato non può essere annullato';
    END IF;

    IF OLD.stato <> 'annullato' AND NEW.stato = 'annullato' THEN
        SELECT COALESCE(giacenza, 0)
        INTO giacenza_prima_valore
        FROM public.components
        WHERE id = OLD.prodotto_id
        FOR UPDATE;

        giacenza_dopo_valore := giacenza_prima_valore + OLD.quantita;
        UPDATE public.components SET giacenza = giacenza_dopo_valore WHERE id = OLD.prodotto_id;
        INSERT INTO public.movimenti_magazzino (
            prodotto_id, lavorazione_id, danno_lavorazione_id,
            codice, descrizione, tipo_movimento, quantita,
            giacenza_prima, giacenza_dopo, causale,
            data_movimento, created_by, note
        ) VALUES (
            OLD.prodotto_id, OLD.lavorazione_id, OLD.id,
            OLD.codice, OLD.descrizione, 'annullamento_danno', OLD.quantita,
            giacenza_prima_valore, giacenza_dopo_valore,
            'Annullamento danno lavorazione e reintegro materiale',
            NOW(), OLD.registrato_da, NEW.dinamica
        );
    ELSIF OLD.stato = 'annullato' AND NEW.stato <> 'annullato' THEN
        RAISE EXCEPTION 'Un danno annullato non può essere riattivato';
    END IF;

    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS danno_lavorazione_scarico ON public.danni_lavorazione;
CREATE TRIGGER danno_lavorazione_scarico
    AFTER INSERT ON public.danni_lavorazione
    FOR EACH ROW EXECUTE FUNCTION public.registra_danno_lavorazione();

DROP TRIGGER IF EXISTS danno_lavorazione_modifica ON public.danni_lavorazione;
CREATE TRIGGER danno_lavorazione_modifica
    BEFORE UPDATE ON public.danni_lavorazione
    FOR EACH ROW EXECUTE FUNCTION public.gestisci_modifica_danno_lavorazione();

ALTER TABLE public.danni_lavorazione ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS danni_lavorazione_select ON public.danni_lavorazione;
DROP POLICY IF EXISTS danni_lavorazione_insert ON public.danni_lavorazione;
DROP POLICY IF EXISTS danni_lavorazione_update ON public.danni_lavorazione;
CREATE POLICY danni_lavorazione_select ON public.danni_lavorazione
    FOR SELECT TO authenticated USING (true);
CREATE POLICY danni_lavorazione_insert ON public.danni_lavorazione
    FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY danni_lavorazione_update ON public.danni_lavorazione
    FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
GRANT SELECT, INSERT, UPDATE ON public.danni_lavorazione TO authenticated;

COMMENT ON TABLE public.danni_lavorazione IS
    'Componenti danneggiati durante lavorazioni, scaricati immediatamente dal magazzino';
