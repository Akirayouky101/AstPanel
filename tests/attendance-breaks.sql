\set ON_ERROR_STOP on
DO $$
DECLARE
    uid uuid := '00000000-0000-0000-0000-000000000001';
    shift_id uuid;
    affected integer;
BEGIN
    INSERT INTO timbrature(user_id,data,ingresso_at)
    VALUES (uid,'2027-01-04','2027-01-04 08:00 Europe/Rome') RETURNING id INTO shift_id;
    UPDATE timbrature SET pausa_inizio_at = '2027-01-04 12:10 Europe/Rome'
    WHERE id = shift_id AND pausa_inizio IS NULL AND ora_uscita IS NULL;
    ASSERT (SELECT ora_uscita IS NULL AND pausa_inizio = '12:10' AND pausa_minuti = 0
        AND tipo = 'normale' FROM timbrature WHERE id = shift_id), 'Start break keeps the same working shift open';
    UPDATE timbrature SET pausa_inizio_at = '2027-01-04 12:11 Europe/Rome'
    WHERE id = shift_id AND pausa_inizio IS NULL;
    GET DIAGNOSTICS affected = ROW_COUNT;
    ASSERT affected = 0, 'Concurrent start must not overwrite the break';
    BEGIN
        UPDATE timbrature SET uscita_at = '2027-01-04 17:00 Europe/Rome' WHERE id = shift_id;
        RAISE EXCEPTION 'Accepted exit during break';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM = 'Accepted exit during break' THEN RAISE; END IF;
    END;
    UPDATE timbrature SET pausa_fine_at = '2027-01-04 12:40 Europe/Rome'
    WHERE id = shift_id AND pausa_inizio IS NOT NULL AND pausa_fine IS NULL AND ora_uscita IS NULL;
    ASSERT (SELECT pausa_minuti = 30 AND pausa_fine = '12:40' AND ora_uscita IS NULL
        FROM timbrature WHERE id = shift_id), 'End break must not close or reopen the shift';
    UPDATE timbrature SET pausa_inizio_at = '2027-01-04 14:00 Europe/Rome'
    WHERE id = shift_id AND pausa_inizio IS NULL AND pausa_fine IS NULL;
    GET DIAGNOSTICS affected = ROW_COUNT;
    ASSERT affected = 0, 'Only one break per shift';
    UPDATE timbrature SET uscita_at = '2027-01-04 17:00 Europe/Rome' WHERE id = shift_id;
    ASSERT (SELECT ore_lavorate = 8.5 AND pausa_minuti = 30 FROM timbrature WHERE id = shift_id);
    ASSERT (SELECT ore_giornaliere = 8.5 FROM timbrature_giornaliere WHERE id = shift_id);
    ASSERT (SELECT count(*) = 1 FROM timbrature WHERE user_id = uid AND data = '2027-01-04'),
        'Break must not generate a second entry or a leave record';

    INSERT INTO timbrature(user_id,data,ingresso_at,uscita_at,pausa_inizio_at,pausa_fine_at)
    VALUES (uid,'2027-01-31','2027-01-31 20:00 Europe/Rome','2027-02-01 02:00 Europe/Rome',
        '2027-01-31 23:45 Europe/Rome','2027-02-01 00:15 Europe/Rome') RETURNING id INTO shift_id;
    ASSERT (SELECT ore_lavorate = 5.5 AND pausa_minuti = 30 FROM timbrature WHERE id = shift_id);
    ASSERT (SELECT ore_giornaliere = 3.75 FROM timbrature_giornaliere
        WHERE id = shift_id AND giorno = '2027-01-31'), 'Deduct before-midnight part from January';
    ASSERT (SELECT ore_giornaliere = 1.75 FROM timbrature_giornaliere
        WHERE id = shift_id AND giorno = '2027-02-01'), 'Deduct after-midnight part from February';
    ASSERT (SELECT totale_ore = 1.75 FROM get_email_report_data(2027,2)), 'Payroll report uses net daily hours';

    INSERT INTO timbrature(user_id,data,ingresso_at,uscita_at,pausa_inizio_at,pausa_fine_at)
    VALUES (uid,'2027-10-30','2027-10-30T18:00Z','2027-10-31T03:00Z',
        '2027-10-31T00:30Z','2027-10-31T01:30Z') RETURNING id INTO shift_id;
    ASSERT (SELECT ore_lavorate = 8 AND pausa_minuti = 60 AND pausa_inizio = pausa_fine
        FROM timbrature WHERE id = shift_id), 'DST repeated hour uses real timestamps';
    ASSERT (SELECT sum(ore_giornaliere) = 8 FROM timbrature_giornaliere WHERE id = shift_id);
    UPDATE timbrature SET note = 'Metadata only' WHERE id = shift_id;
    ASSERT (SELECT ore_lavorate = 8 AND pausa_minuti = 60 FROM timbrature WHERE id = shift_id);

    INSERT INTO timbrature(user_id,data,ingresso_at)
    VALUES (uid,'2027-03-01','2027-03-01 20:00 Europe/Rome') RETURNING id INTO shift_id;
    UPDATE timbrature SET pausa_inizio = '23:45' WHERE id = shift_id;
    UPDATE timbrature SET pausa_fine = '00:15' WHERE id = shift_id;
    UPDATE timbrature SET uscita_at = '2027-03-02 02:00 Europe/Rome' WHERE id = shift_id;
    ASSERT (SELECT ore_lavorate = 5.5 AND pausa_minuti = 30
        AND pausa_fine_at = '2027-03-02 00:15 Europe/Rome'::timestamptz FROM timbrature WHERE id = shift_id),
        'TIME-based office corrections support midnight';
    UPDATE timbrature SET pausa_fine = '00:30' WHERE id = shift_id;
    ASSERT (SELECT ore_lavorate = 5.25 AND pausa_minuti = 45 FROM timbrature WHERE id = shift_id);
    UPDATE timbrature SET pausa_inizio = NULL, pausa_fine = NULL WHERE id = shift_id;
    ASSERT (SELECT ore_lavorate = 6 AND pausa_minuti = 0
        AND pausa_inizio_at IS NULL AND pausa_fine_at IS NULL FROM timbrature WHERE id = shift_id);

    BEGIN
        UPDATE timbrature SET pausa_fine_at = ingresso_at + interval '1 hour' WHERE id = shift_id;
        RAISE EXCEPTION 'Accepted break end without start';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM = 'Accepted break end without start' THEN RAISE; END IF;
    END;
    BEGIN
        UPDATE timbrature SET pausa_inizio_at = ingresso_at - interval '1 minute',
            pausa_fine_at = ingresso_at + interval '1 hour' WHERE id = shift_id;
        RAISE EXCEPTION 'Accepted break before entry';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM = 'Accepted break before entry' THEN RAISE; END IF;
    END;
    BEGIN
        UPDATE timbrature SET pausa_inizio_at = ingresso_at + interval '1 hour',
            pausa_fine_at = uscita_at + interval '1 minute' WHERE id = shift_id;
        RAISE EXCEPTION 'Accepted break after exit';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM = 'Accepted break after exit' THEN RAISE; END IF;
    END;
    ASSERT (SELECT ore_lavorate = 8 AND pausa_minuti = 60
        FROM timbrature WHERE data = '2026-09-01'), 'Historical deductions remain unchanged';
END;
$$;
