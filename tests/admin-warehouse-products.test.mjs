import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';
import { productAction } from '../Api/admin-warehouse-products.js';

const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const actor = id(1), authId = id(2), supplier = id(3), supplier2 = id(4);
const sql = await readFile(new URL('../migrations/admin-warehouse-products.sql', import.meta.url), 'utf8');
const bootstrap = `
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
CREATE TABLE users(id uuid PRIMARY KEY,auth_id uuid,stato text,first_login boolean);
CREATE TABLE admin_app_access(user_id uuid PRIMARY KEY REFERENCES users,enabled boolean);
CREATE FUNCTION can_access_admin_app() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$
 SELECT EXISTS(SELECT 1 FROM users u JOIN admin_app_access a ON a.user_id=u.id
 WHERE u.auth_id=auth.uid() AND u.stato='attivo' AND a.enabled)
$$;
CREATE TABLE fornitori(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),ragione_sociale text,codice_fornitore text,logo_url text,
 partita_iva text,telefono text,email text,citta text,attivo boolean DEFAULT true);
CREATE TABLE components(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),nome text,descrizione text,categoria text,codice text UNIQUE,
 barcode text,quantita_disponibile integer DEFAULT 0,giacenza numeric DEFAULT 0,unita_misura text,um text,
 prezzo_unitario numeric,prezzo_acquisto numeric,giacenza_minima numeric,fornitore_id uuid REFERENCES fornitori,
 fornitore_preferito_id uuid,stato text DEFAULT 'attivo',foto_url text,ha_seriale boolean DEFAULT false,
 gruppo_taglia_id uuid,deleted_at timestamptz,deleted_by uuid REFERENCES users);
CREATE TABLE impegni_magazzino(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),prodotto_id uuid REFERENCES components,
 quantita_impegnata numeric,stato text);
CREATE TABLE movimenti_magazzino(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),prodotto_id uuid REFERENCES components,
 tipo_movimento text,quantita numeric,causale text,created_by uuid REFERENCES users,data_movimento timestamptz,
 giacenza_prima numeric,giacenza_dopo numeric);
-- Representative production BEFORE triggers, including the integer mirror:
CREATE FUNCTION sync_giacenza_to_quantita() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.giacenza IS DISTINCT FROM OLD.giacenza THEN NEW.quantita_disponibile:=NEW.giacenza; END IF;
 IF NEW.quantita_disponibile IS DISTINCT FROM OLD.quantita_disponibile THEN NEW.giacenza:=NEW.quantita_disponibile; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER sync_giacenza BEFORE UPDATE ON components FOR EACH ROW EXECUTE FUNCTION sync_giacenza_to_quantita();
CREATE FUNCTION aggiorna_giacenza_da_movimento() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 SELECT giacenza INTO NEW.giacenza_prima FROM components WHERE id=NEW.prodotto_id;
 IF NEW.tipo_movimento IN ('carico','scarico','reintegro','rettifica') THEN
  UPDATE components SET giacenza=coalesce(giacenza,0)+NEW.quantita WHERE id=NEW.prodotto_id;
 END IF;
 SELECT giacenza INTO NEW.giacenza_dopo FROM components WHERE id=NEW.prodotto_id;
 RETURN NEW;
END $$;
CREATE TRIGGER movement_stock BEFORE INSERT ON movimenti_magazzino FOR EACH ROW EXECUTE FUNCTION aggiorna_giacenza_da_movimento();
CREATE FUNCTION product_barcode() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN IF NEW.barcode IS NULL THEN NEW.barcode:='ZG-'||NEW.id::text; END IF; RETURN NEW; END $$;
CREATE TRIGGER generate_barcode BEFORE INSERT ON components FOR EACH ROW EXECUTE FUNCTION product_barcode();
CREATE VIEW v_giacenze_complete AS SELECT c.id,c.giacenza AS giacenza_fisica,
 coalesce((SELECT sum(quantita_impegnata) FROM impegni_magazzino i WHERE i.prodotto_id=c.id AND i.stato='attivo'),0) AS giacenza_impegnata,
 c.giacenza-coalesce((SELECT sum(quantita_impegnata) FROM impegni_magazzino i WHERE i.prodotto_id=c.id AND i.stato='attivo'),0) AS giacenza_libera FROM components c;
CREATE VIEW v_movimenti_dettagliato AS SELECT * FROM movimenti_magazzino;
`;

