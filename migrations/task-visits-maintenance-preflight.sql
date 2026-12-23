-- READ ONLY: visit_kind, maintenance, and work-summary prerequisites.
SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity,
       pg_get_userbyid(c.relowner) AS owner
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public'
  AND c.relkind IN ('r','p')
  AND c.relname IN ('tasks','task_work_sessions','task_work_pauses','task_work_requests',
                    'task_components','impegni_magazzino','components','movimenti_magazzino')
ORDER BY c.relname;

SELECT table_name, column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema='public'
  AND ((table_name='tasks' AND column_name='visit_kind')
       OR table_name IN ('task_work_sessions','task_work_pauses','task_work_requests'))
ORDER BY table_name, ordinal_position;

SELECT conname, pg_get_constraintdef(oid, true) AS definition
FROM pg_constraint
WHERE conrelid='public.tasks'::regclass
  AND conname='tasks_visit_kind_check';

SELECT p.oid::regprocedure::text AS function_name,
       p.prosecdef,
       pg_get_userbyid(p.proowner) AS owner,
       has_function_privilege('authenticated',p.oid,'EXECUTE') AS authenticated_execute,
       pg_get_functiondef(p.oid) AS definition
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='public'
  AND p.proname IN ('task_work_admin_summary','admin_create_task',
                    'apple_admin_create_task','task_auth_sync_parent_progress')
ORDER BY function_name;

SELECT c.relname, t.tgname,
       pg_get_triggerdef(t.oid,true) AS trigger_definition,
       pg_get_functiondef(p.oid) AS function_definition
FROM pg_trigger t
JOIN pg_class c ON c.oid=t.tgrelid
JOIN pg_namespace n ON n.oid=c.relnamespace
JOIN pg_proc p ON p.oid=t.tgfoid
WHERE NOT t.tgisinternal
  AND n.nspname='public'
  AND ((c.relname='tasks' AND t.tgname LIKE '%lavorazione%')
       OR c.relname IN ('task_components','components','impegni_magazzino','movimenti_magazzino'))
ORDER BY c.relname,t.tgname;
