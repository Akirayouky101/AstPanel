-- Separate RPC hardening. No warehouse trigger or warehouse function body is changed.
BEGIN;

DO $$
DECLARE signature text; f record; guarded_source text;
BEGIN
    FOREACH signature IN ARRAY ARRAY[
        'public.calcola_carico_lavoro(uuid,date,date)',
        'public.get_dashboard_disponibilita()',
        'public.trova_n_dipendenti_disponibili(date,date,numeric,integer)'
    ] LOOP
        SELECT p.oid, p.prosrc, l.lanname, pg_get_functiondef(p.oid) AS definition
        INTO f FROM pg_proc p JOIN pg_language l ON l.oid = p.prolang
        WHERE p.oid = to_regprocedure(signature);
        IF NOT FOUND THEN
            RAISE EXCEPTION 'RPC attesa mancante: %', signature;
        END IF;
        IF f.lanname <> 'plpgsql' OR f.prosrc !~* '\mBEGIN\M' THEN
            RAISE EXCEPTION 'Definizione RPC non compatibile: %', signature;
        END IF;
        IF position('public.task_auth_is_admin()' IN f.prosrc) = 0 THEN
            guarded_source := regexp_replace(f.prosrc, '\mBEGIN\M',
                E'BEGIN\n    IF current_setting(''role'', true) IS DISTINCT FROM ''service_role''\n'
                '       AND NOT public.task_auth_is_admin() THEN\n'
                '        RAISE EXCEPTION ''Accesso amministrativo richiesto.'' USING ERRCODE = ''42501'';\n'
                '    END IF;', 'i');
            EXECUTE replace(f.definition, f.prosrc, guarded_source);
        END IF;
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', signature);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', signature);
    END LOOP;
END;
$$;

-- The trigger owner can still call this helper; clients must not call it directly.
REVOKE ALL ON FUNCTION public.sync_lavorazione_impegno(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sync_lavorazione_impegno(uuid, uuid) TO service_role;

DO $$
DECLARE signature text; trigger_owner oid;
BEGIN
    SELECT p.proowner INTO trigger_owner FROM pg_proc p
    WHERE p.oid = to_regprocedure('public.sync_task_component_impegno()') AND p.prosecdef;
    IF trigger_owner IS NULL OR NOT has_function_privilege(
        trigger_owner, 'public.sync_lavorazione_impegno(uuid,uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION 'Verificare proprietario e SECURITY DEFINER di sync_task_component_impegno: migrazione annullata.';
    END IF;
    FOREACH signature IN ARRAY ARRAY[
        'public.calcola_carico_lavoro(uuid,date,date)',
        'public.get_dashboard_disponibilita()',
        'public.trova_n_dipendenti_disponibili(date,date,numeric,integer)',
        'public.sync_lavorazione_impegno(uuid,uuid)'
    ] LOOP
        IF has_function_privilege('anon', signature, 'EXECUTE')
           OR (signature = 'public.sync_lavorazione_impegno(uuid,uuid)'
               AND has_function_privilege('authenticated', signature, 'EXECUTE')) THEN
            RAISE EXCEPTION 'EXECUTE ereditato inatteso su %: migrazione annullata.', signature;
        END IF;
    END LOOP;
END;
$$;
NOTIFY pgrst, 'reload schema';
COMMIT;
