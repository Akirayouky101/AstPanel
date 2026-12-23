import crypto from 'node:crypto';
import { createClient } from '@supabase/supabase-js';

const EXPECTED_TOKEN_HASH = 'ac2eccc23ca39106a3a2079e853e0c3aca874f5525d75420c8c053da69a34eff';
const MIGRATION_SQL = `
CREATE OR REPLACE FUNCTION public.gestisci_modifica_reso_fornitore()
RETURNS TRIGGER
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    giacenza_prima_valore DECIMAL(10,2);
    giacenza_dopo_valore DECIMAL(10,2);
    differenza_quantita DECIMAL(10,2);
    quantita_massima_ordine DECIMAL(10,2);
BEGIN
    IF NEW.tipo_origine IS DISTINCT FROM OLD.tipo_origine
       OR NEW.prodotto_id IS DISTINCT FROM OLD.prodotto_id
       OR NEW.fornitore_id IS DISTINCT FROM OLD.fornitore_id
       OR NEW.ordine_fornitore_id IS DISTINCT FROM OLD.ordine_fornitore_id
       OR NEW.ordine_item_id IS DISTINCT FROM OLD.ordine_item_id
       OR NEW.data_segnalazione IS DISTINCT FROM OLD.data_segnalazione THEN
        RAISE EXCEPTION 'Origine, fornitore, prodotto e data del reso non sono modificabili dopo lo scarico';
    END IF;

    IF NEW.quantita < 1 OR NEW.quantita <> TRUNC(NEW.quantita) THEN
        RAISE EXCEPTION 'La quantità del reso deve essere un numero intero maggiore di zero';
    END IF;

    IF NEW.tipo_origine = 'ordine' THEN
        SELECT CASE WHEN COALESCE(quantita_ricevuta, 0) > 0 THEN quantita_ricevuta ELSE quantita_ordinata END
        INTO quantita_massima_ordine
        FROM ordini_fornitore_items
        WHERE id = NEW.ordine_item_id;

        IF NEW.quantita > COALESCE(quantita_massima_ordine, 0) THEN
            RAISE EXCEPTION 'Quantità massima restituibile: %', quantita_massima_ordine;
        END IF;
    END IF;

    IF OLD.stato <> 'annullato' AND NEW.stato = 'annullato' THEN
        SELECT COALESCE(giacenza, 0) INTO giacenza_prima_valore FROM components WHERE id = OLD.prodotto_id FOR UPDATE;
        giacenza_dopo_valore := giacenza_prima_valore + OLD.quantita;
        UPDATE components SET giacenza = giacenza_dopo_valore WHERE id = OLD.prodotto_id;
        INSERT INTO movimenti_magazzino (prodotto_id, ordine_fornitore_id, reso_fornitore_id, codice, descrizione, tipo_movimento, quantita, giacenza_prima, giacenza_dopo, causale, data_movimento, created_by)
        VALUES (OLD.prodotto_id, OLD.ordine_fornitore_id, OLD.id, OLD.codice, OLD.descrizione, 'annullamento_reso', OLD.quantita, giacenza_prima_valore, giacenza_dopo_valore, 'Annullamento reso fornitore ' || OLD.numero, NOW(), OLD.created_by);
    ELSIF OLD.stato = 'annullato' AND NEW.stato <> 'annullato' THEN
        SELECT COALESCE(giacenza, 0) INTO giacenza_prima_valore FROM components WHERE id = NEW.prodotto_id FOR UPDATE;
        IF giacenza_prima_valore < NEW.quantita THEN
            RAISE EXCEPTION 'Giacenza insufficiente per riattivare il reso: disponibili %, richiesti %', giacenza_prima_valore, NEW.quantita;
        END IF;
        giacenza_dopo_valore := giacenza_prima_valore - NEW.quantita;
        UPDATE components SET giacenza = giacenza_dopo_valore WHERE id = NEW.prodotto_id;
        INSERT INTO movimenti_magazzino (prodotto_id, ordine_fornitore_id, reso_fornitore_id, codice, descrizione, tipo_movimento, quantita, giacenza_prima, giacenza_dopo, causale, data_movimento, created_by)
        VALUES (NEW.prodotto_id, NEW.ordine_fornitore_id, NEW.id, NEW.codice, NEW.descrizione, 'reso', -NEW.quantita, giacenza_prima_valore, giacenza_dopo_valore, 'Riattivazione reso fornitore ' || NEW.numero, NOW(), NEW.created_by);
    ELSIF OLD.stato <> 'annullato' AND NEW.stato <> 'annullato' AND NEW.quantita IS DISTINCT FROM OLD.quantita THEN
        differenza_quantita := NEW.quantita - OLD.quantita;
        SELECT COALESCE(giacenza, 0) INTO giacenza_prima_valore FROM components WHERE id = NEW.prodotto_id FOR UPDATE;
        IF differenza_quantita > 0 AND giacenza_prima_valore < differenza_quantita THEN
            RAISE EXCEPTION 'Giacenza insufficiente per aumentare il reso: disponibili %, ulteriori richiesti %', giacenza_prima_valore, differenza_quantita;
        END IF;
        giacenza_dopo_valore := giacenza_prima_valore - differenza_quantita;
        UPDATE components SET giacenza = giacenza_dopo_valore WHERE id = NEW.prodotto_id;
        INSERT INTO movimenti_magazzino (prodotto_id, ordine_fornitore_id, reso_fornitore_id, codice, descrizione, tipo_movimento, quantita, giacenza_prima, giacenza_dopo, causale, data_movimento, created_by, note)
        VALUES (NEW.prodotto_id, NEW.ordine_fornitore_id, NEW.id, NEW.codice, NEW.descrizione, 'rettifica_reso', -differenza_quantita, giacenza_prima_valore, giacenza_dopo_valore, 'Rettifica reso fornitore ' || NEW.numero || ' da ' || OLD.quantita || ' a ' || NEW.quantita, NOW(), NEW.created_by, CASE WHEN differenza_quantita > 0 THEN 'Scarico aggiuntivo' ELSE 'Reintegro per riduzione quantità resa' END);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
`;

function authorized(request) {
  const token = request.headers['x-migration-token'] || '';
  const actual = crypto.createHash('sha256').update(token).digest('hex');
  return crypto.timingSafeEqual(Buffer.from(actual), Buffer.from(EXPECTED_TOKEN_HASH));
}

export default async function handler(request, response) {
  if (request.method !== 'POST') return response.status(405).json({ error: 'Method not allowed' });
  if (!authorized(request)) return response.status(401).json({ error: 'Unauthorized' });
  const secret = process.env.SUPABASE_SECRET_KEY;
  if (!secret) return response.status(500).json({ error: 'Missing server configuration' });
  const client = createClient(process.env.SUPABASE_URL || 'https://hrqhckksrunniqnzqogk.supabase.co', secret, { auth: { persistSession: false, autoRefreshToken: false } });
  let result = await client.rpc('exec_sql', { sql: MIGRATION_SQL });
  if (result.error?.code === 'PGRST202') result = await client.rpc('exec_sql', { query: MIGRATION_SQL });
  if (result.error) return response.status(500).json({ error: result.error.message, code: result.error.code });
  return response.status(200).json({ applied: true });
}
