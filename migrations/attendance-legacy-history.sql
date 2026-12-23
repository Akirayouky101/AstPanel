-- Apply after attendance-admin-consent.sql and the alignment migrations.
BEGIN;

CREATE TABLE IF NOT EXISTS public.attendance_history_cutover (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    installed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
INSERT INTO public.attendance_history_cutover(singleton) VALUES (true) ON CONFLICT DO NOTHING;
REVOKE ALL ON public.attendance_history_cutover FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.attendance_legacy_history(
    p_from date, p_to date, p_offset integer DEFAULT 0, p_limit integer DEFAULT 200
)
RETURNS TABLE(id text, day date, created_at timestamptz, kind text, source_name text,
    reason text, before_values jsonb, after_values jsonb, history jsonb)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(false);
    cutover timestamptz;
BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_from > p_to
        OR p_offset IS NULL OR p_offset < 0 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 200 THEN
        RAISE EXCEPTION 'Periodo o paginazione non validi.' USING ERRCODE = '22023';
    END IF;
    SELECT c.installed_at INTO STRICT cutover FROM public.attendance_history_cutover c WHERE c.singleton;
    RETURN QUERY
    SELECT x.id, x.day, x.created_at, x.kind, x.source_name, x.reason, x.before_values, x.after_values, x.history
    FROM (
        SELECT 'edit:' || h.id::text AS id, t.data AS day, h.created_at, 'edit'::text AS kind,
            NULL::text AS source_name, h.motivo::text AS reason,
            jsonb_build_object(h.campo_modificato, h.valore_vecchio) AS before_values,
            jsonb_build_object(h.campo_modificato, h.valore_nuovo) AS after_values, '[]'::jsonb AS history
        FROM public.timbrature_modifiche h JOIN public.timbrature t ON t.id=h.timbratura_id
        WHERE t.user_id=actor AND t.data BETWEEN p_from AND p_to AND h.created_at < cutover
            AND h.campo_modificato IN ('data','data_uscita','ora_ingresso','ora_uscita',
                'pausa_inizio','pausa_fine','pausa_minuti','tipo','note','stato')
        UNION ALL
        SELECT 'alignment:' || a.id::text, a.day, a.created_at, 'alignment'::text,
            CASE WHEN a.source_id=a.target_id THEN NULL ELSE trim(concat_ws(' ', u.nome, u.cognome)) END,
            a.reason::text,
            (SELECT COALESCE(jsonb_agg(public.attendance_proposal_values(r) - 'note' ORDER BY r.data,r.ora_ingresso),'[]'::jsonb)
                FROM jsonb_populate_recordset(NULL::public.timbrature,a.before_rows) r),
            (SELECT COALESCE(jsonb_agg(public.attendance_proposal_values(r) - 'note' ORDER BY r.data,r.ora_ingresso),'[]'::jsonb)
                FROM jsonb_populate_recordset(NULL::public.timbrature,a.after_rows) r),
            (SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'campo_modificato',h->'campo_modificato','valore_vecchio',h->'valore_vecchio',
                'valore_nuovo',h->'valore_nuovo','motivo',h->'motivo','created_at',h->'created_at')
                ORDER BY h->>'created_at'),'[]'::jsonb)
                FROM jsonb_array_elements(a.before_history) h
                WHERE h->>'campo_modificato' IN ('data','data_uscita','ora_ingresso','ora_uscita',
                    'pausa_inizio','pausa_fine','pausa_minuti','tipo','note','stato'))
        FROM public.attendance_alignment_audit a JOIN public.users u ON u.id=a.source_id
        WHERE a.target_id=actor AND a.day BETWEEN p_from AND p_to AND a.created_at < cutover
    ) x
    ORDER BY x.day DESC,x.created_at DESC,x.id
    OFFSET p_offset LIMIT p_limit;
END;
$$;
REVOKE ALL ON FUNCTION public.attendance_legacy_history(date,date,integer,integer) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.attendance_legacy_history(date,date,integer,integer) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
