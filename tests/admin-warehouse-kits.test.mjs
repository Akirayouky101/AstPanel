import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';
import { kitAction, KIT_READ_ACTIONS, KIT_MUTATIONS } from '../Api/admin-warehouse-kits.js';

const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const actor = id(1), employee = id(2), supplier = id(3), productA = id(4), productB = id(5), client = id(6), blocked = id(7);
const migration = await readFile(new URL('../migrations/admin-warehouse-kits.sql', import.meta.url), 'utf8');
const releaseMigration = await readFile(new URL('../migrations/admin-warehouse-reservation-release.sql', import.meta.url), 'utf8');
const lifecycleMigration = await readFile(new URL('../migrations/admin-warehouse-kit-lifecycle.sql', import.meta.url), 'utf8');

// Synthetic schema subset. Trigger functions below are copied verbatim from production (read-only catalog dump).
const schema = `
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
CREATE SCHEMA auth; CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
CREATE TABLE users(id uuid PRIMARY KEY,email text,nome text,cognome text,stato text,first_login boolean,auth_id uuid,ruolo text NOT NULL DEFAULT 'tecnico');
CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY REFERENCES users,enabled boolean);
CREATE TABLE clients(id uuid PRIMARY KEY,ragione_sociale text);
CREATE TABLE fornitori(id uuid PRIMARY KEY,ragione_sociale text,email text,telefono text,attivo boolean DEFAULT true);
CREATE TABLE components(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),nome text NOT NULL,codice varchar UNIQUE,categoria varchar NOT NULL,descrizione text,
 quantita_disponibile integer DEFAULT 0,giacenza numeric DEFAULT 0,unita_misura varchar DEFAULT 'pz',um varchar DEFAULT 'pz',barcode varchar,
 stato varchar DEFAULT 'attivo',deleted_at timestamptz,fornitore_id uuid,fornitore_preferito_id uuid,prezzo_acquisto numeric,ha_seriale boolean DEFAULT false);
CREATE TABLE component_barcodes(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),component_id uuid REFERENCES components,barcode text);
CREATE SEQUENCE kit_seq;
CREATE FUNCTION genera_codice_kit() RETURNS text LANGUAGE sql AS $$ SELECT 'KIT-TEST-'||lpad(nextval('kit_seq')::text,5,'0') $$;
CREATE FUNCTION genera_codice_consegna() RETURNS text LANGUAGE sql AS $$ SELECT 'CONS-'||upper(substr(md5(random()::text),1,8)) $$;
CREATE TABLE kits(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),codice_kit varchar NOT NULL UNIQUE,nome_kit varchar NOT NULL,descrizione text,
 destinatario_tipo varchar NOT NULL,cliente_id uuid REFERENCES clients,dipendente_id uuid REFERENCES users,destinatario_altro varchar,
 stato varchar NOT NULL DEFAULT 'preparazione',qr_kit text NOT NULL,qr_consegna text NOT NULL,codice_consegna varchar NOT NULL UNIQUE,
 consegnato_a timestamptz,consegnato_da_user uuid,consegnato_da_nome varchar,consegna_latitudine numeric,consegna_longitudine numeric,note_consegna text,
 created_by uuid,created_at timestamptz DEFAULT now(),updated_at timestamptz DEFAULT now(),deleted_at timestamptz,deleted_by uuid);
CREATE TABLE kit_items(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),kit_id uuid NOT NULL REFERENCES kits,prodotto_id uuid REFERENCES components ON DELETE SET NULL,
 quantita numeric NOT NULL DEFAULT 1 CHECK (quantita > 0),prodotto_nome varchar,prodotto_codice varchar,prodotto_barcode varchar,aggiunto_da uuid,
 aggiunto_il timestamptz DEFAULT now(),quantita_mancante numeric DEFAULT 0,deleted_at timestamptz,deleted_by uuid,seriali text[] DEFAULT '{}');
CREATE TABLE impegni_magazzino(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),prodotto_id uuid NOT NULL,quantita_impegnata numeric NOT NULL CHECK (quantita_impegnata > 0),
 tipo_impegno varchar NOT NULL CHECK (tipo_impegno IN ('preventivo','lavorazione','kit','altro')),kit_id uuid,note text,
 stato varchar DEFAULT 'attivo' CHECK (stato IN ('attivo','completato','annullato')),created_at timestamptz DEFAULT clock_timestamp(),created_by uuid,completed_at timestamptz,
 preventivo_id uuid,lavorazione_id uuid);
CREATE TABLE movimenti_magazzino(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),prodotto_id uuid NOT NULL,codice varchar,descrizione text,tipo_movimento varchar NOT NULL,
 quantita numeric NOT NULL,giacenza_prima numeric,giacenza_dopo numeric,causale text,data_movimento timestamptz DEFAULT now(),created_by uuid,note text);
CREATE TABLE kit_audit(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),kit_id uuid,user_id uuid,user_name varchar,created_at timestamptz DEFAULT clock_timestamp(),
 operation varchar,description text,component_id uuid,component_name varchar,old_value text,new_value text,quantity numeric,extra_data jsonb);
CREATE TABLE audit_log(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid,user_name text,entity_type text,entity_id uuid,action text,description text,old_values jsonb,new_values jsonb);
CREATE TABLE ordini_fornitore(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),numero text NOT NULL UNIQUE,fornitore_id uuid,fornitore_nome text,fornitore_email text,
 fornitore_telefono text,oggetto text,descrizione text,data_ordine date,stato text,totale_ordine numeric,created_by uuid,
 created_at timestamptz DEFAULT clock_timestamp(),updated_at timestamptz DEFAULT now());
CREATE TABLE ordini_fornitore_items(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),ordine_id uuid REFERENCES ordini_fornitore,prodotto_id uuid,codice text,
 descrizione text NOT NULL,um text,quantita_ordinata numeric,quantita_ricevuta numeric DEFAULT 0,prezzo_acquisto numeric NOT NULL,importo numeric,
 stato text DEFAULT 'da_ricevere',seriali text[],created_at timestamptz DEFAULT clock_timestamp());
CREATE TABLE preventivi(id uuid PRIMARY KEY,numero varchar NOT NULL,cliente_id uuid REFERENCES clients,stato varchar NOT NULL);
CREATE TABLE ordini_interni(id uuid PRIMARY KEY,numero varchar NOT NULL,codice_ordine varchar NOT NULL,stato varchar NOT NULL,oggetto varchar NOT NULL DEFAULT 'x');
CREATE TABLE ordini_interni_items(id uuid PRIMARY KEY,ordine_id uuid NOT NULL REFERENCES ordini_interni,prodotto_id uuid,codice varchar,descrizione text NOT NULL,
 quantita numeric NOT NULL,prezzo_unitario numeric NOT NULL DEFAULT 0,importo numeric NOT NULL DEFAULT 0);
CREATE SEQUENCE tasks_seriale_lavorazione_seq;
CREATE TABLE tasks(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),titolo varchar NOT NULL,descrizione text,client_id uuid REFERENCES clients ON DELETE SET NULL,
 stato varchar DEFAULT 'da_fare' CHECK (stato IN ('da_fare','in_corso','revisione','completato','annullato')),
 priorita varchar DEFAULT 'media' CHECK (priorita IN ('bassa','media','alta')),scadenza date,data_inizio date,progresso integer DEFAULT 0 CHECK (progresso BETWEEN 0 AND 100),
 assigned_user_id uuid REFERENCES users ON DELETE SET NULL,assigned_team_id uuid,created_by uuid REFERENCES users ON DELETE SET NULL,
 created_at timestamptz DEFAULT now(),updated_at timestamptz DEFAULT now(),note_progresso text,ore_stimate numeric,costo_stimato numeric,categoria varchar,
 wizard_completed boolean DEFAULT false,preventivo_id uuid REFERENCES preventivi ON DELETE SET NULL,ora_inizio time,ora_fine time,
 parent_task_id uuid REFERENCES tasks ON DELETE SET NULL,kit_id uuid REFERENCES kits ON DELETE SET NULL,giornate_json text,
 seriale_lavorazione bigint NOT NULL,codice_lavorazione varchar NOT NULL,barcode_lavorazione varchar NOT NULL,
 CONSTRAINT check_assignment CHECK ((assigned_user_id IS NOT NULL AND assigned_team_id IS NULL) OR (assigned_user_id IS NULL AND assigned_team_id IS NOT NULL)));
CREATE TABLE task_assignments(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),task_id uuid REFERENCES tasks ON DELETE CASCADE,user_id uuid REFERENCES users,
 ruolo_assegnazione varchar CHECK (ruolo_assegnazione IN ('responsabile','membro','supporto')),ore_assegnate numeric,UNIQUE(task_id,user_id));
CREATE TABLE task_preventivi(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),task_id uuid NOT NULL REFERENCES tasks ON DELETE CASCADE,
 preventivo_id uuid NOT NULL REFERENCES preventivi ON DELETE CASCADE,UNIQUE(task_id,preventivo_id));
CREATE TABLE team_members(team_id uuid,user_id uuid REFERENCES users);
CREATE TABLE push_settings(singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),enabled boolean NOT NULL DEFAULT false);
CREATE TABLE push_outbox(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),event_key text NOT NULL,user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
 kind text NOT NULL,entity_id uuid,payload jsonb NOT NULL DEFAULT '{}',expires_at timestamptz NOT NULL,status text NOT NULL DEFAULT 'pending',
 attempts integer NOT NULL DEFAULT 0,retry_at timestamptz NOT NULL DEFAULT now(),lease_id uuid,sent_tokens text[] NOT NULL DEFAULT '{}',
 created_at timestamptz NOT NULL DEFAULT now(),UNIQUE(event_key,user_id));
-- Sostituto locale di net.http_post (pg_net accoda la richiesta HTTP e la invia dopo il commit).
CREATE TABLE push_wake_requests(id bigserial PRIMARY KEY,created_at timestamptz DEFAULT clock_timestamp());
CREATE TABLE push_wake_failure(fail boolean);
CREATE FUNCTION public.wake_firebase_push() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF NOT (SELECT enabled FROM public.push_settings WHERE singleton) THEN RETURN; END IF;
    IF EXISTS (SELECT 1 FROM public.push_wake_failure WHERE fail) THEN
        RAISE EXCEPTION 'query returned no rows' USING ERRCODE = 'P0002'; -- come SELECT ... INTO STRICT sul secret vault mancante
    END IF;
    INSERT INTO public.push_wake_requests DEFAULT VALUES;
END;
$$;
`;
const productionTriggers = String.raw`
-- Verbatim produzione (pg_get_functiondef): push outbox transazionale per lavorazioni/assegnazioni
-- (queue_entity_push: omessi solo i rami per tabelle non presenti nel fixture: communications, richieste_preventivo_fornitori).
CREATE OR REPLACE FUNCTION public.enqueue_push(event_name text, recipient uuid, event_kind text, entity uuid, details jsonb DEFAULT '{}'::jsonb, expires timestamp with time zone DEFAULT (now() + '1 day'::interval))
 RETURNS void
 LANGUAGE sql
 SET search_path TO 'public'
AS $function$
    INSERT INTO public.push_outbox(event_key,user_id,kind,entity_id,payload,expires_at)
    SELECT event_name,recipient,event_kind,entity,details,expires
    WHERE (SELECT enabled FROM public.push_settings WHERE singleton)
        AND EXISTS(SELECT 1 FROM public.users WHERE id=recipient AND lower(stato)='attivo')
    ON CONFLICT(event_key,user_id) DO NOTHING;
$function$;
CREATE OR REPLACE FUNCTION public.push_task_recipients(task_id uuid)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT u.id FROM public.users u WHERE lower(u.stato)='attivo' AND EXISTS (
        SELECT 1 FROM public.tasks t WHERE t.id=task_id AND (
            t.assigned_user_id=u.id OR EXISTS (
                SELECT 1 FROM public.team_members m WHERE m.team_id=t.assigned_team_id AND m.user_id=u.id
            ) OR EXISTS (
                SELECT 1 FROM public.task_assignments a WHERE a.task_id=t.id AND a.user_id=u.id
            )
        )
    );
$function$;
CREATE OR REPLACE FUNCTION public.queue_entity_push()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE n JSONB:=to_jsonb(NEW); o JSONB:=CASE WHEN TG_OP='UPDATE' THEN to_jsonb(OLD) ELSE '{}' END;
    recipient UUID; entity UUID; answer TEXT; old_answer TEXT; key TEXT;
BEGIN
    IF NOT (SELECT enabled FROM public.push_settings WHERE singleton) THEN RETURN NEW; END IF;
    entity:=(n->>'id')::uuid;
    IF TG_TABLE_NAME='requests' THEN
        answer:=COALESCE(NULLIF(trim(n->>'risposta'),''),NULLIF(trim(n->>'note'),''),'');
        old_answer:=COALESCE(NULLIF(trim(o->>'risposta'),''),NULLIF(trim(o->>'note'),''),'');
        IF TG_OP='UPDATE' AND n->>'user_id'=o->>'user_id' AND (
            (answer<>'' AND answer<>old_answer) OR (n->>'stato' IS DISTINCT FROM o->>'stato' AND n->>'stato'<>'pendente')) THEN
            PERFORM public.enqueue_push('request:'||entity||':'||md5((n->>'stato')||answer||COALESCE(n->>'updated_at','')),
                (n->>'user_id')::uuid,'request_response',entity);
        END IF;
    ELSIF TG_TABLE_NAME IN ('tasks','task_assignments','team_members') THEN
        IF TG_TABLE_NAME='tasks' THEN
            IF TG_OP='UPDATE' AND (n-'updated_at')=(o-'updated_at') THEN RETURN NEW; END IF;
        ELSIF TG_TABLE_NAME='task_assignments' THEN entity:=(n->>'task_id')::uuid;
        ELSE
            FOR entity IN SELECT id FROM public.tasks WHERE assigned_team_id=(n->>'team_id')::uuid
                AND lower(stato) NOT IN ('completato','annullato') LOOP
                PERFORM public.enqueue_push('team:'||entity||':'||(n->>'user_id')||':'||COALESCE(n->>'created_at',now()::text),
                    (n->>'user_id')::uuid,'task',entity);
            END LOOP;
            RETURN NEW;
        END IF;
        FOR recipient IN SELECT * FROM public.push_task_recipients(entity) LOOP
            PERFORM public.enqueue_push('task:'||entity||':'||md5(n::text),recipient,'task',entity);
        END LOOP;
    END IF;
    RETURN NEW;
END;
$function$;
CREATE OR REPLACE FUNCTION public.wake_firebase_push_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM public.wake_firebase_push();
    RETURN NULL;
END;
$function$;
CREATE TRIGGER unified_firebase_push AFTER INSERT OR UPDATE ON public.task_assignments FOR EACH ROW EXECUTE FUNCTION queue_entity_push();
CREATE TRIGGER unified_firebase_push AFTER INSERT OR UPDATE ON public.tasks FOR EACH ROW EXECUTE FUNCTION queue_entity_push();
CREATE TRIGGER wake_firebase_push AFTER INSERT ON public.push_outbox FOR EACH ROW EXECUTE FUNCTION wake_firebase_push_trigger();
CREATE OR REPLACE FUNCTION public.assegna_identificativi_lavorazione()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.seriale_lavorazione IS NULL THEN
        NEW.seriale_lavorazione := nextval('public.tasks_seriale_lavorazione_seq');
    END IF;
    IF NEW.codice_lavorazione IS NULL OR NEW.codice_lavorazione = '' THEN
        NEW.codice_lavorazione := 'LAV-' || LPAD(NEW.seriale_lavorazione::TEXT, 8, '0');
    END IF;
    IF NEW.barcode_lavorazione IS NULL OR NEW.barcode_lavorazione = '' THEN
        NEW.barcode_lavorazione := 'AST-LAV-' || LPAD(NEW.seriale_lavorazione::TEXT, 8, '0');
    END IF;
    RETURN NEW;
END;
$function$;
CREATE TRIGGER assegna_identificativi_lavorazione BEFORE INSERT ON public.tasks FOR EACH ROW EXECUTE FUNCTION assegna_identificativi_lavorazione();
CREATE OR REPLACE FUNCTION public.trasferisci_impegno_a_lavorazione()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF NEW.preventivo_id IS NOT NULL THEN
        UPDATE impegni_magazzino
        SET 
            tipo_impegno = 'lavorazione',
            lavorazione_id = NEW.id,
            note = note || ' → Trasferito a lavorazione ' || NEW.titolo
        WHERE preventivo_id = NEW.preventivo_id
        AND stato = 'attivo';
        
        RAISE NOTICE 'Trasferiti impegni da preventivo a lavorazione %', NEW.titolo;
    END IF;
    
    RETURN NEW;
END;
$function$;
CREATE TRIGGER trigger_trasferisci_impegno AFTER INSERT ON public.tasks FOR EACH ROW EXECUTE FUNCTION trasferisci_impegno_a_lavorazione();
CREATE OR REPLACE FUNCTION public.aggiorna_giacenza_da_movimento()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Calcola giacenza prima del movimento (se non specificata)
    IF NEW.giacenza_prima IS NULL THEN
        SELECT COALESCE(giacenza, 0) INTO NEW.giacenza_prima
        FROM components
        WHERE id = NEW.prodotto_id;
    END IF;
    -- Aggiorna giacenza del componente
    IF NEW.tipo_movimento = 'carico' THEN
        -- CARICO: aumenta giacenza
        UPDATE components
        SET giacenza = COALESCE(giacenza, 0) + NEW.quantita
        WHERE id = NEW.prodotto_id;
        -- Calcola giacenza dopo
        NEW.giacenza_dopo := NEW.giacenza_prima + NEW.quantita;
    ELSIF NEW.tipo_movimento = 'scarico' THEN
        -- SCARICO: diminuisce giacenza (quantità è già negativa)
        UPDATE components
        SET giacenza = COALESCE(giacenza, 0) + NEW.quantita
        WHERE id = NEW.prodotto_id;
        -- Calcola giacenza dopo
        NEW.giacenza_dopo := NEW.giacenza_prima + NEW.quantita;
    ELSIF NEW.tipo_movimento = 'reintegro' THEN
        -- REINTEGRO: aumenta giacenza (libera impegno)
        UPDATE components
        SET giacenza = COALESCE(giacenza, 0) + NEW.quantita
        WHERE id = NEW.prodotto_id;
        -- Calcola giacenza dopo
        NEW.giacenza_dopo := NEW.giacenza_prima + NEW.quantita;
    ELSIF NEW.tipo_movimento = 'rettifica' THEN
        -- RETTIFICA: può essere positiva o negativa
        UPDATE components
        SET giacenza = COALESCE(giacenza, 0) + NEW.quantita
        WHERE id = NEW.prodotto_id;
        -- Calcola giacenza dopo
        NEW.giacenza_dopo := NEW.giacenza_prima + NEW.quantita;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.audit_kit_insert()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_user_name TEXT;
BEGIN
    SELECT nome || ' ' || cognome INTO v_user_name 
    FROM users WHERE id = NEW.created_by;
    INSERT INTO kit_audit (
        kit_id, user_id, user_name, operation, description
    ) VALUES (
        NEW.id,
        NEW.created_by,
        v_user_name,
        'created',
        'Kit creato: ' || NEW.codice_kit || ' - ' || COALESCE(NEW.nome_kit, 'Senza nome')
    );
    INSERT INTO audit_log (
        user_id, user_name, entity_type, entity_id, action, description, new_values
    ) VALUES (
        NEW.created_by,
        v_user_name,
        'kit',
        NEW.id,
        'create',
        'Kit creato: ' || NEW.codice_kit,
        to_jsonb(NEW)
    );
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.audit_kit_item_delete()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_user_name TEXT;
    v_kit_code TEXT;
BEGIN
    SELECT nome || ' ' || cognome INTO v_user_name 
    FROM users WHERE id = OLD.aggiunto_da;
    SELECT codice_kit INTO v_kit_code FROM kits WHERE id = OLD.kit_id;
    INSERT INTO kit_audit (
        kit_id, user_id, user_name, operation, description,
        component_id, component_name, quantity
    ) VALUES (
        OLD.kit_id,
        OLD.aggiunto_da,
        v_user_name,
        'component_removed',
        'Componente rimosso dal kit ' || v_kit_code,
        OLD.prodotto_id,
        OLD.prodotto_nome,
        OLD.quantita
    );
    RETURN OLD;
END;
$function$;

CREATE OR REPLACE FUNCTION public.audit_kit_item_insert()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_user_name TEXT;
    v_kit_code TEXT;
BEGIN
    SELECT nome || ' ' || cognome INTO v_user_name 
    FROM users WHERE id = NEW.aggiunto_da;
    SELECT codice_kit INTO v_kit_code FROM kits WHERE id = NEW.kit_id;
    INSERT INTO kit_audit (
        kit_id, user_id, user_name, operation, description,
        component_id, component_name, quantity
    ) VALUES (
        NEW.kit_id,
        NEW.aggiunto_da,
        v_user_name,
        'component_added',
        'Componente aggiunto al kit ' || v_kit_code,
        NEW.prodotto_id,
        NEW.prodotto_nome,
        NEW.quantita
    );
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.audit_kit_update()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_user_name TEXT;
    v_changes TEXT := '';
BEGIN
    SELECT nome || ' ' || cognome INTO v_user_name 
    FROM users WHERE id = COALESCE(NEW.created_by, OLD.created_by);
    -- Rileva cambiamenti
    IF OLD.nome_kit != NEW.nome_kit THEN
        v_changes := v_changes || 'Nome: "' || OLD.nome_kit || '" → "' || NEW.nome_kit || '"; ';
    END IF;
    IF OLD.stato != NEW.stato THEN
        v_changes := v_changes || 'Stato: ' || OLD.stato || ' → ' || NEW.stato || '; ';
        INSERT INTO kit_audit (
            kit_id, user_id, user_name, operation, description, old_value, new_value
        ) VALUES (
            NEW.id,
            COALESCE(NEW.created_by, OLD.created_by),
            v_user_name,
            'state_changed',
            'Stato kit modificato',
            OLD.stato,
            NEW.stato
        );
    END IF;
    IF v_changes != '' THEN
        INSERT INTO audit_log (
            user_id, user_name, entity_type, entity_id, action, description, old_values, new_values
        ) VALUES (
            COALESCE(NEW.created_by, OLD.created_by),
            v_user_name,
            'kit',
            NEW.id,
            'update',
            'Kit modificato: ' || v_changes,
            to_jsonb(OLD),
            to_jsonb(NEW)
        );
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.auto_genera_codici_kit()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Genera codice_kit se non fornito
    IF NEW.codice_kit IS NULL OR NEW.codice_kit = '' THEN
        NEW.codice_kit := genera_codice_kit();
    END IF;
    -- Genera codice_consegna se non fornito
    IF NEW.codice_consegna IS NULL OR NEW.codice_consegna = '' THEN
        NEW.codice_consegna := genera_codice_consegna();
    END IF;
    -- Genera QR kit (usa codice_kit)
    IF NEW.qr_kit IS NULL OR NEW.qr_kit = '' THEN
        NEW.qr_kit := NEW.codice_kit;
    END IF;
    -- Genera QR consegna (usa codice_consegna)
    IF NEW.qr_consegna IS NULL OR NEW.qr_consegna = '' THEN
        NEW.qr_consegna := NEW.codice_consegna;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.completa_impegni_kit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
    IF NEW.stato IN ('consegnato', 'completato', 'chiuso') AND 
       (OLD.stato IS NULL OR OLD.stato NOT IN ('consegnato', 'completato', 'chiuso')) THEN
        UPDATE impegni_magazzino
        SET 
            stato = 'completato',
            completed_at = NOW()
        WHERE kit_id = NEW.id 
        AND stato = 'attivo';
        RAISE NOTICE 'Completati impegni per kit consegnato %', NEW.codice_kit;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.impegna_prodotti_kit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_user_id UUID;
    v_kit_codice VARCHAR(50);
    v_existing_impegno UUID;
    v_old_quantita DECIMAL(10,2);
BEGIN
    -- Trova user_id (usa il creator se disponibile, altrimenti auth.uid())
    SELECT id INTO v_user_id FROM users WHERE auth_id = auth.uid();
    -- Prendi codice kit per la nota
    SELECT codice_kit INTO v_kit_codice FROM kits WHERE id = NEW.kit_id;
    -- Verifica se esiste già un impegno attivo per questo prodotto e kit
    SELECT id, quantita_impegnata INTO v_existing_impegno, v_old_quantita
    FROM impegni_magazzino
    WHERE kit_id = NEW.kit_id 
    AND prodotto_id = NEW.prodotto_id
    AND stato = 'attivo'
    LIMIT 1;
    IF v_existing_impegno IS NOT NULL THEN
        -- Aggiorna quantità esistente invece di creare nuova riga
        UPDATE impegni_magazzino
        SET quantita_impegnata = quantita_impegnata + NEW.quantita,
            note = 'Impegno automatico per kit ' || COALESCE(v_kit_codice, NEW.kit_id::TEXT) || 
                   ' (aggiornato da ' || v_old_quantita || ' a ' || (v_old_quantita + NEW.quantita) || ')'
        WHERE id = v_existing_impegno;
    ELSE
        -- Crea nuovo impegno
        INSERT INTO impegni_magazzino (
            prodotto_id,
            quantita_impegnata,
            tipo_impegno,
            kit_id,
            stato,
            created_by,
            note
        ) VALUES (
            NEW.prodotto_id,
            NEW.quantita,
            'kit',
            NEW.kit_id,
            'attivo',
            v_user_id,
            'Impegno automatico per kit ' || COALESCE(v_kit_codice, NEW.kit_id::TEXT)
        );
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.libera_impegni_kit_eliminato()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_kit_codice VARCHAR(50);
    v_componente RECORD;
    v_user_deleting UUID;
BEGIN
    v_kit_codice := OLD.codice_kit;
    -- Usa deleted_by se disponibile, altrimenti created_by del kit
    v_user_deleting := COALESCE(OLD.deleted_by, OLD.created_by);
    -- Per ogni componente con impegno attivo
    FOR v_componente IN 
        SELECT 
            im.prodotto_id,
            im.quantita_impegnata,
            c.nome as prodotto_nome
        FROM impegni_magazzino im
        JOIN components c ON c.id = im.prodotto_id
        WHERE im.kit_id = OLD.id 
        AND im.stato = 'attivo'
    LOOP
        -- Annulla impegno
        UPDATE impegni_magazzino
        SET 
            stato = 'annullato',
            completed_at = NOW()
        WHERE kit_id = OLD.id 
        AND prodotto_id = v_componente.prodotto_id
        AND stato = 'attivo';
        -- Registra movimento singolo per ogni prodotto
        INSERT INTO movimenti_magazzino (
            prodotto_id,
            tipo_movimento,
            quantita,
            created_by,
            causale
        ) VALUES (
            v_componente.prodotto_id,
            'reintegro',
            v_componente.quantita_impegnata,
            v_user_deleting,  -- USA deleted_by o created_by del kit
            'Kit eliminato: ' || COALESCE(v_kit_codice, OLD.id::TEXT) || 
            ' (' || COALESCE(v_componente.prodotto_nome, 'prodotto') || ': ' || 
            v_componente.quantita_impegnata || ' unità reintegrate)'
        );
    END LOOP;
    RETURN OLD;
END;
$function$;

CREATE OR REPLACE FUNCTION public.libera_impegno_kit()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_kit_codice VARCHAR(50);
    v_prodotto_nome VARCHAR(255);
    v_quantita_liberata DECIMAL(10,2);
BEGIN
    -- Prendi info per storico
    SELECT codice_kit INTO v_kit_codice FROM kits WHERE id = OLD.kit_id;
    SELECT nome INTO v_prodotto_nome FROM components WHERE id = OLD.prodotto_id;
    -- Trova quantità che verrà liberata
    SELECT quantita_impegnata INTO v_quantita_liberata
    FROM impegni_magazzino
    WHERE kit_id = OLD.kit_id 
    AND prodotto_id = OLD.prodotto_id
    AND stato = 'attivo'
    LIMIT 1;
    -- Annulla impegno per questo componente
    UPDATE impegni_magazzino
    SET 
        stato = 'annullato',
        completed_at = NOW()
    WHERE kit_id = OLD.kit_id 
    AND prodotto_id = OLD.prodotto_id
    AND stato = 'attivo';
    -- Registra storico movimento (usa OLD.aggiunto_da come created_by)
    IF v_quantita_liberata IS NOT NULL AND v_quantita_liberata > 0 THEN
        INSERT INTO movimenti_magazzino (
            prodotto_id,
            tipo_movimento,
            quantita,
            created_by,
            causale
        ) VALUES (
            OLD.prodotto_id,
            'reintegro',
            v_quantita_liberata,
            OLD.aggiunto_da,  -- USA L'UTENTE CHE HA AGGIUNTO IL COMPONENTE
            'Componente rimosso da kit ' || COALESCE(v_kit_codice, OLD.kit_id::TEXT) || 
            ' (' || COALESCE(v_prodotto_nome, 'prodotto') || ': ' || v_quantita_liberata || ' unità reintegrate)'
        );
    END IF;
    RETURN OLD;
END;
$function$;

CREATE OR REPLACE FUNCTION public.ripristina_componenti_kit_eliminato()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Solo se stato passa a 'eliminato' e non era già eliminato
    IF NEW.stato = 'eliminato' AND OLD.stato != 'eliminato' THEN
        -- Ripristina giacenza di tutti i componenti del kit
        UPDATE components c
        SET quantita_disponibile = quantita_disponibile + ki.quantita
        FROM kit_items ki
        WHERE ki.kit_id = NEW.id
        AND ki.prodotto_id = c.id;
        -- Registra movimenti di ripristino
        INSERT INTO movimenti_magazzino (
            prodotto_id,
            tipo_movimento,
            quantita,
            giacenza_prima,
            giacenza_dopo,
            causale,
            data_movimento,
            created_by
        )
        SELECT 
            ki.prodotto_id,
            'entrata',
            ki.quantita,
            c.quantita_disponibile - ki.quantita,
            c.quantita_disponibile,
            'Ripristino da kit eliminato: ' || OLD.codice_kit,
            NOW(),
            NEW.deleted_by
        FROM kit_items ki
        JOIN components c ON c.id = ki.prodotto_id
        WHERE ki.kit_id = NEW.id;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.sync_giacenza_to_quantita()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Sincronizza giacenza -> quantita_disponibile
    IF NEW.giacenza IS DISTINCT FROM OLD.giacenza THEN
        NEW.quantita_disponibile := NEW.giacenza;
    END IF;
    -- Sincronizza quantita_disponibile -> giacenza
    IF NEW.quantita_disponibile IS DISTINCT FROM OLD.quantita_disponibile THEN
        NEW.giacenza := NEW.quantita_disponibile;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_impegno_on_kit_item_update()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_differenza DECIMAL(10,2);
    v_kit_codice VARCHAR(50);
    v_prodotto_nome VARCHAR(255);
BEGIN
    -- Solo se cambia la quantità
    IF OLD.quantita != NEW.quantita THEN
        v_differenza := NEW.quantita - OLD.quantita;
        SELECT codice_kit INTO v_kit_codice FROM kits WHERE id = NEW.kit_id;
        SELECT nome INTO v_prodotto_nome FROM components WHERE id = NEW.prodotto_id;
        -- Aggiorna impegno esistente
        UPDATE impegni_magazzino
        SET quantita_impegnata = NEW.quantita
        WHERE kit_id = NEW.kit_id 
          AND prodotto_id = NEW.prodotto_id 
          AND stato = 'attivo';
        -- Registra movimento se aumenta la quantità (maggiore impegno)
        IF v_differenza > 0 THEN
            INSERT INTO movimenti_magazzino (
                prodotto_id, tipo_movimento, quantita, created_by, causale
            ) VALUES (
                NEW.prodotto_id, 
                'scarico', 
                -v_differenza, 
                NEW.aggiunto_da,
                'Quantità aumentata in kit ' || COALESCE(v_kit_codice, NEW.kit_id::TEXT) || 
                ' (' || COALESCE(v_prodotto_nome, 'prodotto') || ': +' || v_differenza || ' unità)'
            );
        -- Se diminuisce la quantità (libera impegno)
        ELSIF v_differenza < 0 THEN
            INSERT INTO movimenti_magazzino (
                prodotto_id, tipo_movimento, quantita, created_by, causale
            ) VALUES (
                NEW.prodotto_id, 
                'reintegro', 
                ABS(v_differenza), 
                NEW.aggiunto_da,
                'Quantità ridotta in kit ' || COALESCE(v_kit_codice, NEW.kit_id::TEXT) || 
                ' (' || COALESCE(v_prodotto_nome, 'prodotto') || ': -' || ABS(v_differenza) || ' unità reintegrate)'
            );
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_kits_updated_at() RETURNS trigger LANGUAGE plpgsql AS $function$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$function$;
CREATE TRIGGER trg_sync_giacenza BEFORE UPDATE ON public.components FOR EACH ROW EXECUTE FUNCTION sync_giacenza_to_quantita();
CREATE TRIGGER trigger_audit_kit_item_delete BEFORE DELETE ON public.kit_items FOR EACH ROW EXECUTE FUNCTION audit_kit_item_delete();
CREATE TRIGGER trigger_impegna_kit AFTER INSERT ON public.kit_items FOR EACH ROW EXECUTE FUNCTION impegna_prodotti_kit();
CREATE TRIGGER trigger_libera_impegno_kit AFTER DELETE ON public.kit_items FOR EACH ROW EXECUTE FUNCTION libera_impegno_kit();
CREATE TRIGGER trigger_audit_kit_item_insert AFTER INSERT ON public.kit_items FOR EACH ROW EXECUTE FUNCTION audit_kit_item_insert();
CREATE TRIGGER trigger_update_impegno_kit AFTER UPDATE ON public.kit_items FOR EACH ROW WHEN ((old.quantita IS DISTINCT FROM new.quantita)) EXECUTE FUNCTION update_impegno_on_kit_item_update();
CREATE TRIGGER trigger_update_kits_updated_at BEFORE UPDATE ON public.kits FOR EACH ROW EXECUTE FUNCTION update_kits_updated_at();
CREATE TRIGGER trigger_auto_genera_codici_kit BEFORE INSERT ON public.kits FOR EACH ROW EXECUTE FUNCTION auto_genera_codici_kit();
CREATE TRIGGER trigger_ripristina_componenti_eliminato AFTER UPDATE ON public.kits FOR EACH ROW EXECUTE FUNCTION ripristina_componenti_kit_eliminato();
CREATE TRIGGER trigger_libera_kit_eliminato BEFORE DELETE ON public.kits FOR EACH ROW EXECUTE FUNCTION libera_impegni_kit_eliminato();
CREATE TRIGGER trigger_libera_impegni_kit_eliminato BEFORE DELETE ON public.kits FOR EACH ROW EXECUTE FUNCTION libera_impegni_kit_eliminato();
CREATE TRIGGER trigger_completa_kit AFTER UPDATE ON public.kits FOR EACH ROW EXECUTE FUNCTION completa_impegni_kit();
CREATE TRIGGER trigger_audit_kit_insert AFTER INSERT ON public.kits FOR EACH ROW EXECUTE FUNCTION audit_kit_insert();
CREATE TRIGGER trigger_audit_kit_update AFTER UPDATE ON public.kits FOR EACH ROW EXECUTE FUNCTION audit_kit_update();
CREATE TRIGGER trigger_aggiorna_giacenza BEFORE INSERT ON public.movimenti_magazzino FOR EACH ROW EXECUTE FUNCTION aggiorna_giacenza_da_movimento();
`;