function baseProduct(overrides = {}) {
  return { nome: 'Sensore', descrizione: 'Sensore ingresso', categoria: 'Componentistica', codice: '', barcode: '',
    barcodes: [], um: 'pz', giacenza_minima: 2, ha_seriale: false, prezzo_acquisto: 10.5, foto_url: '', suppliers: [], ...overrides };
}
async function fixture(t) {
  const db = new PGlite();
  t.after(() => db.close());
  await db.exec(bootstrap);
  for (const file of ['add-multi-fornitori-prodotti.sql', 'add-barcode-secondari-prodotti.sql', 'add-gruppo-taglia-vestiario.sql']) {
    await db.exec(await readFile(new URL(`../${file}`, import.meta.url), 'utf8'));
  }
  await db.exec(sql);
  await db.query('INSERT INTO users VALUES($1,$2,$3,false)', [actor, authId, 'attivo']);
  await db.query('INSERT INTO admin_app_access VALUES($1,true)', [actor]);
  await db.query('INSERT INTO fornitori(id,ragione_sociale) VALUES($1,$2),($3,$4)', [supplier, 'Fornitore A', supplier2, 'Fornitore B']);
  const reads = [], calls = [];
  const context = {
    invalid(message, status = 400) { throw Object.assign(new Error(message), { status }); },
    validId(value) { assert.match(value, /^[0-9a-f-]{36}$/i); return value; },
    unwrap({ data, error }) { if (error) throw error; return data; },
    supabaseAdmin: {
      async rpc(name, payload) {
        calls.push({ name, payload });
        assert.equal(name, 'admin_warehouse_products_action');
        try {
          const result = await db.query('SELECT admin_warehouse_products_action($1,$2,$3::jsonb) result',
            [payload.p_actor, payload.p_action, JSON.stringify(payload.p_body)]);
          return { data: result.rows[0].result };
        } catch (error) { return { error }; }
      }
    },
    async readAll(table, columns, ordering, filter = query => query) {
      const filters = [];
      filter({ eq(key, value) { filters.push([key, value]); return this; } });
      reads.push({ table, columns, ordering, filters });
      const where = filters.length ? ' WHERE ' + filters.map(([key], i) => `t.${key}=$${i + 1}`).join(' AND ') : '';
      // Round-trip row JSON like PostgREST (numeric is a JSON number, not a string).
      const { rows } = await db.query(`SELECT to_jsonb(t) row FROM ${table} t${where} ORDER BY ${ordering.map(key => `t.${key}`).join(',')}`,
        filters.map(([, value]) => value));
      return rows.map(({ row }) => {
        if (columns === '*') return row;
        return Object.fromEntries(columns.split(',').map(key => [key, row[key]]));
      });
    }
  };
  const call = (action, fields = {}, profile = { id: actor }) => productAction({ action, ...fields }, profile, context);
  const load = async () => (await call('products-load')).products;
  const create = async (overrides = {}, extra = {}) => call('products-save', { product: baseProduct(overrides), initial_stock: 0, ...extra });
  return { db, context, call, load, create, reads, calls };
}

test('unrelated dispatch is null; unknown product actions fail explicitly', async () => {
  assert.equal(await productAction({ action: 'orders-load' }, {}, {}), null);
  assert.equal(await productAction({}, {}, {}), null);
  await assert.rejects(() => productAction({ action: 'products-unknown' }, {}, {
    invalid(message) { throw new Error(message); }
  }), /non riconosciuta/);
});

