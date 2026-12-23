-- Aggiunge colonna per persistere le sezioni cliente negli ordini interni
-- Necessario per mantenere i clienti selezionati anche quando non hanno ancora articoli assegnati

ALTER TABLE ordini_interni
ADD COLUMN IF NOT EXISTS clienti_sezioni JSONB DEFAULT '[]'::jsonb;