async function database(t) {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(schema);
  await db.exec(productionTriggers);
  await db.exec(migration);
  await db.exec(lifecycleMigration);
  await db.exec(releaseMigration);
  await db.exec(`
    INSERT INTO users VALUES ('${actor}','a@example.test','Ada','Admin','attivo',false,NULL),
      ('${employee}','e@example.test','Elio','Tecnico','attivo',false,NULL),('${blocked}','b@example.test','Bea','Nuova','attivo',true,NULL);
    INSERT INTO admin_app_access VALUES ('${actor}',true),('${blocked}',true);
    INSERT INTO push_settings VALUES (true,true);
    INSERT INTO clients VALUES ('${client}','Cliente Test');
    INSERT INTO fornitori(id,ragione_sociale,email) VALUES ('${supplier}','Fornitore Test','f@example.test');
    INSERT INTO components(id,nome,codice,categoria,barcode,quantita_disponibile,giacenza,fornitore_id,prezzo_acquisto)
      VALUES ('${productA}','Cavo','CAV-1','Elettrico','800001',10,10,'${supplier}',2),('${productB}','Sensore','SEN-1','Antintrusione','800002',3,3,'${supplier}',5);
    INSERT INTO component_barcodes(component_id,barcode) VALUES ('${productA}','ALIAS-CAVO');`);
  return db;
}
const rpc = async (db, action, data, who = actor) => (await db.query('SELECT admin_warehouse_kit($1,$2,$3::jsonb) AS r',
  [who, action, JSON.stringify({ requestId: crypto.randomUUID(), ...data })])).rows[0].r;