test('load merges stock, aliases, primary/secondary suppliers and preserves exact conflict snapshot', async t => {
  const f = await fixture(t);
  const result = await f.create({ barcode: 'MAIN', barcodes: ['ALT-1', 'ALT-2'], suppliers: [
    { fornitore_id: supplier, prezzo_acquisto: 12.5, codice_fornitore: 'A-CODE', principale: true },
    { fornitore_id: supplier2, prezzo_acquisto: 9.5, codice_fornitore: 'B-CODE', principale: false }
  ] }, { initial_stock: 8 });
  const [product] = await f.load();
  assert.equal(product.id, result.ids[0]);
  assert.equal(product.stock.giacenza_fisica, 8);
  assert.deepEqual(product.barcodes, ['ALT-1', 'ALT-2']);
  assert.equal(product.suppliers.length, 2);
  assert.equal(product.prezzo_acquisto, 12.5);
  assert.equal(product.expected.component.giacenza, 8);
  assert.deepEqual(product.expected.suppliers, product.suppliers);
  assert.equal((await f.call('products-load')).suppliers.length, 2);
  assert.equal(f.reads.filter(r => r.table === 'components').every(r => r.filters.some(([k, v]) => k === 'stato' && v === 'attivo')), true);
});

test('stock starts with a single audited movement; loads and unloads apply exactly once, negative scarico', async t => {
  const f = await fixture(t);
  await f.create({}, { initial_stock: 5 });
  let [product] = await f.load();
  await f.call('products-move', { id: product.id, expected: product.expected, type: 'carico', quantity: 3, reason: 'DDT' });
  [product] = await f.load();
  assert.equal(product.giacenza, 8);
  assert.equal(product.quantita_disponibile, 8);
  await f.call('products-move', { id: product.id, expected: product.expected, type: 'scarico', quantity: 2, reason: 'Cantiere' });
  [product] = await f.load();
  assert.equal(product.giacenza, 6);
  assert.equal(product.quantita_disponibile, 6);
  const moves = (await f.call('products-history', { id: product.id })).movements;
  assert.deepEqual(moves.map(m => m.quantita), [5, 3, -2]);
  assert.deepEqual(moves.map(m => m.giacenza_dopo), [5, 8, 6]);
  assert.ok(moves.every(m => m.created_by === actor));
});

test('save updates metadata, all supplier prices/codes and aliases atomically without touching stock', async t => {
  const f = await fixture(t);
  await f.create({ barcode: 'MAIN', barcodes: ['OLD'] }, { initial_stock: 5 });
  let [p] = await f.load();
  await f.call('products-save', { id: p.id, expected: p.expected, product: baseProduct({ nome: 'Sensore aggiornato', barcode: 'NEW',
    barcodes: ['ALT'], foto_url: 'https://example.test/photo.jpg', ha_seriale: true, prezzo_acquisto: 30,
    suppliers: [{ fornitore_id: supplier, prezzo_acquisto: 20, codice_fornitore: 'SUP', principale: true }] }) });
  [p] = await f.load();
  assert.equal(p.nome, 'Sensore aggiornato'); assert.equal(p.giacenza, 5);
  assert.equal(p.ha_seriale, true); assert.equal(p.prezzo_acquisto, 20); assert.deepEqual(p.barcodes, ['ALT']);
  assert.equal(p.suppliers[0].codice_fornitore, 'SUP');
  await assert.rejects(() => f.call('products-save', { id: p.id, expected: p.expected,
    product: baseProduct({ nome: 'Should rollback', barcode: 'NEW', suppliers: [
      { fornitore_id: id(999), prezzo_acquisto: 1, codice_fornitore: '', principale: true }
    ] }) }), /Fornitori inesistenti/);
  assert.equal((await f.load())[0].nome, 'Sensore aggiornato');
});

