-- Eseguire solo dopo aver terminato le prove.
-- Elimina esclusivamente i 10 movimenti creati da demo-contabilita-grafici.sql.
-- Non elimina altri movimenti, ricorrenze, saldi o anagrafiche.

BEGIN;

DELETE FROM public.contabilita_movimenti
WHERE note = 'DEMO_GRAFICI_20261116_5E5U'
  AND riferimento IN (
      'DEMO-GRAFICO-E01', 'DEMO-GRAFICO-E02', 'DEMO-GRAFICO-E03',
      'DEMO-GRAFICO-E04', 'DEMO-GRAFICO-E05',
      'DEMO-GRAFICO-U01', 'DEMO-GRAFICO-U02', 'DEMO-GRAFICO-U03',
      'DEMO-GRAFICO-U04', 'DEMO-GRAFICO-U05'
  )
RETURNING riferimento, tipo, controparte, importo;

COMMIT;
