-- =====================================================
-- SCARICO MAGAZZINO AUTOMATICO PER RESI FORNITORI
-- Eseguire dopo create-resi-fornitori.sql
-- =====================================================

ALTER TABLE movimenti_magazzino
    ADD COLUMN IF NOT EXISTS reso_fornitore_id UUID
    REFERENCES resi_fornitori(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_movimenti_reso_fornitore
    ON movimenti_magazzino(reso_fornitore_id);

CREATE OR REPLACE FUNCTION registra_scarico_reso_fornitore()
RETURNS TRIGGER
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    giacenza_prima_valore DECIMAL(10,2);
    giacenza_dopo_valore DECIMAL(10,2);
BEGIN
    IF NEW.stato = 'annullato' THEN
        RETURN NEW;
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

    giacenza_dopo_valore := giacenza_prima_valore - NEW.quantita;

    UPDATE components
    SET giacenza = giacenza_dopo_valore
    WHERE id = NEW.prodotto_id;

    INSERT INTO movimenti_magazzino (
        prodotto_id,
        ordine_fornitore_id,
        reso_fornitore_id,
        codice,
        descrizione,
        tipo_movimento,
        quantita,
        giacenza_prima,
        giacenza_dopo,
        causale,
        data_movimento,
        created_by,
        note
    ) VALUES (
        NEW.prodotto_id,
        NEW.ordine_fornitore_id,
        NEW.id,
        NEW.codice,
        NEW.descrizione,
        'reso',
        -NEW.quantita,
        giacenza_prima_valore,
        giacenza_dopo_valore,
        'Reso fornitore ' || NEW.numero || ' del ' || TO_CHAR(NEW.data_segnalazione, 'DD/MM/YYYY'),
        NEW.data_segnalazione::TIMESTAMP AT TIME ZONE 'Europe/Rome',
        NEW.created_by,
        NEW.dettaglio_motivo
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
    IF NEW.prodotto_id IS DISTINCT FROM OLD.prodotto_id
       OR NEW.ordine_item_id IS DISTINCT FROM OLD.ordine_item_id
       OR NEW.quantita IS DISTINCT FROM OLD.quantita
       OR NEW.data_segnalazione IS DISTINCT FROM OLD.data_segnalazione THEN
        RAISE EXCEPTION 'Prodotto, quantità e data del reso non sono modificabili dopo lo scarico';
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

CREATE OR REPLACE FUNCTION impedisci_eliminazione_reso_fornitore()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 'I resi non possono essere eliminati: impostare lo stato Annullato per reintegrare il prodotto';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS reso_fornitore_scarico_magazzino ON resi_fornitori;
CREATE TRIGGER reso_fornitore_scarico_magazzino
    AFTER INSERT ON resi_fornitori
    FOR EACH ROW
    EXECUTE FUNCTION registra_scarico_reso_fornitore();

DROP TRIGGER IF EXISTS reso_fornitore_gestione_modifica ON resi_fornitori;
CREATE TRIGGER reso_fornitore_gestione_modifica
    BEFORE UPDATE ON resi_fornitori
    FOR EACH ROW
    EXECUTE FUNCTION gestisci_modifica_reso_fornitore();

DROP TRIGGER IF EXISTS reso_fornitore_blocca_eliminazione ON resi_fornitori;
CREATE TRIGGER reso_fornitore_blocca_eliminazione
    BEFORE DELETE ON resi_fornitori
    FOR EACH ROW
    EXECUTE FUNCTION impedisci_eliminazione_reso_fornitore();

-- Recupera eventuali resi creati prima di questa migrazione.
DO $$
DECLARE
    reso RECORD;
    giacenza_prima_valore DECIMAL(10,2);
    giacenza_dopo_valore DECIMAL(10,2);
BEGIN
    FOR reso IN
        SELECT r.*
        FROM resi_fornitori r
        WHERE r.stato <> 'annullato'
          AND r.prodotto_id IS NOT NULL
          AND NOT EXISTS (
              SELECT 1
              FROM movimenti_magazzino m
              WHERE m.reso_fornitore_id = r.id
                AND m.tipo_movimento = 'reso'
          )
        ORDER BY r.created_at
    LOOP
        SELECT COALESCE(giacenza, 0)
        INTO giacenza_prima_valore
        FROM components
        WHERE id = reso.prodotto_id
        FOR UPDATE;

        giacenza_dopo_valore := giacenza_prima_valore - reso.quantita;

        UPDATE components
        SET giacenza = giacenza_dopo_valore
        WHERE id = reso.prodotto_id;

        INSERT INTO movimenti_magazzino (
            prodotto_id, ordine_fornitore_id, reso_fornitore_id,
            codice, descrizione, tipo_movimento, quantita,
            giacenza_prima, giacenza_dopo, causale,
            data_movimento, created_by, note
        ) VALUES (
            reso.prodotto_id, reso.ordine_fornitore_id, reso.id,
            reso.codice, reso.descrizione, 'reso', -reso.quantita,
            giacenza_prima_valore, giacenza_dopo_valore,
            'Reso fornitore ' || reso.numero || ' del ' || TO_CHAR(reso.data_segnalazione, 'DD/MM/YYYY'),
            reso.data_segnalazione::TIMESTAMP AT TIME ZONE 'Europe/Rome',
            reso.created_by, reso.dettaglio_motivo
        );
    END LOOP;
END $$;

DO $$ BEGIN
    RAISE NOTICE 'Scarico automatico e cronologia resi attivati';
END $$;