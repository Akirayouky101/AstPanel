\set ON_ERROR_STOP on
DO $$
DECLARE uid uuid := '00000000-0000-0000-0000-000000000001';
    shift_id uuid; hours numeric;
BEGIN
    UPDATE timbrature SET note = 'Metadata only' WHERE data = '2026-09-01';
    ASSERT (SELECT ore_lavorate = 8 AND calcolo_versione = 1 FROM timbrature WHERE data = '2026-09-01'),
        'Historical hours must be preserved';

    INSERT INTO timbrature(user_id, data, ingresso_at)
    VALUES (uid,'2026-10-31','2026-10-31 20:00 Europe/Rome') RETURNING id INTO shift_id;
    BEGIN
        INSERT INTO timbrature(user_id,data,ora_ingresso) VALUES (uid,'2026-11-01','08:00');
        RAISE EXCEPTION 'A second open shift was accepted';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;
    UPDATE timbrature SET uscita_at = '2026-11-01 02:00 Europe/Rome' WHERE id = shift_id;
    ASSERT (SELECT ore_lavorate = 6 AND data_uscita = '2026-11-01' AND pausa_minuti = 0 FROM timbrature WHERE id = shift_id),
        '20:00 to 02:00 must be six hours without fixed lunch';
    ASSERT (SELECT ore_giornaliere = 4 FROM timbrature_giornaliere WHERE id = shift_id AND giorno = '2026-10-31');
    ASSERT (SELECT ore_giornaliere = 2 FROM timbrature_giornaliere WHERE id = shift_id AND giorno = '2026-11-01');

    INSERT INTO timbrature(user_id,data,ora_ingresso,ora_uscita) VALUES
        (uid,'2026-11-01','08:00','12:00'), (uid,'2026-11-01','12:30','17:00');
    SELECT sum(ore_lavorate) INTO hours FROM timbrature WHERE data = '2026-11-01';
    ASSERT hours = 8.5, 'Multiple intervals must total 8h30, without any extra break deduction';
    ASSERT (SELECT totale_ore = 10.5 AND giorni_lavorati = 1 FROM get_email_report_data(2026,11)),
        'Month report must include the previous month overnight spill and unique days';

    INSERT INTO timbrature(user_id,data,ingresso_at,uscita_at) VALUES
        (uid,'2026-10-24','2026-10-24 20:00 Europe/Rome','2026-10-25 04:00 Europe/Rome'),
        (uid,'2026-03-28','2026-03-28 20:00 Europe/Rome','2026-03-29 04:00 Europe/Rome');
    ASSERT (SELECT ore_lavorate = 9 FROM timbrature WHERE data = '2026-10-24'), 'DST fall';
    ASSERT (SELECT ore_lavorate = 7 FROM timbrature WHERE data = '2026-03-28'), 'DST spring';

    INSERT INTO timbrature(user_id,data,ora_ingresso,ora_uscita)
    VALUES (uid,'2026-12-01','20:00','02:00') RETURNING id INTO shift_id;
    ASSERT (SELECT ore_lavorate = 6 AND data_uscita = '2026-12-02' FROM timbrature WHERE id = shift_id),
        'Manual time-only overnight entry';
    BEGIN
        UPDATE timbrature SET uscita_at = ingresso_at - interval '1 minute' WHERE id = shift_id;
        RAISE EXCEPTION 'An exit before entry was accepted';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM = 'An exit before entry was accepted' THEN RAISE; END IF;
    END;
    UPDATE timbrature SET ora_uscita = NULL WHERE id = shift_id;
    ASSERT (SELECT uscita_at IS NULL AND ore_lavorate IS NULL FROM timbrature WHERE id = shift_id), 'Reopen for authorized corrections';
    UPDATE timbrature SET uscita_at = ingresso_at + interval '30 hours' WHERE id = shift_id;
    ASSERT (SELECT ore_lavorate = 30 FROM timbrature WHERE id = shift_id), 'No fixed shift length';

    ASSERT (SELECT count(*) = 0 FROM clock_push_plan(uid, '2026-12-01 09:00 Europe/Rome')),
        'No fixed entry or lunch reminder';
    INSERT INTO timbrature(user_id,data,ingresso_at)
    VALUES (uid,'2026-10-30','2026-10-30 20:00 Europe/Rome') RETURNING id INTO shift_id;
    ASSERT (SELECT stage = 'end_day' AND due_at = '2026-10-31 04:00 Europe/Rome'::timestamptz
        FROM clock_push_plan(uid, '2026-10-31 03:00 Europe/Rome')),
        'Exit reminder follows overnight shift into the weekend';
    UPDATE timbrature SET uscita_at = '2026-10-31 02:00 Europe/Rome' WHERE id = shift_id;

    INSERT INTO timbrature(user_id,data,ora_ingresso,calcolo_versione,pausa_minuti)
    VALUES (uid,'2026-12-03','08:00',1,0) RETURNING id INTO shift_id;
    UPDATE timbrature SET ora_uscita = '12:00' WHERE id = shift_id;
    ASSERT (SELECT ore_lavorate = 4 FROM timbrature WHERE id = shift_id),
        'Legacy open rows must not fall back to user lunch configuration';
END;
$$;

ALTER TABLE timbrature ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON timbrature TO authenticated;
GRANT SELECT ON users TO authenticated;
CREATE POLICY no_other_users ON timbrature FOR SELECT TO authenticated USING (false);
SET ROLE authenticated;
DO $$ BEGIN
    ASSERT (SELECT count(*) = 0 FROM timbrature_giornaliere), 'Daily view must honor RLS';
END; $$;
RESET ROLE;