const one = async (db, sql, params = []) => (await db.query(sql, params)).rows[0];
const all = async (db, sql, params = []) => (await db.query(sql, params)).rows;
const stock = async (db, product) => {
  const row = await one(db, 'SELECT giacenza,quantita_disponibile FROM components WHERE id=$1', [product]);
  assert.equal(Number(row.giacenza), row.quantita_disponibile, 'giacenza/quantita_disponibile allineate');
  return row.quantita_disponibile;
};
const kitRow = (db, kit) => one(db, 'SELECT * FROM kits WHERE id=$1', [kit]);
const stamp = async (db, kit) => (await one(db, "SELECT to_char(updated_at,'YYYY-MM-DD\"T\"HH24:MI:SS.USOF') AS u FROM kits WHERE id=$1", [kit])).u;
const reserved = async (db, kit) => Object.fromEntries((await all(db,
  "SELECT prodotto_id,sum(quantita_impegnata) q,count(*) n FROM impegni_magazzino WHERE kit_id=$1 AND stato='attivo' GROUP BY 1", [kit]))
  .map(row => { assert.equal(Number(row.n), 1, 'un solo impegno attivo per prodotto'); return [row.prodotto_id, Number(row.q)]; }));
const movements = (db, product) => all(db, 'SELECT tipo_movimento,quantita::float8 q FROM movimenti_magazzino WHERE prodotto_id=$1 ORDER BY data_movimento,id', [product]);

