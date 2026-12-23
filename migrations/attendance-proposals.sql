-- Staged: do not deploy until the web, mobile and alignment workflows use it.
-- Apply after attendance-protect-user-identity.sql and attendance-clock-access.sql.
BEGIN;

CREATE TABLE IF NOT EXISTS public.attendance_proposals (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    employee_id uuid NOT NULL REFERENCES public.users(id),
    attendance_id uuid,
    day date NOT NULL,
    status text NOT NULL CHECK (status IN ('requested', 'pending', 'revision_requested', 'accepted', 'cancelled')),
    reason text NOT NULL,
    employee_note text,
    before_values jsonb NOT NULL,
    after_values jsonb,
    requested_values jsonb,
    proposed_values jsonb,
    expected_updated_at timestamptz,
    proposed_by uuid REFERENCES public.users(id),
    source_name text,
    kind text NOT NULL DEFAULT 'edit',
    alignment_payload jsonb,
    revision integer NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    accepted_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS attendance_proposals_one_open
    ON public.attendance_proposals(attendance_id)
    WHERE status IN ('requested', 'pending', 'revision_requested');
CREATE INDEX IF NOT EXISTS attendance_proposals_employee_day
    ON public.attendance_proposals(employee_id, day DESC, created_at DESC);

CREATE TABLE IF NOT EXISTS public.attendance_proposal_events (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    proposal_id uuid NOT NULL REFERENCES public.attendance_proposals(id),
    actor_id uuid NOT NULL REFERENCES public.users(id),
    action text NOT NULL,
    revision integer NOT NULL,
    detail jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.attendance_proposals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_proposal_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.attendance_proposals, public.attendance_proposal_events FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.attendance_proposals, public.attendance_proposal_events FROM service_role;

DROP POLICY IF EXISTS attendance_proposals_read ON public.attendance_proposals;
CREATE POLICY attendance_proposals_read ON public.attendance_proposals FOR SELECT TO authenticated USING (
    EXISTS (SELECT 1 FROM public.users u WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
        AND (u.id = attendance_proposals.employee_id OR (
            lower(u.ruolo) IN ('segreteria', 'tecnico', 'titolare') AND NOT COALESCE(u.first_login, false))))
);
DROP POLICY IF EXISTS attendance_proposal_events_read ON public.attendance_proposal_events;
CREATE POLICY attendance_proposal_events_read ON public.attendance_proposal_events FOR SELECT TO authenticated USING (
    EXISTS (SELECT 1 FROM public.attendance_proposals p WHERE p.id = attendance_proposal_events.proposal_id)
);
GRANT SELECT ON public.attendance_proposals, public.attendance_proposal_events TO authenticated;

CREATE OR REPLACE FUNCTION public.attendance_proposal_values(p_row public.timbrature)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
    SELECT jsonb_build_object(
        'data', p_row.data, 'data_uscita', p_row.data_uscita,
        'ora_ingresso', p_row.ora_ingresso, 'ora_uscita', p_row.ora_uscita,
        'pausa_inizio', p_row.pausa_inizio, 'pausa_fine', p_row.pausa_fine,
        'pausa_minuti', p_row.pausa_minuti, 'tipo', p_row.tipo, 'note', p_row.note
    );
$$;
REVOKE ALL ON FUNCTION public.attendance_proposal_values(public.timbrature) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.attendance_proposal_actor(p_office boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid;
BEGIN
    SELECT u.id INTO actor FROM public.users u WHERE u.auth_id = auth.uid() AND lower(u.stato) = 'attivo'
        AND (NOT p_office OR (lower(u.ruolo) IN ('segreteria','tecnico','titolare')
            AND NOT COALESCE(u.first_login, false)));
    IF actor IS NULL THEN RAISE EXCEPTION 'Accesso non consentito.' USING ERRCODE = '42501'; END IF;
    RETURN actor;
END;
$$;
REVOKE ALL ON FUNCTION public.attendance_proposal_actor(boolean) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.attendance_validate_proposal_values(p_values jsonb, p_employee boolean)
RETURNS void LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE key text;
    allowed text[] := ARRAY['data','data_uscita','ora_ingresso','ora_uscita','ingresso_at','uscita_at',
        'pausa_inizio','pausa_fine','pausa_inizio_at','pausa_fine_at','pausa_minuti','tipo','note'];
    employee_allowed text[] := ARRAY['data','data_uscita','ora_ingresso','ora_uscita','pausa_inizio','pausa_fine'];
BEGIN
    IF p_values IS NULL OR jsonb_typeof(p_values) <> 'object' OR p_values = '{}'::jsonb THEN
        RAISE EXCEPTION 'Inserisci almeno un valore.' USING ERRCODE = '22023';
    END IF;
    FOR key IN SELECT jsonb_object_keys(p_values) LOOP
        IF NOT (key = ANY(CASE WHEN p_employee THEN employee_allowed ELSE allowed END))
            OR jsonb_typeof(p_values->key) NOT IN ('string','number','null') THEN
            RAISE EXCEPTION 'Campo della proposta non valido.' USING ERRCODE = '22023';
        END IF;
    END LOOP;
    -- Enforce PostgreSQL's date, clock and timestamp formats at request time.
    PERFORM jsonb_populate_record(NULL::public.timbrature, p_values);
END;
$$;
REVOKE ALL ON FUNCTION public.attendance_validate_proposal_values(jsonb, boolean) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.request_attendance_correction(
    p_attendance_id uuid, p_values jsonb, p_note text
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(false);
    original public.timbrature%ROWTYPE; proposal_id uuid;
BEGIN
    IF length(COALESCE(p_note, '')) > 2000 THEN
        RAISE EXCEPTION 'Nota troppo lunga.' USING ERRCODE = '22023';
    END IF;
    IF p_values IS DISTINCT FROM '{}'::jsonb OR length(trim(COALESCE(p_note, ''))) = 0 THEN
        PERFORM public.attendance_validate_proposal_values(p_values, true);
    END IF;
    SELECT * INTO original FROM public.timbrature WHERE id = p_attendance_id AND user_id = actor FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Timbratura non disponibile.' USING ERRCODE = '42501'; END IF;
    INSERT INTO public.attendance_proposals(employee_id, attendance_id, day, status, reason, employee_note,
        before_values, requested_values, expected_updated_at)
    VALUES (actor, original.id, original.data, 'requested', 'Richiesta del dipendente',
        NULLIF(trim(p_note), ''), public.attendance_proposal_values(original), p_values, original.updated_at)
    RETURNING id INTO proposal_id;
    INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
    VALUES (proposal_id, actor, 'requested', 1, jsonb_build_object('values', p_values, 'note', NULLIF(trim(p_note), '')));
    RETURN proposal_id;
END;
$$;
REVOKE ALL ON FUNCTION public.request_attendance_correction(uuid, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_attendance_correction(uuid, jsonb, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.propose_attendance_edit(
    p_attendance_id uuid, p_expected_updated_at timestamptz, p_reason text, p_values jsonb,
    p_existing_proposal uuid DEFAULT NULL, p_expected_revision integer DEFAULT NULL
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(true);
    original public.timbrature%ROWTYPE; desired public.timbrature%ROWTYPE;
    proposal public.attendance_proposals%ROWTYPE;
    snapshot jsonb; proposal_id uuid; version integer;
BEGIN
    PERFORM public.attendance_validate_proposal_values(p_values, false);
    IF p_reason IS NULL OR length(trim(p_reason)) = 0 OR length(p_reason) > 500 THEN
        RAISE EXCEPTION 'Motivo non valido.' USING ERRCODE = '22023';
    END IF;
    IF p_existing_proposal IS NOT NULL THEN
        SELECT * INTO proposal FROM public.attendance_proposals WHERE id = p_existing_proposal FOR UPDATE;
        IF NOT FOUND OR proposal.attendance_id IS DISTINCT FROM p_attendance_id
            OR proposal.status NOT IN ('requested', 'pending', 'revision_requested')
            OR proposal.revision IS DISTINCT FROM p_expected_revision THEN
            RAISE EXCEPTION 'La proposta è cambiata. Aggiorna e riprova.' USING ERRCODE = '40001';
        END IF;
    END IF;
    SELECT * INTO original FROM public.timbrature WHERE id = p_attendance_id FOR UPDATE;
    IF NOT FOUND OR original.updated_at IS DISTINCT FROM p_expected_updated_at THEN
        RAISE EXCEPTION 'La timbratura è cambiata. Aggiorna e riprova.' USING ERRCODE = '40001';
    END IF;
    IF original.ora_ingresso IS NOT NULL AND original.ora_uscita IS NULL THEN
        RAISE EXCEPTION 'Chiudi il turno prima di proporre modifiche.' USING ERRCODE = '22023';
    END IF;
    desired := jsonb_populate_record(original, p_values);
    IF public.attendance_proposal_values(original) IS NOT DISTINCT FROM public.attendance_proposal_values(desired) THEN
        RAISE EXCEPTION 'Nessuna modifica da proporre.' USING ERRCODE = '22023';
    END IF;
    IF desired.ora_ingresso IS NULL AND (desired.ora_uscita IS NOT NULL OR desired.pausa_inizio IS NOT NULL OR desired.pausa_fine IS NOT NULL)
        OR desired.pausa_fine IS NOT NULL AND desired.pausa_inizio IS NULL
        OR desired.ingresso_at IS NOT NULL AND desired.uscita_at IS NOT NULL AND desired.uscita_at <= desired.ingresso_at
        OR desired.pausa_inizio_at IS NOT NULL AND desired.pausa_fine_at IS NULL AND desired.uscita_at IS NOT NULL
        OR desired.pausa_inizio_at IS NOT NULL AND desired.ingresso_at IS NOT NULL AND desired.pausa_inizio_at < desired.ingresso_at
        OR desired.pausa_fine_at IS NOT NULL AND (desired.pausa_inizio_at IS NULL OR desired.pausa_fine_at < desired.pausa_inizio_at
            OR desired.uscita_at IS NOT NULL AND desired.pausa_fine_at > desired.uscita_at) THEN
        RAISE EXCEPTION 'Intervallo o pausa non validi.' USING ERRCODE = '22023';
    END IF;
    snapshot := public.attendance_proposal_values(desired);
    IF p_existing_proposal IS NULL THEN
        INSERT INTO public.attendance_proposals(employee_id, attendance_id, day, status, reason, before_values,
            after_values, proposed_values, expected_updated_at, proposed_by)
        VALUES (original.user_id, original.id, original.data, 'pending', trim(p_reason),
            public.attendance_proposal_values(original), snapshot, p_values, original.updated_at, actor)
        RETURNING id, revision INTO proposal_id, version;
    ELSE
        UPDATE public.attendance_proposals SET status = 'pending', reason = trim(p_reason),
            before_values = public.attendance_proposal_values(original), after_values = snapshot,
            proposed_values = p_values, expected_updated_at = original.updated_at, proposed_by = actor,
            kind = 'edit', alignment_payload = NULL,
            revision = revision + 1, updated_at = now()
        WHERE id = p_existing_proposal RETURNING id, revision INTO proposal_id, version;
    END IF;
    INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
    VALUES (proposal_id, actor, 'proposed', version, jsonb_build_object(
        'reason', trim(p_reason), 'before', public.attendance_proposal_values(original), 'after', snapshot));
    RETURN proposal_id;
END;
$$;
REVOKE ALL ON FUNCTION public.propose_attendance_edit(uuid, timestamptz, text, jsonb, uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.propose_attendance_edit(uuid, timestamptz, text, jsonb, uuid, integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.review_attendance_proposal(
    p_id uuid, p_revision integer, p_values jsonb, p_note text
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(false); proposal public.attendance_proposals%ROWTYPE;
BEGIN
    IF length(trim(COALESCE(p_note, ''))) = 0 OR length(p_note) > 2000 THEN
        RAISE EXCEPTION 'Inserisci il motivo del rifiuto.' USING ERRCODE = '22023';
    END IF;
    IF p_values IS DISTINCT FROM '{}'::jsonb OR length(trim(COALESCE(p_note, ''))) = 0 THEN
        PERFORM public.attendance_validate_proposal_values(p_values, true);
    END IF;
    SELECT * INTO proposal FROM public.attendance_proposals WHERE id = p_id AND employee_id = actor FOR UPDATE;
    IF NOT FOUND OR proposal.status <> 'pending' OR proposal.revision IS DISTINCT FROM p_revision THEN
        RAISE EXCEPTION 'La proposta non è più disponibile. Aggiorna e riprova.' USING ERRCODE = '40001';
    END IF;
    UPDATE public.attendance_proposals SET status = 'revision_requested', requested_values = p_values,
        employee_note = NULLIF(trim(p_note), ''), revision = revision + 1, updated_at = now() WHERE id = p_id;
    INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
    VALUES (p_id, actor, 'revision_requested', proposal.revision + 1,
        jsonb_build_object('values', p_values, 'note', NULLIF(trim(p_note), '')));
END;
$$;
REVOKE ALL ON FUNCTION public.review_attendance_proposal(uuid, integer, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_attendance_proposal(uuid, integer, jsonb, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.cancel_attendance_proposal(p_id uuid, p_revision integer, p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE actor uuid := public.attendance_proposal_actor(true); proposal public.attendance_proposals%ROWTYPE;
BEGIN
    IF p_reason IS NULL OR length(trim(p_reason)) = 0 OR length(p_reason) > 500 THEN
        RAISE EXCEPTION 'Motivo non valido.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO proposal FROM public.attendance_proposals WHERE id = p_id FOR UPDATE;
    IF NOT FOUND OR proposal.status NOT IN ('requested','pending','revision_requested')
        OR proposal.revision IS DISTINCT FROM p_revision THEN
        RAISE EXCEPTION 'La proposta è cambiata. Aggiorna e riprova.' USING ERRCODE = '40001';
    END IF;
    UPDATE public.attendance_proposals SET status = 'cancelled', revision = revision + 1,
        updated_at = now() WHERE id = p_id;
    INSERT INTO public.attendance_proposal_events(proposal_id, actor_id, action, revision, detail)
    VALUES (p_id, actor, 'cancelled', proposal.revision + 1, jsonb_build_object('reason', trim(p_reason)));
END;
$$;
REVOKE ALL ON FUNCTION public.cancel_attendance_proposal(uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_attendance_proposal(uuid, integer, text) TO authenticated;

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
