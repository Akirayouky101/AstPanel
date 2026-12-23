import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { orderAction } from '../Api/admin-warehouse-orders.js';

const { PGlite } = await import(process.env.PGLITE_MODULE || '@electric-sql/pglite');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const actor = id(1), supplier = id(2), product = id(3);
const sql = await readFile(new URL('../migrations/admin-warehouse-orders.sql', import.meta.url), 'utf8');
const bootstrap = `
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
CREATE TABLE users(id uuid PRIMARY KEY,auth_id uuid,stato text,first_login boolean);
CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY REFERENCES users,enabled boolean);
CREATE TABLE fornitori(id uuid PRIMARY KEY,attivo boolean,ragione_sociale text,email text,telefono text);
CREATE TABLE components(id uuid PRIMARY KEY,nome text,codice text,descrizione text,stato text,fornitore_id uuid,prezzo_acquisto numeric,
giacenza numeric DEFAULT 0,quantita_disponibile integer DEFAULT 0,ha_seriale boolean DEFAULT false,um text,unita_misura text);
CREATE TABLE component_fornitori(id uuid PRIMARY KEY,component_id uuid,fornitore_id uuid,attivo boolean,prezzo_acquisto numeric,codice_fornitore text);
CREATE TABLE ordini_fornitore(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),numero text UNIQUE,fornitore_id uuid REFERENCES fornitori,
fornitore_nome text,fornitore_email text,fornitore_telefono text,oggetto text,data_ordine date,data_consegna_prevista date,data_consegna_effettiva date,
stato text,totale_ordine numeric(10,2),note_interne text,created_by uuid,updated_at timestamptz DEFAULT clock_timestamp(),created_at timestamptz DEFAULT now(),
ricevuto_at timestamptz,richiesta_id uuid,ordine_interno_id uuid,destinazioni jsonb);
CREATE TABLE ordini_fornitore_items(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),ordine_id uuid REFERENCES ordini_fornitore ON DELETE CASCADE,
prodotto_id uuid REFERENCES components,codice text,descrizione text,um text,quantita_ordinata numeric(10,2),quantita_ricevuta numeric(10,2) DEFAULT 0,
prezzo_acquisto numeric(10,2),importo numeric(10,2),stato text DEFAULT 'da_ricevere',destinazione_id text,seriali text[],created_at timestamptz DEFAULT now());
CREATE TABLE movimenti_magazzino(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),prodotto_id uuid REFERENCES components,ordine_fornitore_id uuid REFERENCES ordini_fornitore ON DELETE SET NULL,
codice text,descrizione text,tipo_movimento text,quantita numeric,causale text,created_by uuid,note text,giacenza_prima numeric,giacenza_dopo numeric);
CREATE TABLE richieste_preventivo_fornitori(id uuid PRIMARY KEY,stato text,ordine_fornitore_id uuid);
CREATE TABLE ordini_interni(id uuid PRIMARY KEY,stato text,numero_ordine_fornitore text);
CREATE TABLE ordini_email_log(id uuid DEFAULT gen_random_uuid(),ordine_id uuid REFERENCES ordini_fornitore ON DELETE CASCADE,ordine_numero text,destinatari jsonb,cc text,inviato_da uuid,inviato_da_nome text);
CREATE SEQUENCE test_order_number;
CREATE FUNCTION generate_ordine_numero() RETURNS text LANGUAGE sql AS $$ SELECT 'OF-'||nextval('test_order_number') $$;
CREATE FUNCTION update_ordini_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at=clock_timestamp();RETURN NEW;END $$;
CREATE TRIGGER ordini_updated_at BEFORE UPDATE ON ordini_fornitore FOR EACH ROW EXECUTE FUNCTION update_ordini_updated_at();
CREATE FUNCTION sync_giacenza_to_quantita() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
IF NEW.giacenza IS DISTINCT FROM OLD.giacenza THEN NEW.quantita_disponibile:=NEW.giacenza; END IF;
IF NEW.quantita_disponibile IS DISTINCT FROM OLD.quantita_disponibile THEN NEW.giacenza:=NEW.quantita_disponibile; END IF; RETURN NEW;
END $$;
CREATE TRIGGER trg_sync_giacenza BEFORE UPDATE ON components FOR EACH ROW EXECUTE FUNCTION sync_giacenza_to_quantita();
CREATE FUNCTION aggiorna_giacenza_da_movimento() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
SELECT giacenza INTO NEW.giacenza_prima FROM components WHERE id=NEW.prodotto_id;
UPDATE components SET giacenza=coalesce(giacenza,0)+NEW.quantita WHERE id=NEW.prodotto_id;
NEW.giacenza_dopo:=NEW.giacenza_prima+NEW.quantita;RETURN NEW;
END $$;
CREATE TRIGGER trigger_aggiorna_giacenza BEFORE INSERT ON movimenti_magazzino FOR EACH ROW EXECUTE FUNCTION aggiorna_giacenza_da_movimento();
`;