async function newKit(db) {
  const created = await rpc(db, 'kits-save', { nome_kit: 'Kit test', destinatario_tipo: 'dipendente', dipendente_id: employee });
  return created.kit_id;
}
const add = async (db, kit, items, extra = {}) => rpc(db, 'kits-add-items', { kit_id: kit, expected_updated_at: await stamp(db, kit), items, ...extra });

test('Kit SQL: releasing a reservation removes all matching kit lines without moving stock', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 3 }, { prodotto_id: productB, quantita: 1 }]);
  const reservation = await one(db, "SELECT id FROM impegni_magazzino WHERE kit_id=$1 AND prodotto_id=$2 AND stato='attivo'", [kit, productA]);
  const before = await stamp(db, kit);
  const result = await one(db, 'SELECT release_warehouse_reservation($1) AS r', [reservation.id]);
  assert.equal(result.r.stato, 'annullato');
  assert.deepEqual(await reserved(db, kit), { [productB]: 1 });
  assert.equal((await one(db, 'SELECT count(*)::int AS n FROM kit_items WHERE kit_id=$1 AND prodotto_id=$2', [kit, productA])).n, 0);
  assert.equal(await stock(db, productA), 10);
  assert.deepEqual(await movements(db, productA), []);
  await assert.rejects(db.query('SELECT release_warehouse_reservation($1)', [reservation.id]), error => error.code === 'KT409');
  await assert.rejects(rpc(db, 'kits-remove-item', { kit_id: kit, expected_updated_at: before, item_id: id(999) }), error => error.code === 'KT409');
});

test('Kit SQL: release rejects closed kits and leaves their contents and stock untouched', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 2 }]);
  const reservation = await one(db, "SELECT id FROM impegni_magazzino WHERE kit_id=$1 AND stato='attivo'", [kit]);
  await db.query("UPDATE kits SET stato='pronto' WHERE id=$1", [kit]);
  await assert.rejects(db.query('SELECT release_warehouse_reservation($1)', [reservation.id]), error => error.code === 'KT409');
  assert.deepEqual(await reserved(db, kit), {});
  assert.equal((await one(db, 'SELECT count(*)::int AS n FROM kit_items WHERE kit_id=$1', [kit])).n, 1);
  assert.equal(await stock(db, productA), 8);
  assert.deepEqual(await movements(db, productA), [{ tipo_movimento: 'scarico', q: -2 }]);
});

test('Kit SQL: release rolls back orphaned kit reservations and preserves unrelated reservations', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 2 }]);
  const item = await one(db, 'SELECT id FROM kit_items WHERE kit_id=$1', [kit]);
  await db.query("UPDATE impegni_magazzino SET stato='annullato' WHERE kit_id=$1", [kit]);
  await db.query('DELETE FROM kit_items WHERE id=$1', [item.id]);
  await db.query("INSERT INTO impegni_magazzino(id,prodotto_id,quantita_impegnata,tipo_impegno,kit_id,stato) VALUES ($1,$2,2,'kit',$3,'attivo')", [id(301), productA, kit]);
  await db.query("INSERT INTO impegni_magazzino(id,prodotto_id,quantita_impegnata,tipo_impegno,stato,note) VALUES ($1,$2,1,'altro','attivo','test')", [id(302), productA]);
  await assert.rejects(db.query('SELECT release_warehouse_reservation($1)', [id(301)]), error => error.code === 'KT409');
  assert.equal((await one(db, 'SELECT stato FROM impegni_magazzino WHERE id=$1', [id(301)])).stato, 'attivo');
  await db.query('SELECT release_warehouse_reservation($1)', [id(302)]);
  assert.equal((await one(db, 'SELECT stato FROM impegni_magazzino WHERE id=$1', [id(302)])).stato, 'annullato');
  assert.equal(await stock(db, productA), 10);
  assert.deepEqual(await movements(db, productA), []);
});

test('Kit SQL: reservation release runs with caller permissions and is not executable by anonymous users', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 2 }]);
  const reservation = await one(db, "SELECT id FROM impegni_magazzino WHERE kit_id=$1 AND stato='attivo'", [kit]);
  await db.exec(`GRANT USAGE ON SCHEMA public TO authenticated, anon;
    GRANT SELECT, UPDATE ON kits, components, impegni_magazzino TO authenticated;
    GRANT SELECT, DELETE ON kit_items TO authenticated;
    GRANT SELECT ON users TO authenticated;
    GRANT INSERT ON kit_audit, audit_log TO authenticated;
    GRANT SELECT, INSERT ON movimenti_magazzino TO authenticated;`);
  await db.exec('SET ROLE anon');
  await assert.rejects(db.query('SELECT release_warehouse_reservation($1)', [reservation.id]), error => error.code === '42501');
  await db.exec('RESET ROLE');
  await db.exec('SET ROLE authenticated');
  await db.query('SELECT release_warehouse_reservation($1)', [reservation.id]);
  await db.exec('RESET ROLE');
  assert.deepEqual(await reserved(db, kit), {});
  assert.equal(await stock(db, productA), 10);
  assert.deepEqual(await movements(db, productA), []);
});

test('Kit lifecycle: migration rejects legacy ready kits before changing triggers', async t => {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(schema);
  await db.exec(productionTriggers);
  await db.query("INSERT INTO kits(nome_kit,destinatario_tipo,stato) VALUES ('Preesistente','altro','pronto')");
  await assert.rejects(db.exec(lifecycleMigration), /kit pronti precedenti/);
  await db.exec('ROLLBACK');
  const legacy = await one(db, "SELECT count(*)::int n FROM pg_trigger WHERE tgrelid='public.kits'::regclass AND tgname='trigger_ripristina_componenti_eliminato'");
  assert.equal(legacy.n, 1);
});

test('Kit lifecycle: direct web preparation, return and employee delivery move stock exactly once', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 4 }]);
  await assert.rejects(db.query("UPDATE kits SET stato='consegnato' WHERE id=$1", [kit]), error => error.code === 'KT409');
  await db.query("UPDATE kits SET stato='pronto' WHERE id=$1", [kit]);
  assert.equal(await stock(db, productA), 6);
  assert.deepEqual(await reserved(db, kit), {});
  await assert.rejects(db.query("UPDATE kit_items SET quantita=3 WHERE kit_id=$1", [kit]), error => error.code === 'KT409');
  await db.query("UPDATE kits SET stato='preparazione' WHERE id=$1", [kit]);
  assert.equal(await stock(db, productA), 10);
  assert.deepEqual(await reserved(db, kit), { [productA]: 4 });
  await db.query("UPDATE kit_items SET quantita=3 WHERE kit_id=$1", [kit]);
  assert.equal(await stock(db, productA), 10);
  assert.deepEqual(await reserved(db, kit), { [productA]: 3 });
  await db.query("UPDATE kits SET stato='pronto' WHERE id=$1", [kit]);
  await db.query("UPDATE kits SET stato='consegnato' WHERE id=$1", [kit]);
  assert.equal(await stock(db, productA), 7);
  assert.deepEqual((await movements(db, productA)).map(m => m.q), [-4, 4, -3]);
  await assert.rejects(db.query("UPDATE kits SET stato='preparazione' WHERE id=$1", [kit]), error => error.code === 'KT409');
  await assert.rejects(db.query("UPDATE kits SET stato='eliminato' WHERE id=$1", [kit]), error => error.code === 'KT409');
  await assert.rejects(db.query('DELETE FROM kits WHERE id=$1', [kit]), error => error.code === 'KT409');
  assert.equal(await stock(db, productA), 7);
});

