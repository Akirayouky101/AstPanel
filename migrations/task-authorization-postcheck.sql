-- READ ONLY. Compare warehouse definitions with the preflight; do not test real users here.
SELECT c.relname, c.relrowsecurity AS rls, p.polname, p.polpermissive,
       p.polcmd, pg_get_expr(p.polqual,p.polrelid) AS using_condition,
       pg_get_expr(p.polwithcheck,p.polrelid) AS check_condition
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
LEFT JOIN pg_policy p ON p.polrelid=c.oid
WHERE n.nspname='public' AND c.relname IN (
    'tasks','task_assignments','team_members','users','admin_app_access',
    'task_work_sessions','task_work_pauses','task_work_requests')
ORDER BY c.relname,p.polname;

SELECT r.rolname, c.relname,
       has_any_column_privilege(r.oid,c.oid,'SELECT') AS lettura,
       has_any_column_privilege(r.oid,c.oid,'INSERT') AS inserimento,
       has_any_column_privilege(r.oid,c.oid,'UPDATE') AS aggiornamento,
       has_table_privilege(r.oid,c.oid,'DELETE') AS eliminazione,
       has_table_privilege(r.oid,c.oid,'TRUNCATE') AS truncate,
       ARRAY(SELECT a.attname FROM pg_attribute a WHERE a.attrelid=c.oid
             AND a.attnum>0 AND NOT a.attisdropped
             AND has_column_privilege(r.oid,c.oid,a.attnum,'UPDATE') ORDER BY a.attnum) AS colonne_update
FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE r.rolname IN ('anon','authenticated','service_role') AND n.nspname='public'
  AND c.relname IN ('tasks','task_assignments','team_members','users','admin_app_access',
                   'task_work_sessions','task_work_pauses','task_work_requests')
ORDER BY c.relname,r.rolname;

SELECT p.oid::regprocedure::text AS funzione, p.prosecdef,
       has_function_privilege('anon',p.oid,'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated',p.oid,'EXECUTE') AS authenticated_execute,
       pg_get_functiondef(p.oid) AS definizione
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='public' AND p.proname IN (
    'task_auth_actor','task_auth_is_admin','task_auth_in_team','task_auth_is_assigned','task_auth_protect_fields',
    'task_auth_sync_parent_progress',
    'task_work_action','task_work_my_state','task_work_admin_summary',
    'calcola_carico_lavoro','get_dashboard_disponibilita','trova_n_dipendenti_disponibili',
    'sync_lavorazione_impegno')
ORDER BY funzione;

SELECT c.relname,t.tgname,pg_get_triggerdef(t.oid,true) AS definizione,
       pg_get_functiondef(p.oid) AS funzione
FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
JOIN pg_proc p ON p.oid=t.tgfoid JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE NOT t.tgisinternal AND n.nspname='public'
  AND (c.relname IN ('task_components','impegni_magazzino','components','movimenti_magazzino')
       OR (c.relname='tasks' AND t.tgname NOT IN ('task_auth_protect_fields','task_work_protect_progress')))
ORDER BY c.relname,t.tgname;