test('optimistic conflicts cover stock, metadata, secondary barcodes and supplier links', async t => {
  const f = await fixture(t);
  await f.create({ barcode: 'MAIN' });
  const mutate = async (statement, params) => {
    const [old] = await f.load();
    await f.db.query(statement, [old.id, ...params]);
    await assert.rejects(() => f.call('products-delete', { id: old.id, expected: old.expected }), /altro operatore/);
    assert.equal((await f.load()).length, 1);
  };
  await mutate('UPDATE components SET nome=$2 WHERE id=$1', ['Other']);
  await mutate('UPDATE components SET giacenza=$2 WHERE id=$1', [4]);
  await mutate('INSERT INTO component_barcodes(component_id,barcode) VALUES($1,$2)', ['NEW-ALIAS']);
  await mutate('INSERT INTO component_fornitori(component_id,fornitore_id,prezzo_acquisto,principale) VALUES($1,$2,2,true)', [supplier]);
});

test('bulk receipt is all-or-nothing on a later stale product and succeeds with fresh snapshots', async t => {
  const f = await fixture(t);
  await f.create({ nome: 'A', barcode: 'A' });
  await f.create({ nome: 'B', barcode: 'B' });
  let products = await f.load();
  const items = products.map(p => ({ id: p.id, expected: p.expected, quantity: 2 }));
  await f.db.query('UPDATE components SET nome=$2 WHERE id=$1', [products[1].id, 'B changed']);
  await assert.rejects(() => f.call('products-bulk-load', { items }), /altro operatore/);
  assert.equal((await f.db.query('SELECT count(*) n FROM movimenti_magazzino')).rows[0].n, 0);
  products = await f.load();
  await f.call('products-bulk-load', { items: products.map(p => ({ id: p.id, expected: p.expected, quantity: 2 })) });
  assert.deepEqual((await f.load()).map(p => p.giacenza), [2, 2]);
});

test('all variant records, shared main barcode, generated barcode, inheritance and added sizes', async t => {
  const f = await fixture(t);
  await f.create({ nome: 'Polo', categoria: 'Vestiario', codice: 'POLO' }, { variants: [
    { taglia: 'M', barcode: 'SHARED', giacenza: 2 }, { taglia: 'L', barcode: 'SHARED', giacenza: 3 }
  ] });
  let products = await f.load();
  assert.equal(products.length, 2); assert.equal(products[0].gruppo_taglia_id, products[1].gruppo_taglia_id);
  assert.deepEqual(products.map(p => p.giacenza).sort(), [2, 3]);
  const source = products[0];
  await f.create({ nome: 'Polo - Tg. XL', categoria: 'Vestiario', codice: 'POLO-XL', barcode: 'SHARED' }, {
    group_id: source.gruppo_taglia_id, source_id: source.id, expected: source.expected, initial_stock: 1
  });
  assert.equal((await f.load()).length, 3);
  await assert.rejects(() => f.create({ nome: 'Other', categoria: 'Vestiario' }, { variants: [
    { taglia: 'S', barcode: 'SHARED', giacenza: 0 }
  ] }), /duplicate key/);
  assert.equal((await f.load()).length, 3);
  await f.create({ nome: 'Generated' });
  assert.match((await f.load()).find(p => p.nome === 'Generated').barcode, /^ZG-/);
});

test('a late duplicate variant rolls back the entire set and its initial movements', async t => {
  const f = await fixture(t);
  await f.create({ codice: 'POLO-L' });
  await assert.rejects(() => f.create({ nome: 'Polo', categoria: 'Vestiario', codice: 'POLO' }, { variants: [
    { taglia: 'M', barcode: 'M', giacenza: 4 }, { taglia: 'L', barcode: 'L', giacenza: 5 }
  ] }), /duplicate key/);
  assert.equal((await f.load()).length, 1);
  assert.equal((await f.db.query('SELECT count(*) n FROM movimenti_magazzino')).rows[0].n, 0);
});