async function database(t) {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(bootstrap);
  await db.exec(sql);
  await db.query('INSERT INTO users VALUES($1,$1,$2,false)', [actor, 'attivo']);
  await db.query('INSERT INTO admin_app_access VALUES($1,true)', [actor]);
  await db.query('INSERT INTO fornitori VALUES($1,true,$2,$3,$4)', [supplier, 'Synthetic Supplier', 'orders@example.test', '000']);
  await db.query('INSERT INTO components(id,nome,codice,stato,fornitore_id,prezzo_acquisto) VALUES($1,$2,$3,$4,$5,2)', [product, 'Synthetic Product', 'SYN-01', 'attivo', supplier]);
  return db;
}
async function rpc(db, action, data) {
  return (await db.query('SELECT admin_warehouse_order($1,$2,$3::jsonb) AS result', [actor, action, JSON.stringify(data)])).rows[0].result;
}
const newData = (quantity = 4) => ({
  operationId: crypto.randomUUID(),
  record: { fornitore_id: supplier, oggetto: 'Synthetic order', data_ordine: '2026-11-10', stato: 'ordinato' },
  items: [{ prodotto_id: product, codice: 'SYN-01', descrizione: 'Synthetic Product', um: 'pz', quantita_ordinata: quantity, prezzo_acquisto: 2 }]
});
async function state(db, order) {
  const record = (await db.query('SELECT * FROM ordini_fornitore WHERE id=$1', [order])).rows[0];
  const items = (await db.query('SELECT * FROM ordini_fornitore_items WHERE ordine_id=$1', [order])).rows;
  return { record, items, expectedUpdatedAt: record.updated_at };
}
function context() {
  const calls = [];
  return {
    calls,
    invalid(message, status = 400) { throw Object.assign(new Error(message), { status }); },
    validId(value) { if (!/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(value)) throw new Error('ID non valido'); return value; },
    unwrap({ data, error }) { if (error) throw error; return data; },
    async readAll(table, columns, ordering, filter) {
      calls.push({ table, columns, ordering, filter });
      return table === 'ordini_fornitore' ? [{ id: id(10), fornitore_nome: 'Old name', fornitore: { ragione_sociale: 'Current supplier name' } }] : [];
    },
    supabaseAdmin: { async rpc(name, parameters) { calls.push({ name, parameters }); return { data: { id: id(10), message: 'Ordine salvato.' } }; } }
  };
}