test('Kit lifecycle: deletion and restoration preserve the previous state and reject shortages', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 6 }]);
  await rpc(db, 'kits-delete', { kit_id: kit, expected_updated_at: await stamp(db, kit) });
  assert.equal(await stock(db, productA), 10);
  assert.deepEqual(await reserved(db, kit), {});
  await rpc(db, 'kits-restore', { kit_id: kit, expected_updated_at: await stamp(db, kit) });
  assert.deepEqual(await reserved(db, kit), { [productA]: 6 });
  await rpc(db, 'kits-set-state', { kit_id: kit, expected_updated_at: await stamp(db, kit), stato: 'pronto' });
  assert.equal(await stock(db, productA), 4);
  await rpc(db, 'kits-delete', { kit_id: kit, expected_updated_at: await stamp(db, kit) });
  assert.equal(await stock(db, productA), 10);
  assert.deepEqual(await reserved(db, kit), {});
  const other = await newKit(db);
  await add(db, other, [{ prodotto_id: productA, quantita: 8 }]);
  await assert.rejects(rpc(db, 'kits-restore', { kit_id: kit, expected_updated_at: await stamp(db, kit), allow_shortage: true }),
    error => error.code === 'KT409' && /Cavo mancano 4/.test(error.message));
  assert.equal((await kitRow(db, kit)).stato, 'eliminato');
  assert.equal(await stock(db, productA), 10);
  assert.equal((await one(db, 'SELECT count(*)::int n FROM ordini_fornitore')).n, 0);
  const otherItem = await one(db, 'SELECT id FROM kit_items WHERE kit_id=$1', [other]);
  await rpc(db, 'kits-remove-item', { kit_id: other, expected_updated_at: await stamp(db, other), item_id: otherItem.id });
  const restored = await rpc(db, 'kits-restore', { kit_id: kit, expected_updated_at: await stamp(db, kit) });
  assert.equal(restored.stato, 'pronto');
  assert.equal(await stock(db, productA), 4);
  assert.deepEqual(await reserved(db, kit), {});
  assert.deepEqual((await movements(db, productA)).map(m => m.q), [-6, 6, -6]);
});

test('Kit lifecycle: closing is atomic when other reservations make stock insufficient', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 7 }, { prodotto_id: productB, quantita: 2 }]);
  await db.query("INSERT INTO impegni_magazzino(prodotto_id,quantita_impegnata,tipo_impegno,stato) VALUES ($1,4,'altro','attivo')", [productA]);
  await assert.rejects(db.query("UPDATE kits SET stato='pronto' WHERE id=$1", [kit]),
    error => error.code === 'KT409' && /Cavo mancano 1/.test(error.message));
  assert.equal((await kitRow(db, kit)).stato, 'preparazione');
  assert.deepEqual(await reserved(db, kit), { [productA]: 7, [productB]: 2 });
  assert.equal(await stock(db, productA), 10);
  assert.equal(await stock(db, productB), 3);
  assert.deepEqual(await movements(db, productA), []);
  assert.deepEqual(await movements(db, productB), []);
});

test('Kit SQL: reservations follow lines, edits/removals never move physical stock and production triggers never double count', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  assert.match((await kitRow(db, kit)).codice_kit, /^KIT-TEST-/);
  await add(db, kit, [{ prodotto_id: productA, quantita: 4, seriali: ['S1'] }]);
  await add(db, kit, [{ prodotto_id: productA, quantita: 2 }]);
  assert.deepEqual(await reserved(db, kit), { [productA]: 6 });
  assert.equal((await all(db, 'SELECT * FROM kit_items WHERE kit_id=$1', [kit])).length, 1, 'stesso prodotto unito su una riga');
  const item = await one(db, 'SELECT * FROM kit_items WHERE kit_id=$1', [kit]);
  assert.deepEqual(item.seriali, ['S1']);
  await rpc(db, 'kits-update-item', { kit_id: kit, expected_updated_at: await stamp(db, kit), item_id: item.id, quantita: 3, seriali: ['S1', 'S2'] });
  assert.equal((await one(db, 'SELECT id FROM kit_items WHERE kit_id=$1', [kit])).id, item.id, 'identita riga conservata');
  assert.deepEqual(await reserved(db, kit), { [productA]: 3 });
  await rpc(db, 'kits-update-item', { kit_id: kit, expected_updated_at: await stamp(db, kit), item_id: item.id, quantita: 3, seriali: ['S9'] });
  assert.deepEqual((await one(db, 'SELECT seriali FROM kit_items WHERE id=$1', [item.id])).seriali, ['S9']);
  await rpc(db, 'kits-remove-item', { kit_id: kit, expected_updated_at: await stamp(db, kit), item_id: item.id });
  assert.deepEqual(await reserved(db, kit), {});
  assert.equal(await stock(db, productA), 10);
  assert.deepEqual(await movements(db, productA), [], 'nessun scarico/reintegro dai trigger legacy');
  await assert.rejects(rpc(db, 'kits-update-item', { kit_id: kit, expected_updated_at: await stamp(db, kit), item_id: item.id, quantita: 1 }),
    error => error.code === 'KT404');
  await assert.rejects(add(db, kit, [{ prodotto_id: productA, quantita: 1.5 }]), error => error.code === 'KT400');
  await assert.rejects(add(db, kit, [{ prodotto_id: productA, quantita: 1 }, { prodotto_id: id(99), quantita: 1 }]), error => error.code === 'KT404');
  assert.equal((await all(db, 'SELECT * FROM kit_items WHERE kit_id=$1', [kit])).length, 0, 'nessuna scrittura parziale');
});

test('Kit SQL: stale versions, authorization, idempotent replay and shortage confirmation with supplier order', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  const old = await stamp(db, kit);
  await add(db, kit, [{ prodotto_id: productB, quantita: 2 }]);
  await assert.rejects(rpc(db, 'kits-add-items', { kit_id: kit, expected_updated_at: old, items: [{ prodotto_id: productB, quantita: 1 }] }),
    error => error.code === 'KT409' && /modificato/.test(error.message));
  await assert.rejects(rpc(db, 'kits-save', { nome_kit: 'x', destinatario_tipo: 'altro', destinatario_altro: 'y' }, blocked), error => error.code === '42501');
  await assert.rejects(rpc(db, 'kits-save', { nome_kit: 'x', destinatario_tipo: 'altro', destinatario_altro: 'y' }, id(55)), error => error.code === '42501');
  await assert.rejects(add(db, kit, [{ prodotto_id: productB, quantita: 3 }]), error => error.code === 'KT409' && /insufficiente/.test(error.message));
  const request = { requestId: crypto.randomUUID(), kit_id: kit, expected_updated_at: await stamp(db, kit),
    items: [{ prodotto_id: productB, quantita: 3 }], allow_shortage: true };
  const send = async () => (await db.query('SELECT admin_warehouse_kit($1,$2,$3::jsonb) r', [actor, 'kits-add-items', JSON.stringify(request)])).rows[0].r;
  const first = await send();
  const replay = await send();
  assert.equal(replay.replayed, true);
  assert.deepEqual(first.supplier_orders, replay.supplier_orders);
  assert.equal(first.orders_created, 1);
  assert.equal(Number((await one(db, 'SELECT quantita_mancante q FROM kit_items WHERE kit_id=$1', [kit])).q), 2);
  assert.deepEqual(await reserved(db, kit), { [productB]: 5 });
  const order = await one(db, "SELECT o.stato,i.quantita_ordinata q,o.totale_ordine t FROM ordini_fornitore o JOIN ordini_fornitore_items i ON i.ordine_id=o.id");
  assert.deepEqual([order.stato, Number(order.q), Number(order.t)], ['da_ordinare', 2, 10]);
  assert.equal(await stock(db, productB), 3);
});

test('Kit SQL: QR-verified delivery is idempotent and delivered kits cannot be reopened or deleted', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 6 }]);
  const initial = await kitRow(db, kit);
  await assert.rejects(rpc(db, 'kits-deliver', { kit_id: kit, expected_updated_at: await stamp(db, kit), kit_code: initial.qr_kit, delivery_code: initial.qr_consegna }),
    error => error.code === 'KT409');
  await assert.rejects(rpc(db, 'kits-set-state', { kit_id: kit, expected_updated_at: await stamp(db, kit), stato: 'consegnato' }), error => error.code === 'KT409');
  await rpc(db, 'kits-set-state', { kit_id: kit, expected_updated_at: await stamp(db, kit), stato: 'pronto', picking_verified: true });
  const row = await kitRow(db, kit);
  await assert.rejects(rpc(db, 'kits-deliver', { kit_id: kit, expected_updated_at: await stamp(db, kit), kit_code: row.codice_kit, delivery_code: 'CONS-WRONG' }),
    error => error.code === 'KT409' && /QR/.test(error.message));
  const delivery = { requestId: crypto.randomUUID(), kit_id: kit, expected_updated_at: await stamp(db, kit),
    kit_code: row.qr_kit.toLowerCase(), delivery_code: row.codice_consegna };
  const deliver = () => db.query('SELECT admin_warehouse_kit($1,$2,$3::jsonb)', [actor, 'kits-deliver', JSON.stringify(delivery)]);
  await deliver();
  await deliver();
  assert.equal(await stock(db, productA), 4);
  assert.deepEqual(await movements(db, productA), [{ tipo_movimento: 'scarico', q: -6 }]);
  assert.equal((await kitRow(db, kit)).stato, 'consegnato');
  assert.deepEqual(await reserved(db, kit), {});
  assert.equal((await one(db, "SELECT count(*)::int n FROM impegni_magazzino WHERE kit_id=$1 AND stato='completato'", [kit])).n, 1);
  await assert.rejects(rpc(db, 'kits-delete', { kit_id: kit, expected_updated_at: await stamp(db, kit) }), error => error.code === 'KT409');
  await assert.rejects(rpc(db, 'kits-delete', { kit_id: kit, expected_updated_at: await stamp(db, kit), return_materials: true }), error => error.code === 'KT409');
  await assert.rejects(rpc(db, 'kits-set-state', { kit_id: kit, expected_updated_at: await stamp(db, kit), stato: 'pronto' }), error => error.code === 'KT409');
  assert.equal(await stock(db, productA), 4);
});

test('Kit SQL: unavailable product creation rejects code collisions and adds new product as missing in one transaction', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  for (const code of ['800001', 'cav-1', 'alias-cavo']) {
    await assert.rejects(rpc(db, 'kits-create-product', { nome: 'Dup', categoria: 'Elettrico', barcode: code }), error => error.code === 'KT409');
  }
  const result = await rpc(db, 'kits-create-product', { kit_id: kit, expected_updated_at: await stamp(db, kit), nome: 'Nuovo', categoria: 'Elettrico',
    barcode: '999001', fornitore_id: supplier, quantita: 2 });
  assert.equal(result.product.codice, '999001');
  const item = await one(db, 'SELECT quantita,quantita_mancante FROM kit_items WHERE kit_id=$1', [kit]);
  assert.deepEqual([Number(item.quantita), Number(item.quantita_mancante)], [2, 2]);
  assert.equal((await one(db, 'SELECT count(*)::int n FROM ordini_fornitore_items')).n, 1);
  assert.equal(await stock(db, result.product.id), 0);
});

