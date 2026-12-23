-- Local candidate. Run the read-only preflight and save its rollback output first.
BEGIN;

CREATE OR REPLACE FUNCTION public.task_auth_actor()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
    SELECT (array_agg(u.id))[1] FROM public.users u
    WHERE u.auth_id = auth.uid()
    HAVING count(*) = 1 AND bool_and(lower(u.stato) = 'attivo' AND NOT coalesce(u.first_login, false))
$$;

CREATE OR REPLACE FUNCTION public.task_auth_is_admin()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
    SELECT bool_and(
        lower(u.stato) = 'attivo'
        AND (
            lower(u.ruolo) IN ('admin', 'amministratore', 'tecnico', 'titolare', 'segreteria')
            OR (
                NOT coalesce(u.first_login, false)
                AND EXISTS (
                    SELECT 1 FROM public.admin_app_access a
                    WHERE a.user_id = u.id AND a.enabled
                )
            )
        )
    )
    FROM public.users u
    WHERE u.auth_id = auth.uid()
    HAVING count(*) = 1
$$;

CREATE OR REPLACE FUNCTION public.task_auth_in_team(p_team_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM public.team_members m
        WHERE m.team_id = p_team_id AND m.user_id = public.task_auth_actor())
$$;

CREATE OR REPLACE FUNCTION public.task_auth_is_assigned(p_task_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.tasks t
        WHERE t.id = p_task_id AND public.task_auth_actor() IS NOT NULL AND (
            t.assigned_user_id = public.task_auth_actor()
            OR EXISTS (SELECT 1 FROM public.task_assignments a
                       WHERE a.task_id = t.id AND a.user_id = public.task_auth_actor())
            OR public.task_auth_in_team(t.assigned_team_id)
        )
    )
$$;

