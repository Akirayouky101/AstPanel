-- Codice, seriale e barcode univoci per tutte le lavorazioni, incluse quelle collegate.
CREATE SEQUENCE IF NOT EXISTS public.tasks_seriale_lavorazione_seq;

ALTER TABLE public.tasks
    ADD COLUMN IF NOT EXISTS seriale_lavorazione BIGINT,
    ADD COLUMN IF NOT EXISTS codice_lavorazione VARCHAR(30),
    ADD COLUMN IF NOT EXISTS barcode_lavorazione VARCHAR(100);

DO $$
DECLARE
    task_record RECORD;
    nuovo_seriale BIGINT;
BEGIN
    PERFORM setval(
        'public.tasks_seriale_lavorazione_seq',
        GREATEST(COALESCE((SELECT MAX(seriale_lavorazione) FROM public.tasks), 0), 1),
        EXISTS (SELECT 1 FROM public.tasks WHERE seriale_lavorazione IS NOT NULL)
    );

    FOR task_record IN
        SELECT id
        FROM public.tasks
        WHERE seriale_lavorazione IS NULL
        ORDER BY created_at NULLS LAST, id
    LOOP
        nuovo_seriale := nextval('public.tasks_seriale_lavorazione_seq');
        UPDATE public.tasks
        SET seriale_lavorazione = nuovo_seriale,
            codice_lavorazione = COALESCE(NULLIF(codice_lavorazione, ''), 'LAV-' || LPAD(nuovo_seriale::TEXT, 8, '0')),
            barcode_lavorazione = COALESCE(NULLIF(barcode_lavorazione, ''), 'AST-LAV-' || LPAD(nuovo_seriale::TEXT, 8, '0'))
        WHERE id = task_record.id;
    END LOOP;

    UPDATE public.tasks
    SET codice_lavorazione = 'LAV-' || LPAD(seriale_lavorazione::TEXT, 8, '0')
    WHERE codice_lavorazione IS NULL OR codice_lavorazione = '';

    UPDATE public.tasks
    SET barcode_lavorazione = 'AST-LAV-' || LPAD(seriale_lavorazione::TEXT, 8, '0')
    WHERE barcode_lavorazione IS NULL OR barcode_lavorazione = '';

    PERFORM setval(
        'public.tasks_seriale_lavorazione_seq',
        GREATEST(COALESCE((SELECT MAX(seriale_lavorazione) FROM public.tasks), 0), 1),
        EXISTS (SELECT 1 FROM public.tasks WHERE seriale_lavorazione IS NOT NULL)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.assegna_identificativi_lavorazione()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF NEW.seriale_lavorazione IS NULL THEN
        NEW.seriale_lavorazione := nextval('public.tasks_seriale_lavorazione_seq');
    END IF;
    IF NEW.codice_lavorazione IS NULL OR NEW.codice_lavorazione = '' THEN
        NEW.codice_lavorazione := 'LAV-' || LPAD(NEW.seriale_lavorazione::TEXT, 8, '0');
    END IF;
    IF NEW.barcode_lavorazione IS NULL OR NEW.barcode_lavorazione = '' THEN
        NEW.barcode_lavorazione := 'AST-LAV-' || LPAD(NEW.seriale_lavorazione::TEXT, 8, '0');
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS assegna_identificativi_lavorazione ON public.tasks;
CREATE TRIGGER assegna_identificativi_lavorazione
    BEFORE INSERT ON public.tasks
    FOR EACH ROW EXECUTE FUNCTION public.assegna_identificativi_lavorazione();

CREATE UNIQUE INDEX IF NOT EXISTS idx_tasks_seriale_lavorazione
    ON public.tasks(seriale_lavorazione);
CREATE UNIQUE INDEX IF NOT EXISTS idx_tasks_codice_lavorazione
    ON public.tasks(codice_lavorazione);
CREATE UNIQUE INDEX IF NOT EXISTS idx_tasks_barcode_lavorazione
    ON public.tasks(barcode_lavorazione);
CREATE INDEX IF NOT EXISTS idx_tasks_parent_identificativi
    ON public.tasks(parent_task_id, codice_lavorazione);

ALTER TABLE public.tasks
    ALTER COLUMN seriale_lavorazione SET NOT NULL,
    ALTER COLUMN codice_lavorazione SET NOT NULL,
    ALTER COLUMN barcode_lavorazione SET NOT NULL;

COMMENT ON COLUMN public.tasks.seriale_lavorazione IS 'Seriale numerico progressivo univoco della lavorazione';
COMMENT ON COLUMN public.tasks.codice_lavorazione IS 'Codice leggibile univoco della lavorazione';
COMMENT ON COLUMN public.tasks.barcode_lavorazione IS 'Valore CODE128 univoco scansionabile della lavorazione';