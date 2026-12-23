-- =====================================================
-- RESI SENZA ORDINE: CONSEGNA DIRETTA / CONTO VISIONE
-- Eseguire dopo add-scarico-magazzino-resi.sql
-- =====================================================

ALTER TABLE resi_fornitori
    ADD COLUMN IF NOT EXISTS tipo_origine VARCHAR(30) NOT NULL DEFAULT 'ordine',
    ADD COLUMN IF NOT EXISTS riferimento_consegna VARCHAR(150),
    ADD COLUMN IF NOT EXISTS data_consegna DATE;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'resi_fornitori_tipo_origine_check'
    ) THEN
        ALTER TABLE resi_fornitori
            ADD CONSTRAINT resi_fornitori_tipo_origine_check
            CHECK (tipo_origine IN (
                'ordine', 'consegna_diretta', 'conto_visione', 'prova', 'altro'
            ));
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_resi_fornitori_tipo_origine
    ON resi_fornitori(tipo_origine);

CREATE OR REPLACE FUNCTION registra_scarico_reso_fornitore()
RETURNS TRIGGER
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    giacenza_prima_valore DECIMAL(10,2);
    giacenza_dopo_valore DECIMAL(10,2);
    origine_descrizione TEXT;
BEGIN
    IF NEW.stato = 'annullato' THEN
        RETURN NEW;
    END IF;

    IF NEW.tipo_origine = 'ordine'
       AND (NEW.ordine_fornitore_id IS NULL OR NEW.ordine_item_id IS NULL) THEN
        RAISE EXCEPTION 'Per un reso da ordine sono obbligatori ordine e riga prodotto';
    END IF;

    IF NEW.tipo_origine <> 'ordine'
       AND (NEW.ordine_fornitore_id IS NOT NULL OR NEW.ordine_item_id IS NOT NULL) THEN
        RAISE EXCEPTION 'Un reso senza ordine non può avere riferimenti a righe ordine';
    END IF;

    IF NEW.fornitore_id IS NULL THEN
        RAISE EXCEPTION 'Il fornitore del reso è obbligatorio';
    END IF;

    IF NEW.prodotto_id IS NULL THEN
        RAISE EXCEPTION 'Il prodotto del reso deve essere collegato al magazzino';
    END IF;

    SELECT COALESCE(giacenza, 0)
    INTO giacenza_prima_valore
    FROM components
    WHERE id = NEW.prodotto_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Prodotto % non trovato in magazzino', NEW.prodotto_id;
    END IF;

    IF giacenza_prima_valore < NEW.quantita THEN
        RAISE EXCEPTION 'Giacenza insufficiente: disponibili %, richiesti %',
            giacenza_prima_valore, NEW.quantita;
    END IF;

    giacenza_dopo_valore := giacenza_prima_valore - NEW.quantita;

    UPDATE components
    SET giacenza = giacenza_dopo_valore
    WHERE id = NEW.prodotto_id;

    origine_descrizione := CASE NEW.tipo_origine
        WHEN 'ordine' THEN 'ordine fornitore'
        WHEN 'consegna_diretta' THEN 'consegna diretta'
        WHEN 'conto_visione' THEN 'conto visione'
        WHEN 'prova' THEN 'materiale in prova'
        ELSE 'altra consegna'
    END;

    INSERT INTO movimenti_magazzino (
        prodotto_id, ordine_fornitore_id, reso_fornitore_id,
        codice, descrizione, tipo_movimento, quantita,
        giacenza_prima, giacenza_dopo, causale,
        data_movimento, created_by, note
    ) VALUES (
        NEW.prodotto_id, NEW.ordine_fornitore_id, NEW.id,
        NEW.codice, NEW.descrizione, 'reso', -NEW.quantita,
        giacenza_prima_valore, giacenza_dopo_valore,
        'Reso fornitore ' || NEW.numero || ' da ' || origine_descrizione ||
            CASE
                WHEN NEW.riferimento_consegna IS NOT NULL
                THEN ' - Rif. ' || NEW.riferimento_consegna
                ELSE ''
            END ||
            ' del ' || TO_CHAR(NEW.data_segnalazione, 'DD/MM/YYYY'),
        NEW.data_segnalazione::TIMESTAMP AT TIME ZONE 'Europe/Rome',
        NEW.created_by, NEW.dettaglio_motivo
    );

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION gestisci_modifica_reso_fornitore()
RETURNS TRIGGER
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    giacenza_prima_valore DECIMAL(10,2);
    giacenza_dopo_valore DECIMAL(10,2);
