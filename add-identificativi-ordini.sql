-- Identificativi univoci per ordini interni e ordini fornitori, inclusi gli storici.
CREATE SEQUENCE IF NOT EXISTS public.ordini_interni_seriale_seq;
CREATE SEQUENCE IF NOT EXISTS public.ordini_fornitore_seriale_seq;

ALTER TABLE public.ordini_interni
    ADD COLUMN IF NOT EXISTS seriale_ordine BIGINT,
    ADD COLUMN IF NOT EXISTS codice_ordine VARCHAR(30),
    ADD COLUMN IF NOT EXISTS barcode_ordine VARCHAR(100);

ALTER TABLE public.ordini_fornitore
    ADD COLUMN IF NOT EXISTS seriale_ordine BIGINT,
    ADD COLUMN IF NOT EXISTS codice_ordine VARCHAR(30),
    ADD COLUMN IF NOT EXISTS barcode_ordine VARCHAR(100);

DO $$
DECLARE
    ordine_record RECORD;
    nuovo_seriale BIGINT;
BEGIN
    PERFORM setval(
        'public.ordini_interni_seriale_seq',
        GREATEST(COALESCE((SELECT MAX(seriale_ordine) FROM public.ordini_interni), 0), 1),
        EXISTS (SELECT 1 FROM public.ordini_interni WHERE seriale_ordine IS NOT NULL)
    );

    FOR ordine_record IN
        SELECT id FROM public.ordini_interni
        WHERE seriale_ordine IS NULL
        ORDER BY created_at NULLS LAST, id
    LOOP
        nuovo_seriale := nextval('public.ordini_interni_seriale_seq');
        UPDATE public.ordini_interni
        SET seriale_ordine = nuovo_seriale,
            codice_ordine = COALESCE(NULLIF(codice_ordine, ''), 'OI-' || LPAD(nuovo_seriale::TEXT, 8, '0')),
            barcode_ordine = COALESCE(NULLIF(barcode_ordine, ''), 'AST-OI-' || LPAD(nuovo_seriale::TEXT, 8, '0'))
        WHERE id = ordine_record.id;
    END LOOP;

    UPDATE public.ordini_interni
    SET codice_ordine = 'OI-' || LPAD(seriale_ordine::TEXT, 8, '0')
    WHERE codice_ordine IS NULL OR codice_ordine = '';
    UPDATE public.ordini_interni
    SET barcode_ordine = 'AST-OI-' || LPAD(seriale_ordine::TEXT, 8, '0')
    WHERE barcode_ordine IS NULL OR barcode_ordine = '';

    PERFORM setval(
        'public.ordini_interni_seriale_seq',
        GREATEST(COALESCE((SELECT MAX(seriale_ordine) FROM public.ordini_interni), 0), 1),
        EXISTS (SELECT 1 FROM public.ordini_interni WHERE seriale_ordine IS NOT NULL)
    );

    PERFORM setval(
        'public.ordini_fornitore_seriale_seq',
        GREATEST(COALESCE((SELECT MAX(seriale_ordine) FROM public.ordini_fornitore), 0), 1),
        EXISTS (SELECT 1 FROM public.ordini_fornitore WHERE seriale_ordine IS NOT NULL)
    );

    FOR ordine_record IN
        SELECT id FROM public.ordini_fornitore
        WHERE seriale_ordine IS NULL
        ORDER BY created_at NULLS LAST, id
    LOOP
        nuovo_seriale := nextval('public.ordini_fornitore_seriale_seq');
        UPDATE public.ordini_fornitore
        SET seriale_ordine = nuovo_seriale,
            codice_ordine = COALESCE(NULLIF(codice_ordine, ''), 'OF-' || LPAD(nuovo_seriale::TEXT, 8, '0')),
            barcode_ordine = COALESCE(NULLIF(barcode_ordine, ''), 'AST-OF-' || LPAD(nuovo_seriale::TEXT, 8, '0'))
        WHERE id = ordine_record.id;
    END LOOP;

    UPDATE public.ordini_fornitore
    SET codice_ordine = 'OF-' || LPAD(seriale_ordine::TEXT, 8, '0')
    WHERE codice_ordine IS NULL OR codice_ordine = '';
    UPDATE public.ordini_fornitore
    SET barcode_ordine = 'AST-OF-' || LPAD(seriale_ordine::TEXT, 8, '0')
    WHERE barcode_ordine IS NULL OR barcode_ordine = '';

    PERFORM setval(
        'public.ordini_fornitore_seriale_seq',
        GREATEST(COALESCE((SELECT MAX(seriale_ordine) FROM public.ordini_fornitore), 0), 1),
        EXISTS (SELECT 1 FROM public.ordini_fornitore WHERE seriale_ordine IS NOT NULL)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.assegna_identificativi_ordine_interno()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF NEW.seriale_ordine IS NULL THEN
        NEW.seriale_ordine := nextval('public.ordini_interni_seriale_seq');
    END IF;
    IF NEW.codice_ordine IS NULL OR NEW.codice_ordine = '' THEN
        NEW.codice_ordine := 'OI-' || LPAD(NEW.seriale_ordine::TEXT, 8, '0');
    END IF;
    IF NEW.barcode_ordine IS NULL OR NEW.barcode_ordine = '' THEN
        NEW.barcode_ordine := 'AST-OI-' || LPAD(NEW.seriale_ordine::TEXT, 8, '0');
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.assegna_identificativi_ordine_fornitore()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF NEW.seriale_ordine IS NULL THEN
        NEW.seriale_ordine := nextval('public.ordini_fornitore_seriale_seq');
    END IF;
    IF NEW.codice_ordine IS NULL OR NEW.codice_ordine = '' THEN
        NEW.codice_ordine := 'OF-' || LPAD(NEW.seriale_ordine::TEXT, 8, '0');
    END IF;
    IF NEW.barcode_ordine IS NULL OR NEW.barcode_ordine = '' THEN
        NEW.barcode_ordine := 'AST-OF-' || LPAD(NEW.seriale_ordine::TEXT, 8, '0');
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS assegna_identificativi_ordine_interno ON public.ordini_interni;
CREATE TRIGGER assegna_identificativi_ordine_interno
    BEFORE INSERT ON public.ordini_interni
    FOR EACH ROW EXECUTE FUNCTION public.assegna_identificativi_ordine_interno();

DROP TRIGGER IF EXISTS assegna_identificativi_ordine_fornitore ON public.ordini_fornitore;
CREATE TRIGGER assegna_identificativi_ordine_fornitore
    BEFORE INSERT ON public.ordini_fornitore
    FOR EACH ROW EXECUTE FUNCTION public.assegna_identificativi_ordine_fornitore();

CREATE UNIQUE INDEX IF NOT EXISTS idx_ordini_interni_seriale_ordine ON public.ordini_interni(seriale_ordine);
CREATE UNIQUE INDEX IF NOT EXISTS idx_ordini_interni_codice_ordine ON public.ordini_interni(codice_ordine);
CREATE UNIQUE INDEX IF NOT EXISTS idx_ordini_interni_barcode_ordine ON public.ordini_interni(barcode_ordine);
CREATE UNIQUE INDEX IF NOT EXISTS idx_ordini_fornitore_seriale_ordine ON public.ordini_fornitore(seriale_ordine);
CREATE UNIQUE INDEX IF NOT EXISTS idx_ordini_fornitore_codice_ordine ON public.ordini_fornitore(codice_ordine);
CREATE UNIQUE INDEX IF NOT EXISTS idx_ordini_fornitore_barcode_ordine ON public.ordini_fornitore(barcode_ordine);

ALTER TABLE public.ordini_interni
    ALTER COLUMN seriale_ordine SET NOT NULL,
    ALTER COLUMN codice_ordine SET NOT NULL,
    ALTER COLUMN barcode_ordine SET NOT NULL;
ALTER TABLE public.ordini_fornitore
    ALTER COLUMN seriale_ordine SET NOT NULL,
    ALTER COLUMN codice_ordine SET NOT NULL,
    ALTER COLUMN barcode_ordine SET NOT NULL;