test('Kit SQL: privileged function is executable only by service_role', async t => {
  const db = await database(t);
  const acl = await all(db, `SELECT r.rolname, has_function_privilege(r.rolname,'admin_warehouse_kit(uuid,text,jsonb)','EXECUTE') ok
    FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role') ORDER BY 1`);
  assert.deepEqual(acl.map(row => [row.rolname, row.ok]), [['anon', false], ['authenticated', false], ['service_role', true]]);
});

function context(rpcResponse = { data: { kit_id: id(20) } }) {
  const calls = [];
  const rows = {
    kits: [{ id: id(20), stato: 'pronto', destinatario_tipo: 'dipendente', dipendente_id: employee, created_by: actor }],
    kit_items: [{ id: id(21), kit_id: id(20), prodotto_id: productA, quantita: 2, quantita_mancante: 1 }],
    components: [{ id: productA, nome: 'Cavo', categoria: 'Elettrico', quantita_disponibile: 5, stato: 'attivo' }],
    component_barcodes: [{ component_id: productA, barcode: 'ALIAS' }],
    impegni_magazzino: [{ prodotto_id: productA, kit_id: id(20), quantita_impegnata: 2 }],
    clients: [], users: [{ id: employee, nome: 'Elio', cognome: 'Tecnico', stato: 'attivo' }, { id: actor, nome: 'Ada', cognome: 'Admin', stato: 'attivo' }],
    fornitori: []
  };
  return {
    calls,
    invalid(message, status = 400) { throw Object.assign(new Error(message), { status }); },
    validId(value) { if (!/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(value)) throw Object.assign(new Error('ID non valido'), { status: 400 }); return value; },
    unwrap({ data, error }) { if (error) throw error; return data; },
    async readAll(table) { calls.push({ table }); return structuredClone(rows[table] ?? []); },
    supabaseAdmin: { async rpc(name, parameters) { calls.push({ name, parameters }); return rpcResponse; } }
  };
}

test('Kits API: action classification, load shape, server-selected actor and validation before RPC', async () => {
  const c = context();
  assert.equal(await kitAction({ action: 'orders-load' }, { id: actor }, c), null);
  assert.equal(await kitAction({ action: 'products-load' }, { id: actor }, c), null);
  await assert.rejects(kitAction({ action: 'kits-unknown' }, { id: actor }, c), /non valida/);
  assert.ok([...KIT_READ_ACTIONS].every(action => !KIT_MUTATIONS.has(action)));
  const loaded = await kitAction({ action: 'kits-load' }, { id: actor }, c);
  assert.deepEqual(Object.keys(loaded), ['kits', 'products', 'clients', 'employees', 'suppliers', 'categories', 'stats', 'read_actions']);
  assert.equal(loaded.kits[0].destinatario_nome, 'Elio Tecnico');
  assert.equal(loaded.kits[0].items.length, 1);
  assert.deepEqual([loaded.products[0].impegnata, loaded.products[0].libera, loaded.products[0].alias], [2, 3, ['ALIAS']]);
  assert.equal(loaded.stats.pronto, 1);
  assert.equal(loaded.stats.con_mancanti, 1);
  const before = c.calls.length;
  const stampValue = '2026-01-01T10:00:00.000000+00:00';
  for (const bad of [0, -1, 1.5, '2.5', null]) {
    await assert.rejects(kitAction({ action: 'kits-add-items', kit_id: id(20), expected_updated_at: stampValue, items: [{ prodotto_id: productA, quantita: bad }] }, { id: actor }, c));
  }
  await assert.rejects(kitAction({ action: 'kits-update-item', kit_id: id(20), expected_updated_at: stampValue, item_id: id(21), quantita: 1, seriali: ['A', 'B'] }, { id: actor }, c));
  await assert.rejects(kitAction({ action: 'kits-delete', kit_id: id(20) }, { id: actor }, c), error => error.status === 409);
  await assert.rejects(kitAction({ action: 'kits-set-state', kit_id: id(20), expected_updated_at: stampValue, stato: 'consegnato' }, { id: actor }, c));
  await assert.rejects(kitAction({ action: 'kits-save', destinatario_tipo: 'cliente', nome_kit: 'x', cliente_id: 'bad' }, { id: actor }, c));
  assert.equal(c.calls.length, before);
  const result = await kitAction({ action: 'kits-add-items', kit_id: id(20), expected_updated_at: stampValue, actor: id(99), p_actor: id(99),
    items: [{ prodotto_id: productA, quantita: '3', seriali: [' X '] }], allow_shortage: 'yes' }, { id: actor }, c);
  assert.equal(result.ok, true);
  const call = c.calls.at(-1);
  assert.equal(call.name, 'admin_warehouse_kit');
  assert.equal(call.parameters.p_actor, actor);
  assert.deepEqual(call.parameters.p_data.items, [{ prodotto_id: productA, quantita: 3, seriali: ['X'] }]);
  assert.equal(call.parameters.p_data.allow_shortage, false);
  assert.match(call.parameters.p_data.requestId, /^[\da-f-]{36}$/);
});

test('Kits API: RPC KT errors map to HTTP status and availability preview computes only new shortages', async () => {
  const failing = context({ data: null, error: { code: 'KT409', message: 'Il kit e stato modificato' } });
  await assert.rejects(kitAction({ action: 'kits-delete', kit_id: id(20), expected_updated_at: '2026-01-01T10:00:00Z' }, { id: actor }, failing),
    error => error.status === 409 && /modificato/.test(error.message));
  const c = context();
  const preview = await kitAction({ action: 'kits-availability', kit_id: id(20), items: [{ prodotto_id: productA, quantita: 4 }] }, { id: actor }, c);
  assert.deepEqual(preview.shortages.map(row => [row.prodotto_id, row.mancante, row.disponibile]), [[productA, 1, 3]]);
  const whole = await kitAction({ action: 'kits-availability', kit_id: id(20) }, { id: actor }, c);
  assert.deepEqual(whole.shortages, []);
});

test('Kit SQL: ready kit must return to preparation before editing products', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await rpc(db, 'kits-save', { kit_id: kit, expected_updated_at: await stamp(db, kit), nome_kit: 'Kit cliente', destinatario_tipo: 'cliente', cliente_id: client });
  const saved = await kitRow(db, kit);
  assert.deepEqual([saved.nome_kit, saved.cliente_id, saved.dipendente_id], ['Kit cliente', client, null]);
  await add(db, kit, [{ prodotto_id: productB, quantita: 2 }]);
  const item = await one(db, 'SELECT id FROM kit_items WHERE kit_id=$1', [kit]);
  await rpc(db, 'kits-set-state', { kit_id: kit, expected_updated_at: await stamp(db, kit), stato: 'pronto' });
  await assert.rejects(rpc(db, 'kits-update-item', { kit_id: kit, expected_updated_at: await stamp(db, kit), item_id: item.id, quantita: 5 }),
    error => error.code === 'KT409');
  await assert.rejects(rpc(db, 'kits-update-item', { kit_id: kit, expected_updated_at: await stamp(db, kit), item_id: item.id, quantita: 5, allow_shortage: true }),
    error => error.code === 'KT409');
  await rpc(db, 'kits-set-state', { kit_id: kit, expected_updated_at: await stamp(db, kit), stato: 'preparazione' });
  const result = await rpc(db, 'kits-update-item', { kit_id: kit, expected_updated_at: await stamp(db, kit), item_id: item.id, quantita: 5, allow_shortage: true });
  assert.equal(result.returned_to_preparation, false);
  assert.equal((await kitRow(db, kit)).stato, 'preparazione');
  assert.equal(Number((await one(db, 'SELECT quantita_mancante q FROM kit_items WHERE id=$1', [item.id])).q), 2);
  assert.deepEqual(await reserved(db, kit), { [productB]: 5 });
  await rpc(db, 'kits-update-item', { kit_id: kit, expected_updated_at: await stamp(db, kit), item_id: item.id, quantita: 3 });
  assert.equal(Number((await one(db, 'SELECT quantita_mancante q FROM kit_items WHERE id=$1', [item.id])).q), 0);
  assert.deepEqual((await movements(db, productB)).map(m => m.q), [-2, 2]);
  const standalone = await rpc(db, 'kits-create-product', { nome: 'Solo catalogo', categoria: 'Citofonia', barcode: '777' });
  assert.equal(standalone.kit_id, undefined);
});

const employeeDelivery = (db, kit) => db.query("UPDATE kits SET stato='consegnato',consegnato_a=now(),consegnato_da_user=$2,consegnato_da_nome='Elio' WHERE id=$1",
  [kit, employee]);

test('Kit SQL: ambiguous legacy movements block closing without changing stock', async t => {
  const db = await database(t);
  const ambiguous = await newKit(db);
  await add(db, ambiguous, [{ prodotto_id: productA, quantita: 2 }]);
  const code = (await kitRow(db, ambiguous)).codice_kit;
  await db.query("INSERT INTO movimenti_magazzino(prodotto_id,tipo_movimento,quantita,causale) VALUES ($1,'scarico',-2,$2)", [productA, `Scarico manuale per ${code.toLowerCase()}`]);
  const before = await stamp(db, ambiguous);
  await assert.rejects(rpc(db, 'kits-set-state', { kit_id: ambiguous, expected_updated_at: before, stato: 'pronto' }),
    error => error.code === 'KT409' && /riconciliati/.test(error.message));
  assert.equal(await stock(db, productA), 8);
  assert.equal((await kitRow(db, ambiguous)).stato, 'preparazione');
  assert.equal(await stamp(db, ambiguous), before);
});

test('Kit lifecycle: unrelated legacy code prefix does not block closing', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 2 }]);
  const code = (await kitRow(db, kit)).codice_kit;
  await db.query("INSERT INTO movimenti_magazzino(prodotto_id,tipo_movimento,quantita,causale) VALUES ($1,'scarico',-1,$2)",
    [productA, `Scarico manuale per ${code}9`]);
  await db.query("UPDATE kits SET stato='pronto' WHERE id=$1", [kit]);
  assert.equal(await stock(db, productA), 7);
});

test('Kit lifecycle: direct writes cannot forge previous state or deletion metadata', async t => {
  const db = await database(t);
  await assert.rejects(db.query("INSERT INTO kits(nome_kit,destinatario_tipo,stato) VALUES ('Scorciatoia','altro','pronto')"),
    error => error.code === 'KT409');
  const kit = await newKit(db);
  await assert.rejects(db.query("UPDATE kits SET stato_pre_eliminazione='pronto' WHERE id=$1", [kit]), error => error.code === 'KT409');
  await assert.rejects(db.query("UPDATE kits SET deleted_at=now() WHERE id=$1", [kit]), error => error.code === 'KT409');
  await db.query("UPDATE kits SET stato='eliminato',deleted_at=now() WHERE id=$1", [kit]);
  await assert.rejects(db.query("UPDATE kits SET stato_pre_eliminazione='pronto' WHERE id=$1", [kit]), error => error.code === 'KT409');
  await assert.rejects(db.query("UPDATE kits SET stato='pronto',deleted_at=NULL WHERE id=$1", [kit]), error => error.code === 'KT409');
  assert.equal((await kitRow(db, kit)).stato_pre_eliminazione, 'preparazione');
});

