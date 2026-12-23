-- READ ONLY. Save EVERY result, especially ripristino_sql, before applying anything.
-- The generated rollback is text: this query does not execute it.
SELECT c.relname, c.relrowsecurity AS rls, c.relforcerowsecurity AS force_rls,
       r.rolname AS proprietario
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
JOIN pg_roles r ON r.oid = c.relowner
WHERE n.nspname = 'public' AND c.relname IN (
    'tasks', 'task_assignments', 'team_members', 'users', 'admin_app_access',
    'task_work_sessions', 'task_work_pauses', 'task_work_requests')
ORDER BY c.relname;

SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
FROM pg_policies WHERE schemaname = 'public' AND tablename IN (
    'tasks', 'task_assignments', 'team_members', 'users', 'admin_app_access',
    'task_work_sessions', 'task_work_pauses', 'task_work_requests')
ORDER BY tablename, policyname;

SELECT p.oid::regprocedure::text AS funzione, p.prosecdef AS security_definer,
       r.rolname AS proprietario, p.proconfig,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
       pg_get_functiondef(p.oid) AS definizione
FROM pg_proc p JOIN pg_roles r ON r.oid = p.proowner
WHERE p.oid IN (
    to_regprocedure('public.sync_lavorazione_impegno(uuid,uuid)'),
    to_regprocedure('public.sync_task_component_impegno()'),
    to_regprocedure('public.can_access_admin_app()'),
    to_regprocedure('public.can_manage_admin_app_access()'),
    to_regprocedure('public.set_admin_app_access(uuid,boolean)'))
ORDER BY funzione;

-- Compare this result after applying the candidate: warehouse definitions must be identical.
SELECT c.relname, t.tgname, pg_get_triggerdef(t.oid, true) AS definizione,
       pg_get_functiondef(p.oid) AS funzione
FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_proc p ON p.oid = t.tgfoid JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE NOT t.tgisinternal AND n.nspname = 'public'
  AND (c.relname IN ('task_components', 'impegni_magazzino', 'components', 'movimenti_magazzino')
       OR (c.relname = 'tasks' AND t.tgname <> 'task_auth_protect_fields'
           AND t.tgname <> 'task_work_protect_progress'))
ORDER BY c.relname, t.tgname;