BEGIN
    IF NEW.tipo_origine IS DISTINCT FROM OLD.tipo_origine
       OR NEW.prodotto_id IS DISTINCT FROM OLD.prodotto_id
       OR NEW.fornitore_id IS DISTINCT FROM OLD.fornitore_id
       OR NEW.ordine_fornitore_id IS DISTINCT FROM OLD.ordine_fornitore_id
       OR NEW.ordine_item_id IS DISTINCT FROM OLD.ordine_item_id
       OR NEW.quantita IS DISTINCT FROM OLD.quantita
       OR NEW.data_segnalazione IS DISTINCT FROM OLD.data_segnalazione THEN
        RAISE EXCEPTION 'Origine, fornitore, prodotto, quantità e data del reso non sono modificabili dopo lo scarico';
    END IF;

    IF OLD.stato <> 'annullato' AND NEW.stato = 'annullato' THEN
        SELECT COALESCE(giacenza, 0)
        INTO giacenza_prima_valore
        FROM components
        WHERE id = OLD.prodotto_id
        FOR UPDATE;

        giacenza_dopo_valore := giacenza_prima_valore + OLD.quantita;

        UPDATE components
        SET giacenza = giacenza_dopo_valore
        WHERE id = OLD.prodotto_id;

        INSERT INTO movimenti_magazzino (
            prodotto_id, ordine_fornitore_id, reso_fornitore_id,
            codice, descrizione, tipo_movimento, quantita,
            giacenza_prima, giacenza_dopo, causale,
            data_movimento, created_by
        ) VALUES (
            OLD.prodotto_id, OLD.ordine_fornitore_id, OLD.id,
            OLD.codice, OLD.descrizione, 'annullamento_reso', OLD.quantita,
            giacenza_prima_valore, giacenza_dopo_valore,
            'Annullamento reso fornitore ' || OLD.numero,
            NOW(), OLD.created_by
        );
    ELSIF OLD.stato = 'annullato' AND NEW.stato <> 'annullato' THEN
        SELECT COALESCE(giacenza, 0)
        INTO giacenza_prima_valore
        FROM components
        WHERE id = NEW.prodotto_id
        FOR UPDATE;

        IF giacenza_prima_valore < NEW.quantita THEN
            RAISE EXCEPTION 'Giacenza insufficiente per riattivare il reso';
        END IF;

        giacenza_dopo_valore := giacenza_prima_valore - NEW.quantita;

        UPDATE components
        SET giacenza = giacenza_dopo_valore
        WHERE id = NEW.prodotto_id;

        INSERT INTO movimenti_magazzino (
            prodotto_id, ordine_fornitore_id, reso_fornitore_id,
            codice, descrizione, tipo_movimento, quantita,
            giacenza_prima, giacenza_dopo, causale,
            data_movimento, created_by
        ) VALUES (
            NEW.prodotto_id, NEW.ordine_fornitore_id, NEW.id,
            NEW.codice, NEW.descrizione, 'reso', -NEW.quantita,
            giacenza_prima_valore, giacenza_dopo_valore,
            'Riattivazione reso fornitore ' || NEW.numero,
            NOW(), NEW.created_by
        );
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    RAISE NOTICE 'Origini manuali dei resi attivate';
END $$;