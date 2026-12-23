-- Rimozione tabelle orfane: definite dalle migration del repo ma mai lette/scritte dall'app.
-- Verifica del 2026-09-14 via PostgREST + grep del codice: tutte le tabelle qui sotto hanno 0 righe.
--
-- NON incluse (sembrano orfane ma sono in uso indiretto):
--   inventory_movements  -> RPC registra_movimento_magazzino (Admin/gestione-magazzino.html) + vista movimenti_recenti
--   kit_audit            -> trigger su kits + vista v_kit_storico_completo (storico-audit.html), 41 righe
--   user_availability    -> RPC di availability-checker.js (admin-functional, gestione-lavorazioni, calendario-admin)
--   vehicle_reminders    -> trigger create_auto_reminders su vehicle_maintenance + vista v_upcoming_deadlines (gestione-mezzi.html)
--   warehouse_categories -> embed in task-wizard.js
--
-- Rollback: rieseguire rispettivamente create-approvazione-system.sql,
-- migrations/add-external-integrations.sql, migrations/create-progetti-videosorveglianza.sql.

BEGIN;

-- 1. Approvazione ordini via link/token: RPC mai chiamate da nessuna pagina.
--    (La tabella ha policy SELECT USING (true) per anon: rimuoverla chiude anche quell'esposizione.)
DROP FUNCTION IF EXISTS public.approva_ordine_con_token(TEXT, TEXT);
DROP FUNCTION IF EXISTS public.get_ordine_by_token(TEXT);
DROP TABLE IF EXISTS public.ordini_approvazione_tokens;

-- 2. Log notifiche email/WhatsApp: gli script integrations/*.js non sono inclusi da nessuna pagina.
DROP VIEW IF EXISTS public.notification_stats;
DROP FUNCTION IF EXISTS public.update_notification_status;
DROP FUNCTION IF EXISTS public.log_notification;
DROP TABLE IF EXISTS public.notification_logs;

-- 3. Figlie di progetti (videosorveglianza): gestione-progetti.html usa solo la tabella progetti.
DROP FUNCTION IF EXISTS public.calcola_totali_progetto(UUID);
DROP TABLE IF EXISTS public.progetti_checklist;
DROP TABLE IF EXISTS public.progetti_dispositivi;
DROP TABLE IF EXISTS public.progetti_componenti;

COMMIT;

-- Verifica: deve restituire 0 righe
SELECT table_name FROM information_schema.tables
 WHERE table_schema = 'public'
   AND table_name IN ('ordini_approvazione_tokens', 'notification_logs', 'progetti_checklist', 'progetti_dispositivi', 'progetti_componenti');
