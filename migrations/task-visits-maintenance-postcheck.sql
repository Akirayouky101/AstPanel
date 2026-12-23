-- READ ONLY. Run after task-visits-and-maintenance.sql.
SELECT column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema='public' AND table_name='tasks' AND column_name='visit_kind';

-- Historical NULL values are intentional: category alone does not establish visit type.
SELECT CASE WHEN parent_task_id IS NULL THEN 'senza_parent' ELSE 'con_parent' END AS collegamento,
       coalesce(visit_kind, '(non classificato)') AS visit_kind,
       count(*) AS totale
FROM public.tasks
GROUP BY 1, 2
ORDER BY 1, 2;

SELECT conname, pg_get_constraintdef(oid, true) AS definition
FROM pg_constraint
WHERE conrelid='public.tasks'::regclass
  AND conname='tasks_visit_kind_check';

SELECT c.relname, t.tgname, pg_get_triggerdef(t.oid,true) AS trigger_definition
FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE NOT t.tgisinternal
  AND n.nspname='public'
  AND c.relname='tasks'
  AND t.tgname IN ('task_visit_kind_normalize','task_visit_kind_admin_guard')
ORDER BY t.tgname;

SELECT p.oid::regprocedure::text AS function_name,
       has_function_privilege('anon',p.oid,'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated',p.oid,'EXECUTE') AS authenticated_execute,
       has_function_privilege('service_role',p.oid,'EXECUTE') AS service_role_execute,
       pg_get_functiondef(p.oid) AS definition
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='public'
  AND p.proname IN ('task_work_admin_summary','task_visit_kind_admin_guard',
                    'normalize_task_visit_kind','task_auth_sync_parent_progress')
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
