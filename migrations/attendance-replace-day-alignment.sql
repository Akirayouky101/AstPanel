-- Replace a pending day proposal atomically; the new proposal still requires consent.
BEGIN;

CREATE OR REPLACE FUNCTION public.replace_attendance_day_alignment(
    p_existing uuid, p_existing_revision integer,
    p_source uuid, p_target uuid, p_day date, p_reason text,
    p_source_snapshot jsonb, p_target_snapshot jsonb
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    proposal public.attendance_proposals%ROWTYPE;
    replacement uuid;
BEGIN
    PERFORM public.attendance_proposal_actor(true);
    SELECT * INTO proposal FROM public.attendance_proposals WHERE id = p_existing FOR UPDATE;
    IF NOT FOUND OR proposal.kind <> 'alignment_day'
       OR proposal.employee_id IS DISTINCT FROM p_target OR proposal.day IS DISTINCT FROM p_day
       OR proposal.status NOT IN ('pending', 'revision_requested')
       OR proposal.revision IS DISTINCT FROM p_existing_revision THEN
        RAISE EXCEPTION 'La proposta precedente è cambiata. Aggiorna il confronto e riprova.'
            USING ERRCODE = '40001';
    END IF;
    PERFORM public.cancel_attendance_proposal(p_existing, p_existing_revision,
        'Sostituita da una nuova proposta di allineamento.');
    replacement := public.propose_attendance_day_alignment(
        p_source, p_target, p_day, p_reason, p_source_snapshot, p_target_snapshot);
    INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
    VALUES (p_existing, public.attendance_proposal_actor(true), 'replaced', proposal.revision + 1,
        jsonb_build_object('replacement_id', replacement));
    INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
    VALUES (replacement, public.attendance_proposal_actor(true), 'replaces', 1,
        jsonb_build_object('previous_id', p_existing));
    RETURN replacement;
END;
$$;
REVOKE ALL ON FUNCTION public.replace_attendance_day_alignment(uuid, integer, uuid, uuid, date, text, jsonb, jsonb)
    FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.replace_attendance_day_alignment(uuid, integer, uuid, uuid, date, text, jsonb, jsonb)
    TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