test('Orders API: all collections load, auth actor is server-selected, malformed input never writes', async () => {
  const c = context();
  assert.equal(await orderAction({ action: 'users-list' }, {}, c), null);
  const loaded = await orderAction({ action: 'orders-load' }, {}, c);
  assert.deepEqual(Object.keys(loaded), ['orders', 'suppliers', 'products', 'offers', 'barcodes']);
  assert.equal(loaded.orders[0].fornitore_nome, 'Current supplier name');
  assert.equal(c.calls.length, 5);
  const input = newData();
  await orderAction({ action: 'orders-save', ...input, actor: id(99) }, { id: actor }, c);
  assert.equal(c.calls.at(-1).parameters.p_actor, actor);
  const maximum = newData(1);
  maximum.items[0].prezzo_acquisto = 99999999.99;
  await orderAction({ action: 'orders-save', ...maximum }, { id: actor }, c);
  const before = c.calls.length;
  for (const bad of [0, -1, 0.5, '2', NaN]) {
    await assert.rejects(() => orderAction({ action: 'orders-save', ...newData(bad) }, { id: actor }, c));
  }
  const invalidPrice = newData();
  invalidPrice.items[0].prezzo_acquisto = 1.234;
  await assert.rejects(() => orderAction({ action: 'orders-save', ...invalidPrice }, { id: actor }, c), /due decimali/);
  await assert.rejects(() => orderAction({ action: 'orders-save', ...maximum, items: [{ ...maximum.items[0], quantita_ordinata: 2 }] }, { id: actor }, c), /limite contabile/);
  await assert.rejects(() => orderAction({ action: 'orders-receive', id: id(8), items: [{ id: id(9), quantity: 1, serials: ['dup', 'dup'] }] }, { id: actor }, c));
  await assert.rejects(() => orderAction({ action: 'orders-delete', id: id(8) }, { id: actor }, c));
  assert.equal(c.calls.length, before);
});

test('Order transactions: partial/full receipts adjust physical stock exactly once, stale retries fail and idempotent retry returns result', async t => {
  const db = await database(t);
  const data = newData();
  const saved = await rpc(db, 'save', data);
  await db.exec(sql);
  assert.deepEqual(await rpc(db, 'save', data), saved);
  let current = await state(db, saved.id);
  const input = { id: saved.id, operationId: crypto.randomUUID(), expectedUpdatedAt: current.expectedUpdatedAt,
    items: [{ id: current.items[0].id, quantity: 2, serials: [] }] };
  await assert.rejects(() => rpc(db, 'receive', { ...input, items: [...input.items, { id: id(999), quantity: 1, serials: [] }] }), /non appartenente/);
  assert.equal(Number((await db.query('SELECT giacenza FROM components')).rows[0].giacenza), 0);
  assert.equal((await db.query('SELECT * FROM movimenti_magazzino')).rows.length, 0);
  assert.equal(Number((await state(db, saved.id)).items[0].quantita_ricevuta), 0);
  await rpc(db, 'receive', input);
  await rpc(db, 'receive', input);
  assert.equal(Number((await db.query('SELECT giacenza FROM components')).rows[0].giacenza), 2);
  assert.equal((await db.query('SELECT * FROM movimenti_magazzino')).rows.length, 1);
  await assert.rejects(() => rpc(db, 'receive', { ...input, operationId: crypto.randomUUID() }), /modificato/);
  current = await state(db, saved.id);
  assert.equal(current.record.stato, 'parzialmente_ricevuto');
  await rpc(db, 'receive', { ...input, operationId: crypto.randomUUID(), expectedUpdatedAt: current.expectedUpdatedAt,
    items: [{ id: current.items[0].id, quantity: 4, serials: [] }] });
  assert.equal(Number((await db.query('SELECT giacenza FROM components')).rows[0].giacenza), 4);
  assert.equal((await state(db, saved.id)).record.stato, 'ricevuto');
});

test('Atomic rollback: bad later item leaves no order or stock, no received deletion/replacement, stock reversal is signed once', async t => {
  const db = await database(t);
  const data = newData();
  await assert.rejects(() => rpc(db, 'save', { ...data, items: [...data.items, { ...data.items[0], quantita_ordinata: -1 }] }));
  assert.equal((await db.query('SELECT * FROM ordini_fornitore')).rows.length, 0);
  const saved = await rpc(db, 'save', newData());
  let current = await state(db, saved.id);
  await rpc(db, 'receive', { id: saved.id, operationId: crypto.randomUUID(), expectedUpdatedAt: current.expectedUpdatedAt,
    items: [{ id: current.items[0].id, quantity: 4, serials: [] }] });
  current = await state(db, saved.id);
  await assert.rejects(() => rpc(db, 'save', { id: saved.id, expectedUpdatedAt: current.expectedUpdatedAt,
    ...newData(), items: [{ ...newData().items[0], quantita_ordinata: 1 }] }), /ricevute/);
  await rpc(db, 'delete', { id: saved.id, expectedUpdatedAt: current.expectedUpdatedAt, reverseStock: true, operationId: crypto.randomUUID() });
  assert.equal(Number((await db.query('SELECT giacenza FROM components')).rows[0].giacenza), 0);
  assert.deepEqual((await db.query('SELECT quantita FROM movimenti_magazzino ORDER BY quantita')).rows.map(row => Number(row.quantita)), [-4, 4]);
  assert.equal((await db.query('SELECT * FROM ordini_fornitore')).rows.length, 0);
  const maximum = newData(1);
  maximum.items[0].prezzo_acquisto = 99999999.99;
  const maximumSaved = await rpc(db, 'save', maximum);
  assert.equal(Number((await state(db, maximumSaved.id)).record.totale_ordine), 99999999.99);
});

