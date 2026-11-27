-- Isolated test database only.
CREATE ROLE authenticated;
CREATE TABLE public.users (
    id uuid PRIMARY KEY, nome text, cognome text, ruolo varchar(50),
    costo_orario numeric(10,2), pausa_pranzo_minuti integer DEFAULT 60, email text,
    stato text DEFAULT 'attivo'
);
CREATE TABLE public.timbrature (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid REFERENCES public.users(id), data date NOT NULL,
    ora_ingresso time, ora_uscita time, tipo text DEFAULT 'normale',
    stato text DEFAULT 'approved', ore_lavorate numeric(5,2),
    pausa_inizio time, pausa_fine time, pausa_minuti integer DEFAULT 0,
    updated_at timestamptz, note text,
    UNIQUE(user_id, data)
);
INSERT INTO users(id,nome,cognome,ruolo,costo_orario,pausa_pranzo_minuti,email)
VALUES ('00000000-0000-0000-0000-000000000001', 'Test', 'Employee', 'dipendente', 20, 60, 'test@example.invalid');
INSERT INTO timbrature(user_id,data,ora_ingresso,ora_uscita,ore_lavorate,pausa_minuti)
VALUES ('00000000-0000-0000-0000-000000000001','2026-09-01','08:00','17:00',8,60);

CREATE TABLE clock_push_days (user_id uuid, day date, muted boolean);
CREATE FUNCTION clock_push_plan(employee uuid, at_time timestamptz DEFAULT now())
RETURNS TABLE(stage text, due_at timestamptz, day date)
LANGUAGE sql AS $$ SELECT 'entry'::text, at_time, at_time::date; $$;
