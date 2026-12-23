-- Sincronizza i componenti effettivi di una lavorazione con il magazzino impegnato.
-- Eseguire una volta nel SQL Editor di Supabase.

ALTER TABLE task_components
    ALTER COLUMN quantita TYPE DECIMAL(12,2) USING quantita::DECIMAL(12,2);

CREATE OR REPLACE FUNCTION sync_lavorazione_impegno(
    p_task_id UUID,
    p_component_id UUID
)
RETURNS VOID AS $$
DECLARE
    v_quantita DECIMAL(12,2);
    v_stato_task TEXT;
    v_impegno_id UUID;
    v_user_id UUID;
BEGIN
    IF p_task_id IS NULL OR p_component_id IS NULL THEN
        RETURN;
    END IF;

    SELECT stato INTO v_stato_task
    FROM tasks
    WHERE id = p_task_id;

    SELECT COALESCE(SUM(quantita), 0) INTO v_quantita
    FROM task_components
    WHERE task_id = p_task_id
      AND component_id = p_component_id;

    SELECT id INTO v_impegno_id
    FROM impegni_magazzino
    WHERE lavorazione_id = p_task_id
      AND prodotto_id = p_component_id
      AND stato = 'attivo'
    ORDER BY created_at, id
    LIMIT 1;

    IF v_quantita <= 0 OR v_stato_task IN ('completato', 'annullato') OR v_stato_task IS NULL THEN
        UPDATE impegni_magazzino
        SET stato = 'annullato'
        WHERE lavorazione_id = p_task_id
          AND prodotto_id = p_component_id
          AND stato = 'attivo';
        RETURN;
    END IF;

    IF v_impegno_id IS NULL THEN
        SELECT id INTO v_user_id
        FROM users
        WHERE auth_id = auth.uid()
        LIMIT 1;

        INSERT INTO impegni_magazzino (
            prodotto_id,
            quantita_impegnata,
            tipo_impegno,
            lavorazione_id,
            stato,
            created_by,
            note
        ) VALUES (
            p_component_id,
            v_quantita,
            'lavorazione',
            p_task_id,
            'attivo',
            v_user_id,
            'Impegno sincronizzato dai componenti della lavorazione'
        );
    ELSE
        UPDATE impegni_magazzino
        SET quantita_impegnata = v_quantita,
            tipo_impegno = 'lavorazione'
        WHERE id = v_impegno_id;

        UPDATE impegni_magazzino
        SET stato = 'annullato'
        WHERE lavorazione_id = p_task_id
          AND prodotto_id = p_component_id
          AND stato = 'attivo'
          AND id <> v_impegno_id;
    END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

CREATE OR REPLACE FUNCTION sync_task_component_impegno()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM sync_lavorazione_impegno(OLD.task_id, OLD.component_id);
        RETURN OLD;
    END IF;

    IF TG_OP = 'UPDATE'
       AND (OLD.task_id IS DISTINCT FROM NEW.task_id
            OR OLD.component_id IS DISTINCT FROM NEW.component_id) THEN
        PERFORM sync_lavorazione_impegno(OLD.task_id, OLD.component_id);
    END IF;

    PERFORM sync_lavorazione_impegno(NEW.task_id, NEW.component_id);
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trigger_sync_task_component_impegno ON task_components;
CREATE TRIGGER trigger_sync_task_component_impegno
    AFTER INSERT OR UPDATE OR DELETE ON task_components
    FOR EACH ROW
    EXECUTE FUNCTION sync_task_component_impegno();

CREATE OR REPLACE FUNCTION completa_lavorazione_con_impegno()
RETURNS TRIGGER AS $$
DECLARE
    v_user_id UUID;
    v_impegno RECORD;
    v_giacenza_prima DECIMAL(12,2);
BEGIN
    IF NEW.stato = 'completato' AND OLD.stato IS DISTINCT FROM 'completato' THEN
        SELECT id INTO v_user_id
        FROM users
        WHERE auth_id = auth.uid()
        LIMIT 1;

        FOR v_impegno IN
            SELECT *
            FROM impegni_magazzino
            WHERE lavorazione_id = NEW.id
              AND stato = 'attivo'
            FOR UPDATE
        LOOP
            SELECT quantita_disponibile INTO v_giacenza_prima
            FROM components
            WHERE id = v_impegno.prodotto_id
            FOR UPDATE;

            UPDATE components
            SET quantita_disponibile = quantita_disponibile - v_impegno.quantita_impegnata
            WHERE id = v_impegno.prodotto_id;

            INSERT INTO movimenti_magazzino (
                prodotto_id,
                tipo_movimento,
                quantita,
                giacenza_prima,
                giacenza_dopo,
                causale,
                data_movimento,
                created_by
            ) VALUES (
                v_impegno.prodotto_id,
                'uscita',
                -v_impegno.quantita_impegnata,
                v_giacenza_prima,
                v_giacenza_prima - v_impegno.quantita_impegnata,
                'Completamento lavorazione: ' || NEW.titolo,
                NOW(),
                v_user_id
            );

            UPDATE impegni_magazzino
            SET stato = 'completato',
                completed_at = NOW()
            WHERE id = v_impegno.id;
        END LOOP;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trigger_scarica_componenti ON tasks;
DROP TRIGGER IF EXISTS trigger_completa_lavorazione_con_impegno ON tasks;
CREATE TRIGGER trigger_completa_lavorazione_con_impegno
    AFTER UPDATE ON tasks
    FOR EACH ROW
    EXECUTE FUNCTION completa_lavorazione_con_impegno();

-- Allinea anche le lavorazioni già esistenti.
DO $$
DECLARE
    v_row RECORD;
BEGIN
    FOR v_row IN
        SELECT DISTINCT task_id, component_id
        FROM task_components
        WHERE task_id IS NOT NULL
          AND component_id IS NOT NULL
    LOOP
        PERFORM sync_lavorazione_impegno(v_row.task_id, v_row.component_id);
    END LOOP;
END;
$$;
