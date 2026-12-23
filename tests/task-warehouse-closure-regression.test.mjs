import test from 'node:test';
import assert from 'node:assert/strict';
import { PGlite } from '@electric-sql/pglite';

test('I due trigger di chiusura non scaricano due volte lo stesso impegno attivo', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(`
    CREATE TABLE tasks (id integer PRIMARY KEY, stato text, titolo text);
    CREATE TABLE components (id integer PRIMARY KEY, giacenza numeric, quantita_disponibile numeric);
    CREATE TABLE impegni_magazzino (
      id integer PRIMARY KEY, lavorazione_id integer, prodotto_id integer,
      stato text, quantita_impegnata numeric, completed_at timestamptz
    );
    CREATE TABLE movimenti_magazzino (
      prodotto_id integer, tipo_movimento text, quantita numeric,
      giacenza_prima numeric, giacenza_dopo numeric
    );
    CREATE FUNCTION sync_giacenza_to_quantita() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF NEW.giacenza IS DISTINCT FROM OLD.giacenza THEN
        NEW.quantita_disponibile := NEW.giacenza;
      END IF;
      IF NEW.quantita_disponibile IS DISTINCT FROM OLD.quantita_disponibile THEN
        NEW.giacenza := NEW.quantita_disponibile;
      END IF;
      RETURN NEW;
    END $$;
    CREATE FUNCTION aggiorna_giacenza_da_movimento() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      IF NEW.tipo_movimento IN ('carico','scarico','reintegro','rettifica') THEN
        UPDATE components SET giacenza = COALESCE(giacenza, 0) + NEW.quantita
        WHERE id = NEW.prodotto_id;
        NEW.giacenza_dopo := NEW.giacenza_prima + NEW.quantita;
      END IF;
      RETURN NEW;
    END $$;
    CREATE FUNCTION completa_lavorazione_con_impegno() RETURNS trigger LANGUAGE plpgsql AS $$
    DECLARE v_impegno record; v_giacenza_prima numeric;
    BEGIN
      IF NEW.stato = 'completato' AND OLD.stato IS DISTINCT FROM 'completato' THEN
        FOR v_impegno IN SELECT * FROM impegni_magazzino
          WHERE lavorazione_id = NEW.id AND stato = 'attivo' FOR UPDATE
        LOOP
          SELECT quantita_disponibile INTO v_giacenza_prima
          FROM components WHERE id = v_impegno.prodotto_id FOR UPDATE;
          UPDATE components SET quantita_disponibile = quantita_disponibile - v_impegno.quantita_impegnata
          WHERE id = v_impegno.prodotto_id;
          INSERT INTO movimenti_magazzino VALUES (
            v_impegno.prodotto_id, 'uscita', -v_impegno.quantita_impegnata,
            v_giacenza_prima, v_giacenza_prima - v_impegno.quantita_impegnata
          );
          UPDATE impegni_magazzino SET stato = 'completato', completed_at = now()
          WHERE id = v_impegno.id;
        END LOOP;
      END IF;
      RETURN NEW;
    END $$;
    CREATE TRIGGER trg_sync_giacenza BEFORE UPDATE ON components
      FOR EACH ROW EXECUTE FUNCTION sync_giacenza_to_quantita();
    CREATE TRIGGER trigger_aggiorna_giacenza BEFORE INSERT ON movimenti_magazzino
      FOR EACH ROW EXECUTE FUNCTION aggiorna_giacenza_da_movimento();
    CREATE TRIGGER trigger_completa_lavorazione_con_impegno AFTER UPDATE ON tasks
      FOR EACH ROW EXECUTE FUNCTION completa_lavorazione_con_impegno();
    CREATE TRIGGER trigger_completa_lavorazione_impegno AFTER UPDATE ON tasks
      FOR EACH ROW EXECUTE FUNCTION completa_lavorazione_con_impegno();
    INSERT INTO tasks VALUES (1, 'in_corso', 'Intervento fittizio');
    INSERT INTO components VALUES (1, 10, 10);
    INSERT INTO impegni_magazzino VALUES (1, 1, 1, 'attivo', 3, NULL);
    UPDATE tasks SET stato = 'completato' WHERE id = 1;
    UPDATE tasks SET stato = 'completato' WHERE id = 1;
  `);
  const stock = (await db.query('SELECT giacenza, quantita_disponibile FROM components')).rows[0];
  assert.equal(Number(stock.giacenza), 7);
  assert.equal(Number(stock.quantita_disponibile), 7);
  const movements = (await db.query('SELECT tipo_movimento, quantita FROM movimenti_magazzino')).rows;
  assert.equal(movements.length, 1);
  assert.equal(movements[0].tipo_movimento, 'uscita');
  assert.equal(Number(movements[0].quantita), -3);
  assert.equal((await db.query('SELECT stato FROM impegni_magazzino')).rows[0].stato, 'completato');
});
