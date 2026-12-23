-- Eseguire nel SQL Editor di Supabase.
-- Inserisce 5 entrate e 5 uscite fittizie nelle prime due aziende attive,
-- ordinate per nome. Non modifica anagrafiche, saldi o ricorrenze.
-- Le Ri.Ba. usano giorni esatti dalla data del documento, poi fine mese.
-- Rieseguire lo script non duplica i movimenti DEMO gia' presenti.
-- Per rimuoverli usare rimuovi-demo-contabilita-grafici.sql.

BEGIN;

DO $$
DECLARE
    aziende_demo UUID[];
    marcatore CONSTANT TEXT := 'DEMO_GRAFICI_20261116_5E5U';
BEGIN
    aziende_demo := ARRAY(
        SELECT id FROM public.aziende
        WHERE attiva IS DISTINCT FROM FALSE
        ORDER BY nome, id
        LIMIT 2
    );
    IF cardinality(aziende_demo) <> 2 THEN
        RAISE EXCEPTION 'La demo richiede due aziende attive. Nessun movimento inserito.';
    END IF;

    WITH demo (azienda, tipo, controparte, descrizione, categoria, importo,
               data_documento, stato, data_pagamento, metodo, riferimento) AS (
        VALUES
        (1, 'entrata', 'DEMO - Cliente Alfa', 'Ri.Ba. ottobre incassata il 2 novembre', 'fattura_cliente', 10331.29,
         DATE '2026-09-01', 'pagato', DATE '2026-11-02', 'riba_60', 'DEMO-GRAFICO-E01'),
        (1, 'entrata', 'DEMO - Cliente Beta', 'Ri.Ba. 30 gg ancora da incassare', 'fattura_cliente', 4800.00,
         DATE '2026-09-15', 'previsto', NULL::DATE, 'riba_30', 'DEMO-GRAFICO-E02'),
        (1, 'entrata', 'DEMO - Cliente Gamma', 'Bonifico incassato nello stesso mese', 'fattura_cliente', 3200.00,
         DATE '2026-10-10', 'pagato', DATE '2026-10-20', 'bonifico', 'DEMO-GRAFICO-E03'),
        (2, 'entrata', 'DEMO - Cliente Delta', 'Ri.Ba. 90 gg ottobre incassata a novembre', 'fattura_cliente', 7500.00,
         DATE '2026-08-01', 'pagato', DATE '2026-11-05', 'riba_90', 'DEMO-GRAFICO-E04'),
        (2, 'entrata', 'DEMO - Cliente Epsilon', 'Ri.Ba. 120 gg in scadenza a dicembre', 'fattura_cliente', 9000.00,
         DATE '2026-08-15', 'previsto', NULL::DATE, 'riba_120', 'DEMO-GRAFICO-E05'),
        (1, 'uscita', 'DEMO - Fornitore Alfa', 'Ri.Ba. ottobre pagata il 3 novembre', 'fornitore', 2400.00,
         DATE '2026-09-01', 'pagato', DATE '2026-11-03', 'riba_60', 'DEMO-GRAFICO-U01'),
        (1, 'uscita', 'DEMO - Agenzia delle Entrate', 'F24 pagato a ottobre', 'tasse', 1500.00,
         DATE '2026-10-16', 'pagato', DATE '2026-10-16', 'f24', 'DEMO-GRAFICO-U02'),
        (2, 'uscita', 'DEMO - Fornitore Beta', 'Ri.Ba. 30 gg ottobre pagata a novembre', 'fornitore', 3600.00,
         DATE '2026-10-01', 'pagato', DATE '2026-11-02', 'riba_30', 'DEMO-GRAFICO-U03'),
        (2, 'uscita', 'DEMO - Unicredit', 'Ri.Ba. 90 gg da pagare a novembre', 'finanziamento', 1800.00,
         DATE '2026-08-20', 'previsto', NULL::DATE, 'riba_90', 'DEMO-GRAFICO-U04'),
        (2, 'uscita', 'DEMO - Fornitore Gamma', 'Ri.Ba. 120 gg da pagare a dicembre', 'fornitore', 4500.00,
         DATE '2026-08-15', 'previsto', NULL::DATE, 'riba_120', 'DEMO-GRAFICO-U05')
    )
    INSERT INTO public.contabilita_movimenti (
        azienda_id, tipo, controparte, descrizione, categoria, importo,
        data_riferimento, mese_competenza, stato, data_pagamento,
        importo_pagato, metodo, riferimento, note
    )
    SELECT aziende_demo[d.azienda], d.tipo, d.controparte, d.descrizione, d.categoria, d.importo,
           d.data_documento,
           date_trunc('month', d.data_documento + CASE
               WHEN d.metodo LIKE 'riba_%' THEN substring(d.metodo FROM 6)::INTEGER
               ELSE 0
           END)::DATE,
           d.stato, d.data_pagamento, CASE WHEN d.stato = 'pagato' THEN d.importo END,
           d.metodo, d.riferimento, marcatore
    FROM demo d
    WHERE NOT EXISTS (
        SELECT 1 FROM public.contabilita_movimenti m
        WHERE m.note = marcatore AND m.riferimento = d.riferimento
    );

    IF (SELECT count(*) FROM public.contabilita_movimenti WHERE note = marcatore AND tipo = 'entrata') <> 5
       OR (SELECT count(*) FROM public.contabilita_movimenti WHERE note = marcatore AND tipo = 'uscita') <> 5 THEN
        RAISE EXCEPTION 'Verifica demo fallita: devono esserci esattamente 5 entrate e 5 uscite. Operazione annullata.';
    END IF;
END;
$$;

COMMIT;

SELECT a.nome AS azienda, m.tipo, m.riferimento, m.controparte,
       m.importo, m.metodo, m.data_riferimento AS data_documento,
       CASE WHEN m.metodo LIKE 'riba_%'
           THEN (m.mese_competenza + INTERVAL '1 month - 1 day')::DATE
           WHEN m.tipo = 'uscita' THEN m.data_riferimento
       END AS scadenza,
       m.mese_competenza AS mese_previsione, m.stato, m.data_pagamento
FROM public.contabilita_movimenti m
JOIN public.aziende a ON a.id = m.azienda_id
WHERE m.note = 'DEMO_GRAFICI_20261116_5E5U'
ORDER BY a.nome, m.tipo, m.riferimento;

-- Risultati attesi SOLO per questa demo, sommando le due aziende:
-- Ottobre 2026:  incassi 3.200,00; pagamenti 1.500,00.
-- Novembre 2026: incassi 17.831,29; pagamenti 6.000,00.
-- Tutti i periodi: entrate previste 34.831,29; uscite previste 13.800,00.