WITH tables AS (
    SELECT c.oid, c.relname, c.relrowsecurity
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') AND c.relname IN (
        'tasks', 'task_assignments', 'team_members', 'users', 'admin_app_access',
        'task_work_sessions', 'task_work_pauses', 'task_work_requests')
), functions AS (
    SELECT p.* FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.prokind = 'f' AND p.proname IN (
        'task_auth_actor', 'task_auth_is_admin', 'task_auth_in_team', 'task_auth_is_assigned', 'task_auth_protect_fields',
        'task_auth_sync_parent_progress',
        'task_work_action', 'task_work_my_state', 'task_work_admin_summary', 'task_work_protect_progress',
        'calcola_carico_lavoro', 'get_dashboard_disponibilita', 'trova_n_dipendenti_disponibili',
        'sync_lavorazione_impegno')
), pieces AS (
    SELECT 0 AS ordine, 'BEGIN;'::text AS sql
    UNION ALL SELECT 10, 'DROP TRIGGER IF EXISTS task_auth_protect_fields ON public.tasks;'
    UNION ALL SELECT 10, 'DROP TRIGGER IF EXISTS task_work_protect_progress ON public.tasks;'
    UNION ALL SELECT 20, $rollback$
DO $restore$
DECLARE tbl text; pol record; cols text;
BEGIN
    FOREACH tbl IN ARRAY ARRAY['tasks','task_assignments','team_members','users','admin_app_access',
                              'task_work_sessions','task_work_pauses','task_work_requests'] LOOP
        IF to_regclass('public.' || tbl) IS NULL THEN CONTINUE; END IF;
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=tbl LOOP
            EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, tbl);
        END LOOP;
        EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', tbl);
        SELECT string_agg(format('%I', attname), ', ' ORDER BY attnum) INTO cols
        FROM pg_attribute WHERE attrelid=('public.' || tbl)::regclass AND attnum>0 AND NOT attisdropped;
        EXECUTE format('REVOKE SELECT (%1$s), INSERT (%1$s), UPDATE (%1$s), REFERENCES (%1$s)
            ON public.%2$I FROM PUBLIC, anon, authenticated', cols, tbl);
    END LOOP;
END $restore$;
$rollback$
    UNION ALL SELECT 30, pg_get_functiondef(oid) || ';' FROM functions
    UNION ALL SELECT 40, format(
        'GRANT %s ON TABLE public.%I TO %s%s;',
        a.privilege_type, t.relname,
        CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE quote_ident(pg_get_userbyid(a.grantee)) END,
        CASE WHEN a.is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
    FROM tables t JOIN pg_class c ON c.oid=t.oid
    CROSS JOIN LATERAL aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    WHERE a.grantee=0 OR pg_get_userbyid(a.grantee) IN ('anon','authenticated')
    UNION ALL SELECT 40, format(
        'GRANT %s (%I) ON TABLE public.%I TO %s%s;',
        a.privilege_type, col.attname, t.relname,
        CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE quote_ident(pg_get_userbyid(a.grantee)) END,
        CASE WHEN a.is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
    FROM tables t JOIN pg_attribute col ON col.attrelid=t.oid AND col.attnum>0 AND NOT col.attisdropped
    CROSS JOIN LATERAL aclexplode(col.attacl) a
    WHERE a.grantee=0 OR pg_get_userbyid(a.grantee) IN ('anon','authenticated')
    UNION ALL SELECT 45, format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role;',
                               oid::regprocedure) FROM functions
    UNION ALL SELECT 46, format('GRANT %s ON FUNCTION %s TO %s%s;',
        a.privilege_type, f.oid::regprocedure,
        CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE quote_ident(pg_get_userbyid(a.grantee)) END,
        CASE WHEN a.is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
    FROM functions f CROSS JOIN LATERAL aclexplode(coalesce(f.proacl, acldefault('f', f.proowner))) a
    WHERE a.grantee=0 OR pg_get_userbyid(a.grantee) IN ('anon','authenticated','service_role')
    UNION ALL SELECT 50, format('CREATE POLICY %I ON public.%I AS %s FOR %s TO %s%s%s;',
        p.polname, t.relname, CASE WHEN p.polpermissive THEN 'PERMISSIVE' ELSE 'RESTRICTIVE' END,
        CASE p.polcmd WHEN 'r' THEN 'SELECT' WHEN 'a' THEN 'INSERT' WHEN 'w' THEN 'UPDATE'
                      WHEN 'd' THEN 'DELETE' ELSE 'ALL' END,
        (SELECT string_agg(CASE WHEN r=0 THEN 'PUBLIC' ELSE quote_ident(pg_get_userbyid(r)) END, ', ')
         FROM unnest(p.polroles) r),
        CASE WHEN p.polqual IS NULL THEN '' ELSE ' USING (' || pg_get_expr(p.polqual,p.polrelid) || ')' END,
        CASE WHEN p.polwithcheck IS NULL THEN '' ELSE ' WITH CHECK (' || pg_get_expr(p.polwithcheck,p.polrelid) || ')' END)
    FROM pg_policy p JOIN tables t ON t.oid=p.polrelid
    UNION ALL SELECT 60, pg_get_triggerdef(t.oid, true) || ';'
    FROM pg_trigger t WHERE t.tgrelid='public.tasks'::regclass
      AND t.tgname IN ('task_auth_protect_fields','task_work_protect_progress')
    UNION ALL SELECT 70, format('ALTER TABLE public.%I %s ROW LEVEL SECURITY;', relname,
                               CASE WHEN relrowsecurity THEN 'ENABLE' ELSE 'DISABLE' END) FROM tables
    UNION ALL SELECT 80, format('DROP FUNCTION IF EXISTS public.%s;', signature)
    FROM (VALUES ('task_auth_protect_fields()'), ('task_auth_is_assigned(uuid)'),
                 ('task_auth_is_admin()'), ('task_auth_in_team(uuid)'), ('task_auth_actor()'),
                 ('task_auth_sync_parent_progress(uuid)'),
                 ('task_work_action(uuid,uuid,text)'), ('task_work_my_state(uuid)'),
                 ('task_work_admin_summary(uuid)')) v(signature)
    WHERE to_regprocedure('public.' || signature) IS NULL
    UNION ALL SELECT 100, 'NOTIFY pgrst, ''reload schema''; COMMIT;'
)
SELECT string_agg(sql, E'\n' ORDER BY ordine, sql) AS ripristino_sql FROM pieces;
