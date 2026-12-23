-- Consente di correggere la quantità di un reso aggiornando il magazzino
-- esclusivamente per la differenza rispetto alla quantità già registrata.
CREATE OR REPLACE FUNCTION public.gestisci_modifica_reso_fornitore()
RETURNS TRIGGER
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    giacenza_prima_valore DECIMAL(10,2);
    giacenza_dopo_valore DECIMAL(10,2);
    differenza_quantita DECIMAL(10,2);
    quantita_massima_ordine DECIMAL(10,2);
BEGIN
    IF NEW.tipo_origine IS DISTINCT FROM OLD.tipo_origine
       OR NEW.prodotto_id IS DISTINCT FROM OLD.prodotto_id
       OR NEW.fornitore_id IS DISTINCT FROM OLD.fornitore_id
       OR NEW.ordine_fornitore_id IS DISTINCT FROM OLD.ordine_fornitore_id
       OR NEW.ordine_item_id IS DISTINCT FROM OLD.ordine_item_id
       OR NEW.data_segnalazione IS DISTINCT FROM OLD.data_segnalazione THEN
        RAISE EXCEPTION 'Origine, fornitore, prodotto e data del reso non sono modificabili dopo lo scarico';
    END IF;

    IF NEW.quantita < 1 OR NEW.quantita <> TRUNC(NEW.quantita) THEN
        RAISE EXCEPTION 'La quantità del reso deve essere un numero intero maggiore di zero';
    END IF;

    IF NEW.tipo_origine = 'ordine' THEN
        SELECT CASE
            WHEN COALESCE(quantita_ricevuta, 0) > 0 THEN quantita_ricevuta
            ELSE quantita_ordinata
        END
        INTO quantita_massima_ordine
        FROM ordini_fornitore_items
        WHERE id = NEW.ordine_item_id;

        IF NEW.quantita > COALESCE(quantita_massima_ordine, 0) THEN
            RAISE EXCEPTION 'Quantità massima restituibile: %', quantita_massima_ordine;
        END IF;
    END IF;

    IF OLD.stato <> 'annullato' AND NEW.stato = 'annullato' THEN
        SELECT COALESCE(giacenza, 0) INTO giacenza_prima_valore
        FROM components WHERE id = OLD.prodotto_id FOR UPDATE;

        giacenza_dopo_valore := giacenza_prima_valore + OLD.quantita;
        UPDATE components SET giacenza = giacenza_dopo_valore WHERE id = OLD.prodotto_id;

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
        SELECT COALESCE(giacenza, 0) INTO giacenza_prima_valore
        FROM components WHERE id = NEW.prodotto_id FOR UPDATE;

        IF giacenza_prima_valore < NEW.quantita THEN
            RAISE EXCEPTION 'Giacenza insufficiente per riattivare il reso: disponibili %, richiesti %',
                giacenza_prima_valore, NEW.quantita;
        END IF;

        giacenza_dopo_valore := giacenza_prima_valore - NEW.quantita;
        UPDATE components SET giacenza = giacenza_dopo_valore WHERE id = NEW.prodotto_id;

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
    ELSIF OLD.stato <> 'annullato' AND NEW.stato <> 'annullato'
          AND NEW.quantita IS DISTINCT FROM OLD.quantita THEN
        differenza_quantita := NEW.quantita - OLD.quantita;

        SELECT COALESCE(giacenza, 0) INTO giacenza_prima_valore
        FROM components WHERE id = NEW.prodotto_id FOR UPDATE;

        IF differenza_quantita > 0 AND giacenza_prima_valore < differenza_quantita THEN
            RAISE EXCEPTION 'Giacenza insufficiente per aumentare il reso: disponibili %, ulteriori richiesti %',
                giacenza_prima_valore, differenza_quantita;
        END IF;

        giacenza_dopo_valore := giacenza_prima_valore - differenza_quantita;
        UPDATE components SET giacenza = giacenza_dopo_valore WHERE id = NEW.prodotto_id;

        INSERT INTO movimenti_magazzino (
            prodotto_id, ordine_fornitore_id, reso_fornitore_id,
            codice, descrizione, tipo_movimento, quantita,
            giacenza_prima, giacenza_dopo, causale,
            data_movimento, created_by, note
        ) VALUES (
            NEW.prodotto_id, NEW.ordine_fornitore_id, NEW.id,
            NEW.codice, NEW.descrizione, 'rettifica_reso', -differenza_quantita,
            giacenza_prima_valore, giacenza_dopo_valore,
            'Rettifica reso fornitore ' || NEW.numero ||
                ' da ' || OLD.quantita || ' a ' || NEW.quantita,
            NOW(), NEW.created_by,
            CASE
                WHEN differenza_quantita > 0 THEN 'Scarico aggiuntivo'
                ELSE 'Reintegro per riduzione quantità resa'
            END
        );
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$ BEGIN
    RAISE NOTICE 'Modifica quantità resi con rettifica differenziale attivata';
END $$;