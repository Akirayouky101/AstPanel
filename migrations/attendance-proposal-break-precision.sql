-- Repair acceptance of existing proposals whose break timestamps retained
-- fractions while the proposed clock values were rounded to whole seconds.
BEGIN;

CREATE OR REPLACE FUNCTION public.accept_attendance_proposal(p_id uuid, p_revision integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(false);
    proposal public.attendance_proposals%ROWTYPE; original public.timbrature%ROWTYPE;
    desired public.timbrature%ROWTYPE; result public.timbrature%ROWTYPE; key text;
    allowed text[] := ARRAY['data','data_uscita','ora_ingresso','ora_uscita','ingresso_at','uscita_at',
        'pausa_inizio','pausa_fine','pausa_inizio_at','pausa_fine_at','pausa_minuti','tipo','note'];
BEGIN
    SELECT * INTO proposal FROM public.attendance_proposals WHERE id = p_id AND employee_id = actor FOR UPDATE;
    IF NOT FOUND OR proposal.status <> 'pending' OR proposal.revision IS DISTINCT FROM p_revision THEN
        RAISE EXCEPTION 'La proposta non è più disponibile. Aggiorna e riprova.' USING ERRCODE = '40001';
    END IF;
    IF proposal.kind IN ('alignment_day', 'alignment_month') THEN
        IF proposal.kind = 'alignment_day' THEN
            PERFORM public.accept_attendance_day_alignment(proposal);
        ELSE
            PERFORM public.accept_attendance_month_alignment(proposal);
        END IF;
        UPDATE public.attendance_proposals SET status='accepted', accepted_at=now(),
            revision=revision+1, updated_at=now() WHERE id=p_id;
        INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
        VALUES (p_id, actor, 'accepted', proposal.revision + 1, jsonb_build_object('after', proposal.after_values));
        RETURN;
    END IF;
    IF proposal.kind IN ('create', 'delete', 'decision') THEN
        PERFORM public.accept_attendance_admin_operation(proposal);
        UPDATE public.attendance_proposals SET status='accepted', accepted_at=now(),
            revision=revision+1, updated_at=now() WHERE id=p_id;
        INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
        VALUES (p_id, actor, 'accepted', proposal.revision + 1, jsonb_build_object('after', proposal.after_values));
        RETURN;
    END IF;
    IF proposal.kind <> 'edit' THEN
        RAISE EXCEPTION 'Tipo di proposta non supportato.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO original FROM public.timbrature WHERE id = proposal.attendance_id AND user_id = actor FOR UPDATE;
    IF NOT FOUND OR original.updated_at IS DISTINCT FROM proposal.expected_updated_at THEN
        RAISE EXCEPTION 'La timbratura è cambiata: chiedi all’ufficio una nuova proposta.' USING ERRCODE = '40001';
    END IF;
    desired := jsonb_populate_record(original, proposal.proposed_values);
    IF desired.pausa_inizio_at IS NOT NULL AND desired.pausa_inizio =
        date_trunc('second', desired.pausa_inizio_at AT TIME ZONE 'Europe/Rome')::time THEN
        desired.pausa_inizio_at := date_trunc('second', desired.pausa_inizio_at);
    END IF;
    IF desired.pausa_fine_at IS NOT NULL AND desired.pausa_fine =
        date_trunc('second', desired.pausa_fine_at AT TIME ZONE 'Europe/Rome')::time THEN
        desired.pausa_fine_at := date_trunc('second', desired.pausa_fine_at);
    END IF;
    UPDATE public.timbrature SET data=desired.data, data_uscita=desired.data_uscita,
        ora_ingresso=desired.ora_ingresso, ora_uscita=desired.ora_uscita,
        ingresso_at=desired.ingresso_at, uscita_at=desired.uscita_at,
        pausa_inizio=desired.pausa_inizio, pausa_fine=desired.pausa_fine,
        pausa_inizio_at=desired.pausa_inizio_at, pausa_fine_at=desired.pausa_fine_at,
        pausa_minuti=desired.pausa_minuti, tipo=desired.tipo, note=desired.note,
        updated_at=clock_timestamp()
    WHERE id=proposal.attendance_id RETURNING * INTO result;
    IF public.attendance_proposal_values(result) IS DISTINCT FROM proposal.after_values THEN
        RAISE EXCEPTION 'I valori calcolati sono diversi dalla proposta. Contatta l’ufficio.' USING ERRCODE = '40001';
    END IF;
    FOREACH key IN ARRAY allowed LOOP
        IF to_jsonb(original)->key IS DISTINCT FROM to_jsonb(result)->key THEN
            INSERT INTO public.timbrature_modifiche
                (timbratura_id, campo_modificato, valore_vecchio, valore_nuovo, motivo, modificato_da)
            VALUES (result.id, key, to_jsonb(original)->>key, to_jsonb(result)->>key, proposal.reason, proposal.proposed_by);
        END IF;
    END LOOP;
    UPDATE public.attendance_proposals SET status='accepted', accepted_at=now(),
        revision=revision+1, updated_at=now() WHERE id=p_id;
    INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
    VALUES (p_id, actor, 'accepted', proposal.revision + 1, jsonb_build_object('after', public.attendance_proposal_values(result)));
END;
$$;
REVOKE ALL ON FUNCTION public.accept_attendance_proposal(uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.accept_attendance_proposal(uuid, integer) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