test('Kit lifecycle: reinstall preserves a ready kit created by the new lifecycle', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 2 }]);
  await db.query("UPDATE kits SET stato='pronto' WHERE id=$1", [kit]);
  await db.exec(lifecycleMigration);
  await db.query("UPDATE kits SET stato='preparazione' WHERE id=$1", [kit]);
  assert.equal(await stock(db, productA), 10);
  assert.deepEqual(await reserved(db, kit), { [productA]: 2 });
});

test('Kit SQL: employee delivery requires ready state and never deducts stock a second time', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  await add(db, kit, [{ prodotto_id: productA, quantita: 6 }]);
  await assert.rejects(employeeDelivery(db, kit), error => error.code === 'KT409');
  await rpc(db, 'kits-set-state', { kit_id: kit, expected_updated_at: await stamp(db, kit), stato: 'pronto' });
  await employeeDelivery(db, kit);
  assert.equal(await stock(db, productA), 4);
  await assert.rejects(rpc(db, 'kits-delete', { kit_id: kit, expected_updated_at: await stamp(db, kit) }), error => error.code === 'KT409');
  await assert.rejects(employeeDelivery(db, kit), error => error.code === 'KT409');
  assert.deepEqual((await movements(db, productA)).map(m => m.q), [-6]);
});

test('Kit SQL: internal order source rejects fractional lines before any write and adds integer lines atomically', async t => {
  const db = await database(t);
  const kit = await newKit(db);
  const order = id(40), [l1, l2, l3, l4] = [id(41), id(42), id(43), id(44)];
  await db.exec(`INSERT INTO ordini_interni(id,numero,codice_ordine,stato) VALUES ('${order}','OI-2026-1','ORD-INT-1','confermato'),('${id(45)}','OI-X','ORD-INT-X','annullato');
    INSERT INTO ordini_interni_items(id,ordine_id,prodotto_id,codice,descrizione,quantita) VALUES
      ('${l1}','${order}','${productA}','CAV-1','Cavo',3),('${l2}','${order}',NULL,'sen-1','Sensore',2),
      ('${l3}','${order}','${productA}','CAV-1','Cavo a metri',1.5),('${l4}','${order}',NULL,'NOPE','Sconosciuto',1),
      ('${id(46)}','${id(45)}','${productA}','CAV-1','Cavo',1);`);
  const fromOrder = async (lines, extra = {}) => rpc(db, 'kits-add-items', { kit_id: kit, expected_updated_at: await stamp(db, kit),
    order_id: extra.order ?? order, order_lines: lines, allow_shortage: extra.allow ?? false });
  await assert.rejects(fromOrder([{ line_id: l1, quantita: 3 }, { line_id: l3, quantita: 1 }]),
    error => error.code === 'KT400' && /1\.5 frazionaria/.test(error.message) && /nessuna riga aggiunta/.test(error.message));
  await assert.rejects(fromOrder([{ line_id: l1, quantita: 4 }]), error => error.code === 'KT400' && /oltre/.test(error.message));
  await assert.rejects(fromOrder([{ line_id: l4, quantita: 1 }]), error => error.code === 'KT400' && /senza prodotto/.test(error.message));
  await assert.rejects(fromOrder([{ line_id: id(46), quantita: 1 }], { order: id(45) }), error => error.code === 'KT409');
  await assert.rejects(fromOrder([{ line_id: id(46), quantita: 1 }]), error => error.code === 'KT404');
  assert.equal((await one(db, 'SELECT count(*)::int n FROM kit_items')).n, 0);
  assert.equal(Number((await one(db, 'SELECT quantita FROM ordini_interni_items WHERE id=$1', [l3])).quantita), 1.5, 'sorgente preservata');
  const result = await fromOrder([{ line_id: l1, quantita: 3 }, { line_id: l2, quantita: 2 }]);
  assert.equal(result.lines, 2);
  assert.deepEqual(await reserved(db, kit), { [productA]: 3, [productB]: 2 });
  assert.equal(await stock(db, productA), 10);
  assert.ok((await all(db, "SELECT description FROM kit_audit WHERE kit_id=$1", [kit])).some(r => /OI-2026-1/.test(r.description ?? '')));
});

test('Kit SQL: supplier orders already sent are never modified and are reported as sent_orders', async t => {
  const db = await database(t);
  await db.exec(`INSERT INTO ordini_fornitore(numero,fornitore_id,stato) VALUES ('ORD-SENT-1','${supplier}','ordinato')`);
  const kit = await newKit(db);
  const result = await add(db, kit, [{ prodotto_id: productB, quantita: 5 }], { allow_shortage: true });
  assert.deepEqual(result.sent_orders, ['ORD-SENT-1']);
  assert.equal(result.orders_created, 1);
  assert.equal((await one(db, "SELECT count(*)::int n FROM ordini_fornitore_items i JOIN ordini_fornitore o ON o.id=i.ordine_id WHERE o.numero='ORD-SENT-1'")).n, 0);
});

test('Kit SQL: create task from kit matches web wizard fields/relationships atomically and validates ownership', async t => {
  const db = await database(t);
  const otherClient = id(50), quote = id(51), foreignQuote = id(52), rejectedQuote = id(53), customer = id(54);
  await db.exec(`INSERT INTO clients VALUES ('${otherClient}','Altro');
    INSERT INTO users(id,email,nome,cognome,stato,first_login,ruolo) VALUES ('${customer}','c@example.test','Cli','Ente','attivo',false,'cliente');
    INSERT INTO preventivi VALUES ('${quote}','PREV-1','${client}','accettato'),('${foreignQuote}','PREV-2','${otherClient}','accettato'),
      ('${rejectedQuote}','PREV-3','${client}','rifiutato');
    INSERT INTO impegni_magazzino(prodotto_id,quantita_impegnata,tipo_impegno,preventivo_id) VALUES ('${productB}',1,'preventivo','${quote}');`);
  const parent = (await one(db, `INSERT INTO tasks(titolo,client_id,assigned_user_id) VALUES ('Padre','${client}','${employee}') RETURNING id`)).id;
  const foreignParent = (await one(db, `INSERT INTO tasks(titolo,client_id,assigned_user_id) VALUES ('Altro','${otherClient}','${employee}') RETURNING id`)).id;
  const kit = (await rpc(db, 'kits-save', { nome_kit: 'Kit cliente', destinatario_tipo: 'cliente', cliente_id: client })).kit_id;
  const base = { titolo: 'Installazione da kit', descrizione: 'Montaggio', categoria: 'Impianti', cliente_id: client, priorita: 'alta',
    data_inizio: '2026-03-02', scadenza: '2026-03-06', dipendenti: [employee, actor], preventivi: [quote], parent_task_id: parent,
    giornate: [{ data: '2026-03-02', giornata_intera: true }, { data: '2026-03-03', ora_inizio: '09:00', ora_fine: '12:30' }, { data: '2026-03-04' }] };
  const create = async patch => rpc(db, 'kits-create-task', { kit_id: kit, expected_updated_at: await stamp(db, kit), ...base, ...patch });
  for (const [patch, pattern] of [[{ preventivi: [foreignQuote] }, /Preventivo/], [{ preventivi: [rejectedQuote] }, /Preventivo/],
    [{ parent_task_id: foreignParent }, /collegata/], [{ dipendenti: [customer] }, /assegnabile/], [{ dipendenti: [] }, /dipendente/],
    [{ giornate: [{ data: '2026-03-09' }] }, /fuori/], [{ giornate: [{ data: '2026-03-02', ora_inizio: '10:00', ora_fine: '09:00' }] }, /Orari/],
    [{ priorita: 'urgente' }, /Priorita/], [{ titolo: '' }, /titolo/], [{ cliente_id: id(99) }, /cliente/]]) {
    await assert.rejects(create(patch), error => error.code === 'KT400' && pattern.test(error.message), JSON.stringify(patch));
  }
  await assert.rejects(rpc(db, 'kits-create-task', { kit_id: kit, expected_updated_at: '2020-01-01T00:00:00Z', ...base }), error => error.code === 'KT409');
  assert.equal((await one(db, 'SELECT count(*)::int n FROM tasks WHERE kit_id IS NOT NULL')).n, 0);
  const before = await stamp(db, kit);
  const result = await create({});
  assert.equal(result.codice_lavorazione, 'LAV-00000003');
  assert.equal(await stamp(db, kit), before, 'creare la lavorazione non invalida la versione kit');
  const task = await one(db, 'SELECT * FROM tasks WHERE id=$1', [result.task_id]);
  assert.deepEqual([task.titolo, task.descrizione, task.categoria, task.client_id, task.priorita, task.stato, task.wizard_completed, task.progresso,
    task.assigned_user_id, task.assigned_team_id, task.created_by, task.kit_id, task.parent_task_id, task.preventivo_id, Number(task.ore_stimate),
    Number(task.costo_stimato), task.ora_inizio, task.ora_fine, task.barcode_lavorazione],
  ['Installazione da kit', 'Montaggio', 'Impianti', client, 'alta', 'da_fare', true, 0, employee, null, actor, kit, parent, quote, 11.5, 0,
    '08:00:00', '17:00:00', 'AST-LAV-00000003']);
  assert.equal(task.data_inizio.toISOString().slice(0, 10), '2026-03-02');
  assert.deepEqual(JSON.parse(task.giornate_json), [
    { data: '2026-03-02', ora_inizio: '08:00', ora_fine: '17:00', giornata_intera: true, pausa_minuti: 60 },
    { data: '2026-03-03', ora_inizio: '09:00', ora_fine: '12:30', giornata_intera: false, pausa_minuti: 0 },
    { data: '2026-03-04', ora_inizio: '', ora_fine: '', giornata_intera: false, pausa_minuti: 0 }]);
  assert.deepEqual((await all(db, 'SELECT user_id,ruolo_assegnazione r,ore_assegnate::float8 h FROM task_assignments WHERE task_id=$1 ORDER BY user_id', [task.id]))
    .map(r => [r.user_id, r.r, r.h]), [[actor, 'membro', 11.5], [employee, 'membro', 11.5]]);
  assert.equal((await one(db, 'SELECT count(*)::int n FROM task_preventivi WHERE task_id=$1 AND preventivo_id=$2', [task.id, quote])).n, 1);
  const quoteReservation = await one(db, 'SELECT tipo_impegno,lavorazione_id FROM impegni_magazzino WHERE preventivo_id=$1', [quote]);
  assert.deepEqual([quoteReservation.tipo_impegno, quoteReservation.lavorazione_id], ['preventivo', null], 'come il web: nessun trasferimento impegni');
  assert.equal((await one(db, "SELECT count(*)::int n FROM kit_audit WHERE kit_id=$1 AND operation='admin_task_created'", [kit])).n, 1);
  await rpc(db, 'kits-delete', { kit_id: kit, expected_updated_at: await stamp(db, kit) });
  await assert.rejects(create({}), error => error.code === 'KT409');
});

function chain(data) {
  const query = { data, error: null };
  for (const name of ['select', 'eq', 'is', 'not', 'in', 'order', 'limit', 'or', 'ilike']) query[name] = () => query;
  query.maybeSingle = async () => ({ data: Array.isArray(data) ? data[0] ?? null : data, error: null });
  return query;
}