test('barcode collision rollback preserves the old metadata, aliases and suppliers', async t => {
  const f = await fixture(t);
  await f.create({ nome: 'First', barcode: 'FIRST', barcodes: ['FIRST-ALIAS'] });
  await f.create({ nome: 'Second', barcode: 'SECOND', barcodes: ['SECOND-ALIAS'] });
  const p = (await f.load()).find(row => row.nome === 'First');
  await assert.rejects(() => f.call('products-save', { id: p.id, expected: p.expected,
    product: baseProduct({ nome: 'Must rollback', barcode: 'FIRST', barcodes: ['SECOND'], suppliers: [
      { fornitore_id: supplier, prezzo_acquisto: 50, codice_fornitore: 'NEW', principale: true }
    ] }) }), /gia usato/);
  const fresh = (await f.load()).find(row => row.id === p.id);
  assert.equal(fresh.nome, 'First'); assert.deepEqual(fresh.barcodes, ['FIRST-ALIAS']); assert.deepEqual(fresh.suppliers, []);
});

test('soft deletion preserves history and refuses active reservations', async t => {
  const f = await fixture(t);
  await f.create({}, { initial_stock: 5 });
  let [p] = await f.load();
  await f.db.query('INSERT INTO impegni_magazzino(prodotto_id,quantita_impegnata,stato) VALUES($1,1,$2)', [p.id, 'attivo']);
  [p] = await f.load();
  assert.equal(p.stock.giacenza_impegnata, 1); assert.equal(p.stock.giacenza_libera, 4);
  await assert.rejects(() => f.call('products-delete', { id: p.id, expected: p.expected }), /impegni attivi/);
  await f.db.query("UPDATE impegni_magazzino SET stato='annullato'");
  await f.call('products-delete', { id: p.id, expected: p.expected });
  assert.deepEqual(await f.load(), []);
  const deleted = (await f.db.query('SELECT stato,deleted_by FROM components WHERE id=$1', [p.id])).rows[0];
  assert.equal(deleted.stato, 'eliminato'); assert.equal(deleted.deleted_by, actor);
  assert.equal((await f.call('products-history', { id: p.id })).movements.length, 1);
});

test('RPC actor grant, first-login, inactive states and authenticated/anon ACL are enforced', async t => {
  const f = await fixture(t);
  for (const statement of ["UPDATE users SET first_login=true", "UPDATE users SET first_login=false,stato='sospeso'",
    "UPDATE users SET stato='attivo'; UPDATE admin_app_access SET enabled=false"]) {
    await f.db.exec(statement);
    await assert.rejects(() => f.create(), /Accesso App amministratori/);
  }
  await f.db.exec('UPDATE admin_app_access SET enabled=true; SET ROLE authenticated');
  await assert.rejects(() => f.db.query('SELECT admin_warehouse_products_action($1,$2,$3)', [actor, 'products-delete', '{}']), /permission denied/);
  await f.db.exec('RESET ROLE; SET ROLE anon');
  await assert.rejects(() => f.db.query('SELECT admin_warehouse_products_action($1,$2,$3)', [actor, 'products-delete', '{}']), /permission denied/);
  await f.db.exec('RESET ROLE');
});

test('invalid finite/integer quantities, duplicated suppliers/barcodes/taglie and malformed input fail before RPC', async t => {
  const f = await fixture(t);
  const bad = [
    baseProduct({ nome: '' }), baseProduct({ prezzo_acquisto: NaN }), baseProduct({ giacenza_minima: -1 }),
    baseProduct({ barcode: 'A', barcodes: ['a'] }), baseProduct({ foto_url: 'file:///secret' }),
    baseProduct({ suppliers: [{ fornitore_id: supplier, prezzo_acquisto: 1, principale: false }] })
  ];
  for (const product of bad) await assert.rejects(() => f.call('products-save', { product }));
  await assert.rejects(() => f.create({}, { initial_stock: 1.5 }), /intere/);
  await f.create();
  const [p] = await f.load();
  for (const quantity of [0, -1, 0.5, Infinity, '2']) await assert.rejects(() => f.call('products-move', {
    id: p.id, expected: p.expected, quantity, type: 'carico'
  }));
  assert.equal(f.calls.length, 1);
});

