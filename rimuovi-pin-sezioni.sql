-- Rimozione completa del sistema "PIN sezioni protette" da questo progetto Supabase
-- (creato per errore: appartiene a un altro programma).
--
-- ATTENZIONE: prima di eseguirlo va scollegato il frontend, altrimenti:
--   - gestione-contabilita.html resta bloccata sulla modale PIN ("Verifica non disponibile")
--   - gestione-utenti.html fallisce sul salvataggio utente (RPC set_pin_sezioni mancante)
-- File coinvolti: gestione-contabilita.html (PinSezioni.proteggi / bloccaSezione), gestione-utenti.html
-- (flag "PIN Attivo" + salvaPinSezioni), pin-sezioni.js.
--
-- Rollback: rieseguire add-pin-sezioni.sql + fix-pin-sezioni-pgcrypto.sql.

BEGIN;

-- 1. Policy RLS contabilita_*: ripristino della versione originale di create-contabilita.sql
DROP POLICY IF EXISTS contabilita_movimenti_all ON public.contabilita_movimenti;
CREATE POLICY contabilita_movimenti_all ON public.contabilita_movimenti
    FOR ALL TO authenticated USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS contabilita_ricorrenti_all ON public.contabilita_ricorrenti;
CREATE POLICY contabilita_ricorrenti_all ON public.contabilita_ricorrenti
    FOR ALL TO authenticated USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS contabilita_saldi_all ON public.contabilita_saldi;
CREATE POLICY contabilita_saldi_all ON public.contabilita_saldi
    FOR ALL TO authenticated USING (true) WITH CHECK (true);

-- 2. RPC esposte al frontend
DROP FUNCTION IF EXISTS public.set_pin_sezioni(UUID, BOOLEAN, TEXT);
DROP FUNCTION IF EXISTS public.chiudi_pin_sezioni();
DROP FUNCTION IF EXISTS public.verifica_pin_sezioni(TEXT);
DROP FUNCTION IF EXISTS public.pin_sezioni_stato();

-- 3. Helper interni (pin_sezioni_ok dopo le policy che la usavano)
DROP FUNCTION IF EXISTS public.pin_sezioni_ok();
DROP FUNCTION IF EXISTS public.pin_sezioni_check(TEXT, TEXT);
DROP FUNCTION IF EXISTS public.pin_sezioni_hash(TEXT);
DROP FUNCTION IF EXISTS public.pin_sezioni_me();

-- 4. Tabella riservata e flag utente
DROP TABLE IF EXISTS public.users_pin_sezioni;
ALTER TABLE public.users DROP COLUMN IF EXISTS pin_sezioni_attivo;

COMMIT;

-- pgcrypto NON viene rimossa: e' un'estensione standard di Supabase usata anche altrove.

-- Verifica (tutte le query devono restituire 0 righe)
SELECT proname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public' AND proname LIKE '%pin_sezioni%';
SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'users_pin_sezioni';
SELECT column_name FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'users' AND column_name = 'pin_sezioni_attivo';
SELECT policyname, qual FROM pg_policies WHERE schemaname = 'public' AND tablename LIKE 'contabilita_%' AND qual LIKE '%pin_sezioni%';