test('Kits API: task/order payload validation before RPC, task options and unrounded internal order quantities', async () => {
  const c = context();
  const stampValue = '2026-01-01T10:00:00.000000+00:00';
  const task = { action: 'kits-create-task', kit_id: id(20), expected_updated_at: stampValue, titolo: 'Lav', cliente_id: client,
    data_inizio: '2026-03-02', scadenza: '2026-03-03', dipendenti: [employee], giornate: [{ data: '2026-03-02', giornata_intera: true }] };
  const before = c.calls.length;
  for (const patch of [{ titolo: ' ' }, { cliente_id: undefined }, { scadenza: '2026-03-01' }, { data_inizio: '2026-02-30' }, { dipendenti: [] },
    { dipendenti: [employee, employee] }, { giornate: [] }, { giornate: [{ data: '2026-03-04' }] }, { priorita: 'x' },
    { giornate: [{ data: '2026-03-02', ora_inizio: '10:00', ora_fine: '' }] }, { preventivi: ['bad'] }]) {
    await assert.rejects(kitAction({ ...task, ...patch }, { id: actor }, c), JSON.stringify(patch));
  }
  for (const lines of [[], [{ line_id: id(41), quantita: 1.5 }], [{ line_id: id(41), quantita: 1 }, { line_id: id(41), quantita: 1 }]]) {
    await assert.rejects(kitAction({ action: 'kits-add-items', kit_id: id(20), expected_updated_at: stampValue, order_id: id(40), order_lines: lines }, { id: actor }, c));
  }
  assert.equal(c.calls.length, before);
  const created = await kitAction(task, { id: actor }, context({ data: { task_id: id(60), codice_lavorazione: 'LAV-00000009' } }));
  assert.equal(created.message, 'Lavorazione LAV-00000009 creata dal kit.');
  await kitAction({ action: 'kits-add-items', kit_id: id(20), expected_updated_at: stampValue, order_id: id(40), order_lines: [{ line_id: id(41), quantita: '2' }],
    items: [{ prodotto_id: productA, quantita: 99 }] }, { id: actor }, c);
  const call = c.calls.at(-1).parameters.p_data;
  assert.deepEqual([call.order_id, call.order_lines, call.items], [id(40), [{ line_id: id(41), quantita: 2 }], undefined]);
  await kitAction({ action: 'kits-delete', kit_id: id(20), expected_updated_at: stampValue, return_materials: 'true' }, { id: actor }, c);
  assert.equal(c.calls.at(-1).parameters.p_data.return_materials, undefined);
  const deleted = await kitAction({ action: 'kits-delete', kit_id: id(20), expected_updated_at: stampValue, return_materials: true }, { id: actor },
    context({ data: { stato: 'eliminato', returned: [{ prodotto_id: productA, quantita: 2 }] } }));
  assert.match(deleted.message, /reintegrati/);

  const reads = context();
  reads.supabaseAdmin.from = table => chain(table === 'kits' ? { id: id(20), codice_kit: 'KIT-1', cliente_id: client, stato: 'pronto' }
    : table === 'ordini_interni' ? { id: id(40), numero: 'OI-1', cliente_id: null } : [{ id: id(61), titolo: 'Padre' }]);
  const options = await kitAction({ action: 'kits-task-options', kit_id: id(20) }, { id: actor }, reads);
  assert.deepEqual(Object.keys(options), ['kit', 'cliente_id', 'employees', 'quotes', 'parents', 'linked_tasks']);
  assert.equal(options.cliente_id, client);
  assert.deepEqual(options.parents, [{ id: id(61), titolo: 'Padre' }]);
  const original = reads.readAll;
  reads.readAll = async (table, ...rest) => table === 'ordini_interni_items'
    ? [{ id: id(41), prodotto_id: productA, codice: 'CAV-1', descrizione: 'Cavo', quantita: '2.5' }] : original(table, ...rest);
  const order = await kitAction({ action: 'kits-internal-order', order_id: id(40) }, { id: actor }, reads);
  assert.deepEqual([order.groups[0].lines[0].quantita, order.groups[0].lines[0].frazionaria], [2.5, true]);
});

test('Kit SQL: create task notifications use production push triggers once per recipient, inactive users assignable, grants untouched', async t => {
  const db = await database(t);
  const inactive = id(70), quote = id(71);
  await db.exec(`INSERT INTO users(id,email,nome,cognome,stato,first_login,ruolo) VALUES ('${inactive}','i@example.test','Ina','Sospesa','sospeso',true,'tecnico');
    INSERT INTO admin_app_access VALUES ('${inactive}',false);
    INSERT INTO preventivi VALUES ('${quote}','PREV-9','${client}','accettato');`);
  const grants = async () => all(db, `SELECT u.id,u.stato,u.first_login,u.ruolo,u.auth_id,a.enabled FROM users u LEFT JOIN admin_app_access a ON a.user_id=u.id ORDER BY u.id`);
  const beforeGrants = await grants();
  const kit = (await rpc(db, 'kits-save', { nome_kit: 'Kit push', destinatario_tipo: 'cliente', cliente_id: client })).kit_id;
  const body = { kit_id: kit, titolo: 'Push', cliente_id: client, data_inizio: '2026-03-02', scadenza: '2026-03-02',
    dipendenti: [employee, actor, inactive], preventivi: [quote], giornate: [{ data: '2026-03-02', giornata_intera: true }] };
  const result = await rpc(db, 'kits-create-task', { ...body, expected_updated_at: await stamp(db, kit) });
  assert.deepEqual(result.notifiche, { disponibili: true, attive: true, accodate: 2, non_notificati: ['Ina Sospesa'] });
  const jobs = await all(db, "SELECT user_id,count(*)::int n FROM push_outbox WHERE entity_id=$1 AND kind='task' GROUP BY 1 ORDER BY 1", [result.task_id]);
  assert.deepEqual(jobs.map(r => [r.user_id, r.n]), [[actor, 1], [employee, 1]], 'un solo job push per destinatario attivo');
  assert.ok((await one(db, 'SELECT count(*)::int n FROM push_wake_requests')).n > 0, 'il trigger di produzione sveglia il dispatcher');
  assert.equal((await one(db, 'SELECT count(*)::int n FROM task_assignments WHERE task_id=$1', [result.task_id])).n, 3);
  assert.deepEqual(await grants(), beforeGrants, 'assegnare non cambia stato/accessi/credenziali');

  // Riferimento: la sequenza del wizard web (insert task, insert assegnazioni, update preventivo_id) accoda piu job per destinatario.
  await db.exec(`BEGIN;
    INSERT INTO tasks(id,titolo,client_id,assigned_user_id) VALUES ('${id(72)}','Web','${client}','${employee}');
    INSERT INTO task_assignments(task_id,user_id,ruolo_assegnazione) VALUES ('${id(72)}','${employee}','membro'),('${id(72)}','${actor}','membro');
    UPDATE tasks SET preventivo_id='${quote}' WHERE id='${id(72)}'; COMMIT;`);
  assert.ok((await one(db, "SELECT count(*)::int n FROM push_outbox WHERE entity_id=$1 AND user_id=$2", [id(72), employee])).n > 1);

  await db.exec('UPDATE push_settings SET enabled=false');
  const off = await rpc(db, 'kits-create-task', { ...body, expected_updated_at: await stamp(db, kit) });
  assert.deepEqual(off.notifiche, { disponibili: true, attive: false, accodate: 0 });
  assert.equal((await one(db, 'SELECT count(*)::int n FROM push_outbox WHERE entity_id=$1', [off.task_id])).n, 0);
});

test('Kit SQL: push enqueue failure rolls back whole task; post-commit dispatch failure keeps task and replay never duplicates', async t => {
  const db = await database(t);
  const kit = (await rpc(db, 'kits-save', { nome_kit: 'Kit retry', destinatario_tipo: 'cliente', cliente_id: client })).kit_id;
  const requestId = crypto.randomUUID();
  const body = { requestId, kit_id: kit, titolo: 'Retry', cliente_id: client, data_inizio: '2026-03-02', scadenza: '2026-03-02',
    dipendenti: [employee], giornate: [{ data: '2026-03-02' }], expected_updated_at: await stamp(db, kit) };
  const counts = async () => one(db, `SELECT (SELECT count(*)::int FROM tasks) t,(SELECT count(*)::int FROM task_assignments) a,
    (SELECT count(*)::int FROM push_outbox) o,(SELECT count(*)::int FROM admin_warehouse_kit_operations WHERE id=$1) r`, [requestId]);
  await db.exec('INSERT INTO push_wake_failure VALUES (true)');
  await assert.rejects(rpc(db, 'kits-create-task', body), error => error.code === 'P0002');
  assert.deepEqual(await counts(), { t: 0, a: 0, o: 0, r: 0 }, 'nessun successo parziale nascosto');
  await db.exec('DELETE FROM push_wake_failure');
  const created = await rpc(db, 'kits-create-task', body);
  assert.equal(created.notifiche.accodate, 1);
  await db.exec(`UPDATE push_outbox SET status='failed',attempts=8 WHERE entity_id='${created.task_id}'`); // worker esterno fallito dopo il commit
  const replay = await rpc(db, 'kits-create-task', body);
  assert.deepEqual([replay.replayed, replay.task_id], [true, created.task_id]);
  assert.deepEqual(await counts(), { t: 1, a: 1, o: 1, r: 1 }, 'ritentare non duplica lavorazione ne notifiche');
});

test('Kits API: task notification gaps return explicit warning with truthful created message; options include inactive employees', async () => {
  const base = { action: 'kits-create-task', kit_id: id(20), expected_updated_at: '2026-01-01T10:00:00.000000+00:00', titolo: 'Lav', cliente_id: client,
    data_inizio: '2026-03-02', scadenza: '2026-03-02', dipendenti: [employee], giornate: [{ data: '2026-03-02' }] };
  const run = notifiche => kitAction(base, { id: actor }, context({ data: { task_id: id(60), codice_lavorazione: 'LAV-00000009', notifiche } }));
  const full = await run({ disponibili: true, attive: true, accodate: 1, non_notificati: [] });
  assert.equal(full.message, 'Lavorazione LAV-00000009 creata dal kit.');
  assert.equal('warning' in full, false);
  const partial = await run({ disponibili: true, attive: true, accodate: 1, non_notificati: ['Ina Sospesa'] });
  assert.deepEqual([partial.ok, partial.task_id], [true, id(60)]);
  assert.match(partial.warning, /Ina Sospesa/);
  assert.match(partial.message, /^Lavorazione LAV-00000009 creata dal kit\. Attenzione: /);
  assert.match((await run({ disponibili: true, attive: false, accodate: 0 })).warning, /disattivate/);
  assert.match((await run({ disponibili: false, accodate: 0 })).warning, /non disponibili/);

  const reads = context();
  reads.supabaseAdmin.from = table => chain(table === 'kits' ? { id: id(20), codice_kit: 'KIT-1', cliente_id: client, stato: 'pronto' } : []);
  const original = reads.readAll;
  reads.readAll = async (table, ...rest) => table === 'users'
    ? [{ id: employee, nome: 'Elio', cognome: 'Tecnico', ruolo: 'tecnico', stato: 'attivo' }, { id: id(70), nome: 'Ina', cognome: 'Sospesa', ruolo: 'tecnico', stato: 'sospeso' }]
    : original(table, ...rest);
  const options = await kitAction({ action: 'kits-task-options', kit_id: id(20) }, { id: actor }, reads);
  assert.deepEqual(options.employees.map(row => [row.id, row.stato, row.nome_completo]), [[employee, 'attivo', 'Elio Tecnico'], [id(70), 'sospeso', 'Ina Sospesa']]);
});
