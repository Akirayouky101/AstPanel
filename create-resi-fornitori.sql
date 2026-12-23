-- =====================================================
-- RESI A FORNITORI
-- Tracciamento prodotti errati, danneggiati o non conformi
-- =====================================================

CREATE TABLE IF NOT EXISTS resi_fornitori (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    numero VARCHAR(50) UNIQUE NOT NULL,

    ordine_fornitore_id UUID REFERENCES ordini_fornitore(id) ON DELETE SET NULL,
    ordine_item_id UUID REFERENCES ordini_fornitore_items(id) ON DELETE SET NULL,
    fornitore_id UUID REFERENCES fornitori(id) ON DELETE SET NULL,
    prodotto_id UUID REFERENCES components(id) ON DELETE SET NULL,

    fornitore_nome VARCHAR(200),
    codice VARCHAR(100),
    descrizione TEXT NOT NULL,
    quantita DECIMAL(10,2) NOT NULL CHECK (quantita > 0),
    um VARCHAR(20) DEFAULT 'pz',

    motivo VARCHAR(30) NOT NULL CHECK (motivo IN (
        'prodotto_errato', 'danneggiato', 'non_conforme',
        'quantita_errata', 'difettoso', 'altro'
    )),
    dettaglio_motivo TEXT,
    stato VARCHAR(30) NOT NULL DEFAULT 'aperto' CHECK (stato IN (
        'aperto', 'autorizzato', 'spedito', 'sostituito',
        'rimborsato', 'chiuso', 'annullato'
    )),

    data_segnalazione DATE NOT NULL DEFAULT CURRENT_DATE,
    data_spedizione DATE,
    data_chiusura DATE,
    corriere VARCHAR(100),
    tracking VARCHAR(200),
    esito_note TEXT,
    note TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by UUID REFERENCES users(id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS idx_resi_fornitori_ordine
    ON resi_fornitori(ordine_fornitore_id);
CREATE INDEX IF NOT EXISTS idx_resi_fornitori_fornitore
    ON resi_fornitori(fornitore_id);
CREATE INDEX IF NOT EXISTS idx_resi_fornitori_prodotto
    ON resi_fornitori(prodotto_id);
CREATE INDEX IF NOT EXISTS idx_resi_fornitori_stato
    ON resi_fornitori(stato);
CREATE INDEX IF NOT EXISTS idx_resi_fornitori_data
    ON resi_fornitori(data_segnalazione DESC);

CREATE OR REPLACE FUNCTION update_resi_fornitori_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS resi_fornitori_updated_at ON resi_fornitori;
CREATE TRIGGER resi_fornitori_updated_at
    BEFORE UPDATE ON resi_fornitori
    FOR EACH ROW
    EXECUTE FUNCTION update_resi_fornitori_updated_at();

CREATE SEQUENCE IF NOT EXISTS resi_fornitori_numero_seq;

CREATE OR REPLACE FUNCTION generate_reso_numero()
RETURNS TEXT
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    anno TEXT := EXTRACT(YEAR FROM CURRENT_DATE)::TEXT;
    progressivo BIGINT := nextval('resi_fornitori_numero_seq');
BEGIN
    RETURN 'RES-' || anno || '-' || LPAD(
        progressivo::TEXT,
        GREATEST(4, LENGTH(progressivo::TEXT)),
        '0'
    );
END;
$$ LANGUAGE plpgsql;

ALTER TABLE resi_fornitori ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "resi_fornitori_select" ON resi_fornitori;
DROP POLICY IF EXISTS "resi_fornitori_insert" ON resi_fornitori;
DROP POLICY IF EXISTS "resi_fornitori_update" ON resi_fornitori;
DROP POLICY IF EXISTS "resi_fornitori_delete" ON resi_fornitori;

CREATE POLICY "resi_fornitori_select" ON resi_fornitori
    FOR SELECT TO authenticated USING (true);
CREATE POLICY "resi_fornitori_insert" ON resi_fornitori
    FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY "resi_fornitori_update" ON resi_fornitori
    FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY "resi_fornitori_delete" ON resi_fornitori
    FOR DELETE TO authenticated USING (true);

GRANT SELECT, INSERT, UPDATE, DELETE ON resi_fornitori TO authenticated;
GRANT EXECUTE ON FUNCTION generate_reso_numero() TO authenticated;

DO $$ BEGIN
    RAISE NOTICE 'Tabella resi_fornitori e funzione generate_reso_numero create';
END $$;