REVOKE ALL ON FUNCTION public.task_auth_actor(), public.task_auth_is_admin(),
    public.task_auth_in_team(uuid), public.task_auth_is_assigned(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.task_auth_actor(), public.task_auth_is_admin(),
    public.task_auth_in_team(uuid), public.task_auth_is_assigned(uuid) TO authenticated;

-- Keep existing policies, but intersect every client operation with restrictive gates.
DO $$
DECLARE tbl text; col_list text; operation text; base_name text; command_code "char";
BEGIN
    FOREACH tbl IN ARRAY ARRAY['tasks', 'task_assignments', 'team_members'] LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
        EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', tbl);
        SELECT string_agg(format('%I', attname), ', ' ORDER BY attnum) INTO col_list
        FROM pg_attribute WHERE attrelid = format('public.%I', tbl)::regclass
            AND attnum > 0 AND NOT attisdropped;
        EXECUTE format('REVOKE SELECT (%1$s), INSERT (%1$s), UPDATE (%1$s), REFERENCES (%1$s)
            ON public.%2$I FROM PUBLIC, anon, authenticated', col_list, tbl);
        EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', tbl);
        EXECUTE format('DROP POLICY IF EXISTS task_auth_client ON public.%I', tbl);
        FOREACH operation IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
            base_name := 'task_auth_' || lower(operation) || '_base';
            command_code := CASE operation WHEN 'SELECT' THEN 'r' WHEN 'INSERT' THEN 'a'
                                           WHEN 'UPDATE' THEN 'w' ELSE 'd' END;
            EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', base_name, tbl);
            IF NOT EXISTS (
                SELECT 1 FROM pg_policy p WHERE p.polrelid = format('public.%I', tbl)::regclass
                  AND p.polpermissive AND p.polcmd IN ('*', command_code)
                  AND (0 = ANY(p.polroles) OR EXISTS (
                      SELECT 1 FROM unnest(p.polroles) member_role
                      JOIN pg_roles rr ON rr.oid = member_role
                      WHERE pg_has_role('authenticated', rr.oid, 'USAGE')
                  ))
            ) THEN
                EXECUTE format('CREATE POLICY %I ON public.%I FOR %s TO authenticated %s',
                    base_name, tbl, operation,
                    CASE operation WHEN 'INSERT' THEN 'WITH CHECK (true)'
                        WHEN 'UPDATE' THEN 'USING (true) WITH CHECK (true)' ELSE 'USING (true)' END);
            END IF;
        END LOOP;
    END LOOP;
END;
$$;

DROP POLICY IF EXISTS task_auth_read ON public.tasks;
CREATE POLICY task_auth_read ON public.tasks AS RESTRICTIVE FOR SELECT TO authenticated
USING (public.task_auth_is_admin() OR public.task_auth_is_assigned(id));
DROP POLICY IF EXISTS task_auth_insert ON public.tasks;
CREATE POLICY task_auth_insert ON public.tasks AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK (public.task_auth_is_admin());
DROP POLICY IF EXISTS task_auth_update ON public.tasks;
CREATE POLICY task_auth_update ON public.tasks AS RESTRICTIVE FOR UPDATE TO authenticated
USING (public.task_auth_is_admin() OR public.task_auth_is_assigned(id))
WITH CHECK (public.task_auth_is_admin() OR public.task_auth_is_assigned(id));
DROP POLICY IF EXISTS task_auth_delete ON public.tasks;
CREATE POLICY task_auth_delete ON public.tasks AS RESTRICTIVE FOR DELETE TO authenticated
USING (public.task_auth_is_admin());

DO $$
DECLARE tbl text; read_condition text;
BEGIN
    FOREACH tbl IN ARRAY ARRAY['task_assignments', 'team_members'] LOOP
        read_condition := CASE WHEN tbl = 'task_assignments'
            THEN 'public.task_auth_is_assigned(task_id)' ELSE 'public.task_auth_in_team(team_id)' END;
        EXECUTE format('DROP POLICY IF EXISTS task_auth_read ON public.%I', tbl);
        EXECUTE format('CREATE POLICY task_auth_read ON public.%I AS RESTRICTIVE FOR SELECT TO authenticated
            USING (public.task_auth_is_admin() OR user_id = public.task_auth_actor() OR %s)', tbl, read_condition);
        EXECUTE format('DROP POLICY IF EXISTS task_auth_insert ON public.%I', tbl);
        EXECUTE format('CREATE POLICY task_auth_insert ON public.%I AS RESTRICTIVE FOR INSERT TO authenticated
            WITH CHECK (public.task_auth_is_admin())', tbl);
        EXECUTE format('DROP POLICY IF EXISTS task_auth_update ON public.%I', tbl);
        EXECUTE format('CREATE POLICY task_auth_update ON public.%I AS RESTRICTIVE FOR UPDATE TO authenticated
            USING (public.task_auth_is_admin()) WITH CHECK (public.task_auth_is_admin())', tbl);
        EXECUTE format('DROP POLICY IF EXISTS task_auth_delete ON public.%I', tbl);
        EXECUTE format('CREATE POLICY task_auth_delete ON public.%I AS RESTRICTIVE FOR DELETE TO authenticated
            USING (public.task_auth_is_admin())', tbl);
    END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public.task_auth_protect_fields()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, public, pg_temp AS $$
BEGIN
    IF current_setting('role', true) IN ('anon', 'authenticated') THEN
        IF NOT public.task_auth_is_admin() AND (
               (to_jsonb(NEW) - ARRAY['note_progresso', 'ora_inizio', 'ora_fine',
                'firma_cliente', 'firma_timestamp', 'pdf_report_url', 'updated_at',
                'stato', 'progresso', 'data_completamento'])
                IS DISTINCT FROM
               (to_jsonb(OLD) - ARRAY['note_progresso', 'ora_inizio', 'ora_fine',
                'firma_cliente', 'firma_timestamp', 'pdf_report_url', 'updated_at',
                'stato', 'progresso', 'data_completamento'])
        ) THEN
            RAISE EXCEPTION 'Modifica dei campi della lavorazione non consentita.' USING ERRCODE = '42501';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.task_auth_protect_fields() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS task_auth_protect_fields ON public.tasks;
CREATE TRIGGER task_auth_protect_fields BEFORE UPDATE ON public.tasks
FOR EACH ROW EXECUTE FUNCTION public.task_auth_protect_fields();

-- A worker may request the derived aggregate, never read or write an unassigned parent.
CREATE OR REPLACE FUNCTION public.task_auth_sync_parent_progress(p_parent_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp AS $$
DECLARE average_progress integer;
BEGIN
    IF public.task_auth_actor() IS NULL OR NOT (
        public.task_auth_is_admin() OR EXISTS (
            SELECT 1 FROM public.tasks child WHERE child.parent_task_id = p_parent_id
              AND public.task_auth_is_assigned(child.id)
        )
    ) THEN
        RAISE EXCEPTION 'Aggregazione della lavorazione principale non consentita.' USING ERRCODE = '42501';
    END IF;
    PERFORM 1 FROM public.tasks WHERE id = p_parent_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lavorazione principale non disponibile.' USING ERRCODE = '22023';
    END IF;
    SELECT round(avg(coalesce(progresso, 0)))::integer INTO average_progress
    FROM public.tasks WHERE parent_task_id = p_parent_id AND stato <> 'annullato';
    IF average_progress IS NOT NULL THEN
        UPDATE public.tasks SET progresso = average_progress, updated_at = clock_timestamp()
        WHERE id = p_parent_id;
    END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.task_auth_sync_parent_progress(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.task_auth_sync_parent_progress(uuid) TO authenticated;

-- The experimental clock must not remove the employee web status/signature workflow.
DROP TRIGGER IF EXISTS task_work_protect_progress ON public.tasks;

-- Identity and admin grants cannot be used to circumvent the assignment gates.
DO $$
DECLARE tbl text; col_list text;
BEGIN
    FOREACH tbl IN ARRAY ARRAY['users', 'admin_app_access'] LOOP
        EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
        EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
            ON public.%I FROM PUBLIC, anon, authenticated', tbl);
        SELECT string_agg(format('%I', attname), ', ' ORDER BY attnum) INTO col_list
        FROM pg_attribute WHERE attrelid = format('public.%I', tbl)::regclass
            AND attnum > 0 AND NOT attisdropped;
        EXECUTE format('REVOKE INSERT (%1$s), UPDATE (%1$s), REFERENCES (%1$s)
            ON public.%2$I FROM PUBLIC, anon, authenticated', col_list, tbl);
    END LOOP;
END;
$$;
DROP POLICY IF EXISTS task_auth_photo ON public.users;
CREATE POLICY task_auth_photo ON public.users FOR UPDATE TO authenticated
USING (id = public.task_auth_actor()) WITH CHECK (id = public.task_auth_actor());
DROP POLICY IF EXISTS task_auth_photo_guard ON public.users;
CREATE POLICY task_auth_photo_guard ON public.users AS RESTRICTIVE FOR UPDATE TO authenticated
USING (id = public.task_auth_actor()) WITH CHECK (id = public.task_auth_actor());
GRANT UPDATE (foto_profilo) ON public.users TO authenticated;

-- Abort instead of silently retaining inherited write privileges on trust anchors.
DO $$
DECLARE r text; tbl text; a record;
BEGIN
    FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=r AND (rolsuper OR rolbypassrls)) THEN
            RAISE EXCEPTION 'Il ruolo client % puo aggirare RLS: migrazione annullata.', r;
        END IF;
        FOREACH tbl IN ARRAY ARRAY['tasks', 'task_assignments', 'team_members', 'users', 'admin_app_access'] LOOP
            IF has_table_privilege(r, 'public.' || tbl, 'TRUNCATE')
               OR has_table_privilege(r, 'public.' || tbl, 'TRIGGER')
               OR (tbl IN ('users', 'admin_app_access') AND (
                   has_table_privilege(r, 'public.' || tbl, 'INSERT')
                   OR has_table_privilege(r, 'public.' || tbl, 'UPDATE')
                   OR has_table_privilege(r, 'public.' || tbl, 'DELETE')))
               OR (r = 'anon' AND tbl IN ('tasks', 'task_assignments', 'team_members') AND (
                   has_any_column_privilege(r, 'public.' || tbl, 'SELECT')
                   OR has_any_column_privilege(r, 'public.' || tbl, 'INSERT')
                   OR has_any_column_privilege(r, 'public.' || tbl, 'UPDATE')
                   OR has_table_privilege(r, 'public.' || tbl, 'DELETE')))
            THEN RAISE EXCEPTION 'Privilegi ereditati inattesi per % su %: migrazione annullata.', r, tbl; END IF;
            IF tbl IN ('users', 'admin_app_access') THEN
                FOR a IN SELECT attnum, attname FROM pg_attribute
                    WHERE attrelid = ('public.' || tbl)::regclass AND attnum > 0 AND NOT attisdropped
                LOOP
                    IF has_column_privilege(r, 'public.' || tbl, a.attnum, 'INSERT')
                       OR (NOT (r = 'authenticated' AND tbl = 'users' AND a.attname = 'foto_profilo')
                           AND has_column_privilege(r, 'public.' || tbl, a.attnum, 'UPDATE'))
                    THEN RAISE EXCEPTION 'Privilegi di colonna ereditati inattesi: %.%.%', r, tbl, a.attname; END IF;
                END LOOP;
            END IF;
        END LOOP;
    END LOOP;
END;
$$;

NOTIFY pgrst, 'reload schema';
COMMIT;