test('Serial counts, access revocation, SQL role ACL and fractional quantities are enforced', async t => {
  const db = await database(t);
  await db.exec('UPDATE components SET ha_seriale=true');
  const saved = await rpc(db, 'save', newData());
  const current = await state(db, saved.id);
  const payload = { id: saved.id, expectedUpdatedAt: current.expectedUpdatedAt, items: [{ id: current.items[0].id, quantity: 2, serials: ['one'] }] };
  await assert.rejects(() => rpc(db, 'receive', payload), /seriale/);
  assert.equal(Number((await db.query('SELECT giacenza FROM components')).rows[0].giacenza), 0);
  await assert.rejects(() => rpc(db, 'receive', { ...payload, items: [{ ...payload.items[0], quantity: 0.5 }] }), /Quantita/);
  await db.exec('UPDATE admin_app_access SET enabled=false');
  await assert.rejects(() => rpc(db, 'save', newData()), /revocato/);
  const acl = (await db.query("SELECT has_function_privilege('authenticated','admin_warehouse_order(uuid,text,jsonb)','EXECUTE') AS allowed")).rows[0];
  assert.equal(acl.allowed, false);
});

test('Linked requests close on complete receipt and reopen atomically on deletion; insufficient reversal rolls back', async t => {
  const db = await database(t);
  const saved = await rpc(db, 'save', newData());
  await db.query("INSERT INTO richieste_preventivo_fornitori VALUES($1,'accettato',$2)", [id(50), saved.id]);
  await db.query("INSERT INTO ordini_interni VALUES($1,'evaso',(SELECT numero FROM ordini_fornitore WHERE id=$2))", [id(51), saved.id]);
  await db.query('UPDATE ordini_fornitore SET richiesta_id=$1,ordine_interno_id=$2 WHERE id=$3', [id(50), id(51), saved.id]);
  let current = await state(db, saved.id);
  await rpc(db, 'receive', { id: saved.id, expectedUpdatedAt: current.expectedUpdatedAt,
    items: [{ id: current.items[0].id, quantity: 4, serials: [] }] });
  assert.equal((await db.query('SELECT stato FROM richieste_preventivo_fornitori')).rows[0].stato, 'chiuso');
  assert.equal((await db.query('SELECT stato FROM ordini_interni')).rows[0].stato, 'chiuso');
  await db.exec("INSERT INTO movimenti_magazzino(prodotto_id,tipo_movimento,quantita) SELECT id,'scarico',-3 FROM components");
  current = await state(db, saved.id);
  await assert.rejects(() => rpc(db, 'delete', { id: saved.id, expectedUpdatedAt: current.expectedUpdatedAt, reverseStock: true }), /insufficiente/);
  assert.equal((await db.query('SELECT * FROM ordini_fornitore')).rows.length, 1);
  assert.equal((await db.query('SELECT * FROM movimenti_magazzino')).rows.length, 2);
  await rpc(db, 'delete', { id: saved.id, expectedUpdatedAt: current.expectedUpdatedAt, reverseStock: false });
  assert.equal(Number((await db.query('SELECT giacenza FROM components')).rows[0].giacenza), 1);
  assert.equal((await db.query('SELECT stato FROM richieste_preventivo_fornitori')).rows[0].stato, 'accettato');
  assert.equal((await db.query('SELECT stato FROM ordini_interni')).rows[0].stato, 'approvato');
});