test('fractional existing physical stock is explicitly rejected instead of silently rounding', async t => {
  const f = await fixture(t);
  await f.create();
  const [p] = await f.load();
  // Representative legacy row created before integer physical enforcement.
  await f.db.exec('ALTER TABLE components DISABLE TRIGGER sync_giacenza');
  await f.db.query('UPDATE components SET giacenza=1.5 WHERE id=$1', [p.id]);
  await f.db.exec('ALTER TABLE components ENABLE TRIGGER sync_giacenza');
  const [fresh] = await f.load();
  await assert.rejects(() => f.call('products-move', { id: fresh.id, expected: fresh.expected, quantity: 1, type: 'carico' }), /frazionaria preesistente/);
  assert.equal((await f.load())[0].giacenza, 1.5);
});

test('inline suppliers reuse the common directory; logo updates and removals detect conflicts', async t => {
  const f = await fixture(t);
  const created = await f.call('products-supplier-create', { supplier: {
    ragione_sociale: 'Nuovo fornitore', partita_iva: '12345', email: 'supplier@example.test', telefono: '0123', citta: 'Torino'
  } });
  assert.equal(created.supplier.ragione_sociale, 'Nuovo fornitore');
  assert.equal((await f.call('products-load')).suppliers.length, 3);
  await f.call('products-supplier-logo', { id: created.supplier.id, expected_logo: '', logo_url: 'https://example.test/logo.jpg' });
  await assert.rejects(() => f.call('products-supplier-logo', { id: created.supplier.id, expected_logo: '', logo_url: '' }), /Logo modificato/);
  await f.call('products-supplier-logo', { id: created.supplier.id, expected_logo: 'https://example.test/logo.jpg', logo_url: '' });
  assert.equal((await f.db.query('SELECT logo_url FROM fornitori WHERE id=$1', [created.supplier.id])).rows[0].logo_url, null);
});

test('history and reservations use paginated reader with product filter and explicit schema errors', async () => {
  const calls = [];
  const context = {
    validId: value => value,
    async readAll(table, columns, ordering, filter) {
      const filters = [];
      filter({ eq(key, value) { filters.push([key, value]); return this; } });
      calls.push({ table, columns, ordering, filters });
      return [{ id: 'real-row' }];
    }
  };
  assert.equal((await productAction({ action: 'products-history', id: id(10) }, {}, context)).movements[0].id, 'real-row');
  assert.equal((await productAction({ action: 'products-reservations', id: id(10) }, {}, context)).reservations[0].id, 'real-row');
  assert.deepEqual(calls[1].filters, [['prodotto_id', id(10)], ['stato', 'attivo']]);
  assert.match(calls[1].columns, /kits:kit_id\(codice_kit\)/);
  await assert.rejects(() => productAction({ action: 'products-load' }, {}, {
    readAll: async () => { throw new Error('schema missing'); }
  }), /schema missing/);
});

test('photo upload validates JPEG bytes, unique path, no overwrite and propagates storage errors', async () => {
  const uploads = [];
  let fail = false;
  const context = {
    invalid(message) { throw new Error(message); }, validId: value => value,
    unwrap({ data, error }) { if (error) throw error; return data; },
    supabaseAdmin: { storage: { from(bucket) {
      assert.equal(bucket, 'product-photos');
      return {
        async upload(path, bytes, options) { uploads.push({ path, bytes, options }); return fail ? { error: new Error('Storage unavailable') } : { data: {} }; },
        getPublicUrl(path) { return { data: { publicUrl: `https://example.test/${path}` } }; }
      };
    } } }
  };
  const invoke = base64 => productAction({ action: 'products-photo-upload', base64 }, { id: actor }, context);
  await assert.rejects(() => invoke(Buffer.from('not image').toString('base64')), /JPEG/);
  const jpeg = Buffer.from([255, 216, 255, 1, 2, 255, 217]).toString('base64');
  assert.match((await invoke(jpeg)).photo_url, /^https:/);
  await invoke(jpeg);
  assert.notEqual(uploads[0].path, uploads[1].path);
  assert.equal(uploads[0].options.upsert, false);
  fail = true;
  await assert.rejects(() => invoke(jpeg), /Storage unavailable/);
});