test('Substitution uses supplier offers, recalculates totals and preserves unrelated rows; email completion logs once', async t => {
  const db = await database(t);
  const saved = await rpc(db, 'save', newData());
  await db.query("INSERT INTO components(id,nome,codice,stato,prezzo_acquisto) VALUES($1,'Replacement','REPL','attivo',9)", [id(60)]);
  await db.query("INSERT INTO component_fornitori VALUES($1,$2,$3,true,3,'SUP-REPL')", [id(61), id(60), supplier]);
  let current = await state(db, saved.id);
  const itemId = current.items[0].id;
  await rpc(db, 'substitute', { id: saved.id, expectedUpdatedAt: current.expectedUpdatedAt, itemId, productId: id(60) });
  current = await state(db, saved.id);
  assert.equal(current.items[0].id, itemId);
  assert.equal(current.items[0].codice, 'SUP-REPL');
  assert.equal(Number(current.record.totale_ordine), 12);
  assert.equal((await db.query('SELECT * FROM movimenti_magazzino')).rows.length, 0);
  await db.query("INSERT INTO admin_warehouse_email_requests(id,ordine_id,actor_id,status) VALUES($1,$2,$3,'pending')", [id(62), saved.id, actor]);
  const completion = { id: saved.id, requestId: id(62), recipients: ['supplier@example.test'], cc: [], actorName: 'Synthetic Actor' };
  await rpc(db, 'email-complete', completion);
  await assert.rejects(() => rpc(db, 'email-complete', completion), /non registrabile/);
  assert.equal((await db.query('SELECT * FROM ordini_email_log')).rows.length, 1);
  assert.equal((await db.query('SELECT inviato_da FROM ordini_email_log')).rows[0].inviato_da, actor);
});

test('Email is a real provider call; failed/uncertain sends never create successful history or permit same-request resend', async () => {
  const c = context();
  let inserted = null;
  let sends = 0;
  c.authorization = 'Bearer synthetic';
  c.publicKey = 'public-test';
  c.supabaseUrl = 'https://example.test';
  c.readAll = async () => [{ codice: '<SYN>', descrizione: 'Synthetic', quantita_ordinata: 1, um: 'pz' }];
  c.supabaseAdmin.from = table => {
    const query = {
      select() { return this; }, eq() { return this; },
      async maybeSingle() { return { data: table === 'ordini_fornitore' ? { id: id(20), stato: 'ordinato', fornitore_id: supplier, destinazioni: [], updated_at: '2026-11-10T10:00:00Z' } :
        table === 'fornitori' ? { ragione_sociale: '<Supplier>' } : inserted }; },
      async insert(value) { inserted = value; return { data: value }; }
    };
    return query;
  };
  c.supabaseAdmin.rpc = async (name, args) => {
    c.calls.push({ name, args });
    if (args.p_action === 'email-prepare') inserted = { id: args.p_data.requestId, status: 'pending' };
    return { data: {} };
  };
  c.fetcher = async (_url, request) => {
    sends++;
    assert.equal(JSON.parse(request.body).fornitoreNome, '&lt;Supplier&gt;');
    return { ok: false, status: 503 };
  };
  const payload = { action: 'orders-email', id: id(20), requestId: id(30), expectedUpdatedAt: '2026-11-10T10:00:00Z', recipients: ['supplier@example.test'], cc: [] };
  await assert.rejects(() => orderAction(payload, { id: actor }, c), /non confermato/);
  assert.equal(inserted.status, 'pending');
  await assert.rejects(() => orderAction(payload, { id: actor }, c), /gia richiesto/);
  assert.equal(sends, 1);
  assert.deepEqual(c.calls.map(call => call.args.p_action), ['email-prepare']);
  inserted = null;
  c.fetcher = async () => ({ ok: true, json: async () => ({ error: 'Unexpected payload' }) });
  await assert.rejects(() => orderAction({ ...payload, requestId: id(31) }, { id: actor }, c), /priva di conferma/);
  assert.ok(c.calls.every(call => call.args.p_action === 'email-prepare'));
});
