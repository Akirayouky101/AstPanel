import { randomUUID } from 'node:crypto';

// The host authenticates and checks the administrator-app grant before dispatch.
// All database writes go through the service-role-only, actor-checked transaction.
export async function productAction(body, profile, context) {
  const { action } = body;
  if (typeof action !== 'string' || !action.startsWith('products-')) return null;
  const { supabaseAdmin, unwrap, readAll, validId, invalid } = context;
  const text = (value, label, max = 500, required = false) => {
    if (value == null && !required) return '';
    if (typeof value !== 'string' || value.length > max || (required && !value.trim())) invalid(`${label} non valido.`);
    return value.trim();
  };
  const number = (value, label, integer = false, signed = false) => {
    if (typeof value !== 'number' || !Number.isFinite(value) || Math.abs(value) > 99999999
      || (!signed && value < 0) || (integer && !Number.isSafeInteger(value))) invalid(`${label} non valido${integer ? ': utilizzare quantità intere' : ''}.`);
    return value;
  };
  const array = (value, label, max = 200) => {
    if (!Array.isArray(value) || value.length > max) invalid(`${label} non valido.`);
    return value;
  };
  const object = (value, label) => {
    if (!value || typeof value !== 'object' || Array.isArray(value)) invalid(`${label} non valido.`);
    return value;
  };
  const expected = value => {
    object(value, 'Versione prodotto');
    object(value.component, 'Versione prodotto');
    array(value.barcodes, 'Versione barcode');
    array(value.suppliers, 'Versione fornitori');
    return value;
  };
  const rpc = async payload => {
    const result = unwrap(await supabaseAdmin.rpc('admin_warehouse_products_action', {
      p_actor: validId(profile.id), p_action: action, p_body: payload
    }));
    if (!result || typeof result !== 'object' || Array.isArray(result)) throw new Error('Risposta transazione prodotti non valida.');
    return result;
  };
  const photoUpload = async (value, bucket = 'product-photos') => {
    const encoded = text(value, 'Foto', 5_600_000, true);
    if (!/^[A-Za-z0-9+/]+={0,2}$/.test(encoded) || encoded.length % 4 !== 0) invalid('Foto base64 non valida.');
    const bytes = Buffer.from(encoded, 'base64');
    if (bytes.length > 4 * 1024 * 1024 || bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff) invalid('Caricare una foto JPEG, massimo 4 MB.');
    const path = `admin/${validId(profile.id)}/${randomUUID()}.jpg`;
    unwrap(await supabaseAdmin.storage.from(bucket).upload(path, bytes, { contentType: 'image/jpeg', upsert: false }));
    const { data } = supabaseAdmin.storage.from(bucket).getPublicUrl(path);
    if (!data?.publicUrl) throw new Error('URL foto non disponibile.');
    return data.publicUrl;
  };
  const httpsUrl = (value, label) => {
    const url = text(value, label, 2048);
    if (url) {
      let parsed;
      try { parsed = new URL(url); } catch { invalid(`${label} non valido.`); }
      if (parsed.protocol !== 'https:' || parsed.username || parsed.password) invalid(`${label}: usare un URL HTTPS.`);
    }
    return url;
  };
  if (action === 'products-load') {
    const [components, stocks, barcodes, links, suppliers] = await Promise.all([
      readAll('components', '*', ['nome', 'id'], query => query.eq('stato', 'attivo')),
      readAll('v_giacenze_complete', '*', ['id']),
      readAll('component_barcodes', 'component_id,barcode', ['component_id', 'barcode']),
      readAll('component_fornitori',
        'component_id,fornitore_id,prezzo_acquisto,codice_fornitore,principale,attivo',
        ['component_id', 'fornitore_id'], query => query.eq('attivo', true)),
      readAll('fornitori', 'id,ragione_sociale,codice_fornitore,logo_url,attivo', ['ragione_sociale', 'id'])
    ]);
    const stockById = new Map(stocks.map(row => [row.id, row]));
    const aliasesById = new Map(), linksById = new Map();
    for (const row of barcodes) aliasesById.set(row.component_id, [...(aliasesById.get(row.component_id) || []), row.barcode]);
    for (const row of links) {
      const { component_id, attivo, ...link } = row;
      linksById.set(component_id, [...(linksById.get(component_id) || []), link]);
    }
    return {
      products: components.map(component => {
        const stock = stockById.get(component.id);
        if (!stock) throw new Error(`Giacenze non disponibili per ${component.nome || component.id}.`);
        const aliases = aliasesById.get(component.id) || [], suppliers = linksById.get(component.id) || [];
        return { ...component, stock, barcodes: aliases, suppliers,
          expected: { component, barcodes: aliases, suppliers } };
      }),
      suppliers
    };
  }
  if (action === 'products-history') {
    const id = validId(body.id);
    return { movements: await readAll('v_movimenti_dettagliato', '*', ['data_movimento', 'id'], query => query.eq('prodotto_id', id)) };
  }
  if (action === 'products-reservations') {
    const id = validId(body.id);
    return { reservations: await readAll('impegni_magazzino',
      '*,preventivi:preventivo_id(numero,cliente_nome),tasks:lavorazione_id(titolo),kits:kit_id(codice_kit)',
      ['created_at', 'id'], query => query.eq('prodotto_id', id).eq('stato', 'attivo')) };
  }
  if (action === 'products-photo-upload') {
    return { photo_url: await photoUpload(body.base64) };
  }
  if (action === 'products-supplier-create') {
    const input = object(body.supplier, 'Fornitore');
    const supplier = {
      ragione_sociale: text(input.ragione_sociale, 'Ragione sociale', 500, true),
      partita_iva: text(input.partita_iva, 'Partita IVA', 32), telefono: text(input.telefono, 'Telefono', 100),
      email: text(input.email, 'Email', 320), citta: text(input.citta, 'Città', 200),
      logo_url: httpsUrl(input.logo_url, 'URL logo')
    };
    if (supplier.email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(supplier.email)) invalid('Email fornitore non valida.');
    return rpc({ supplier });
  }
  if (action === 'products-supplier-logo') {
    const id = validId(body.id), expectedLogo = text(body.expected_logo, 'Versione logo', 2048);
    const logo = body.base64 ? await photoUpload(body.base64, 'loghi-fornitori') : httpsUrl(body.logo_url, 'URL logo');
    return rpc({ id, expected_logo: expectedLogo, logo_url: logo });
  }
  if (action === 'products-save') {
    const input = object(body.product, 'Prodotto');
    const suppliers = array(input.suppliers, 'Fornitori', 100).map(row => {
      object(row, 'Fornitore');
      if (typeof row.principale !== 'boolean') invalid('Fornitore principale non valido.');
      return { fornitore_id: validId(row.fornitore_id), prezzo_acquisto: number(row.prezzo_acquisto, 'Prezzo'),
        codice_fornitore: text(row.codice_fornitore, 'Codice fornitore', 200), principale: row.principale };
    });
    if (new Set(suppliers.map(row => row.fornitore_id)).size !== suppliers.length
      || (suppliers.length && suppliers.filter(row => row.principale).length !== 1)) invalid('Scegliere un solo fornitore principale, senza duplicati.');
    const barcode = text(input.barcode, 'Barcode', 200);
    const barcodes = array(input.barcodes, 'Barcode secondari').map(value => text(value, 'Barcode secondario', 200, true));
    if (new Set([barcode, ...barcodes].filter(Boolean).map(value => value.toLowerCase())).size !== [barcode, ...barcodes].filter(Boolean).length) invalid('Barcode duplicati nel prodotto.');
    const photo = httpsUrl(input.foto_url, 'URL foto');
    if (typeof input.ha_seriale !== 'boolean') invalid('Indicazione seriale non valida.');
    const product = {
      nome: text(input.nome, 'Nome', 500, true), descrizione: text(input.descrizione, 'Descrizione', 10000),
      categoria: text(input.categoria, 'Categoria', 100, true), codice: text(input.codice, 'Codice', 200),
      barcode, barcodes, um: text(input.um, 'Unità di misura', 20, true),
      giacenza_minima: number(input.giacenza_minima, 'Scorta minima'), ha_seriale: input.ha_seriale,
      prezzo_acquisto: number(input.prezzo_acquisto, 'Prezzo acquisto'), foto_url: photo, suppliers
    };
    const id = body.id ? validId(body.id) : null;
    const variants = body.variants == null ? [] : array(body.variants, 'Taglie', 100).map(row => ({
      taglia: text(row.taglia, 'Taglia', 50, true), barcode: text(row.barcode, 'Barcode taglia', 200),
      giacenza: number(row.giacenza, 'Giacenza taglia', true, true)
    }));
    if (variants.length && (id || product.categoria !== 'Vestiario')) invalid('Le taglie multiple richiedono un nuovo articolo Vestiario.');
    if (variants.length && barcodes.length) invalid('Associare i barcode secondari alle singole taglie dopo la creazione.');
    if (new Set(variants.map(row => row.taglia.toUpperCase())).size !== variants.length) invalid('Taglie duplicate.');
    if (!id && product.categoria === 'Vestiario' && !variants.length && !body.group_id) invalid('Inserire almeno una taglia.');
    const groupId = body.group_id ? validId(body.group_id) : null;
    return rpc({ id, product, variants, group_id: groupId,
      source_id: groupId ? validId(body.source_id) : null,
      expected: id ? expected(body.expected) : groupId ? expected(body.expected) : null,
      initial_stock: id ? 0 : number(body.initial_stock ?? 0, 'Giacenza iniziale', true, true) });
  }
  if (action === 'products-delete') return rpc({ id: validId(body.id), expected: expected(body.expected) });
  if (action === 'products-move' || action === 'products-bulk-load') {
    const rows = action === 'products-move' ? [body] : array(body.items, 'Carico multiplo', 500);
    if (!rows.length) invalid('Nessun prodotto da caricare.');
    const items = rows.map(row => {
      object(row, 'Movimento');
      const quantity = number(row.quantity, 'Quantità', true);
      if (quantity === 0) invalid('La quantità deve essere maggiore di zero.');
      const type = action === 'products-bulk-load' ? 'carico' : row.type;
      if (!['carico', 'scarico'].includes(type)) invalid('Tipo movimento non valido.');
      return { id: validId(row.id), quantity, type, expected: expected(row.expected),
        reason: text(row.reason, 'Causale', 2000) || (action === 'products-bulk-load' ? 'Carico Multiplo' : `${type === 'carico' ? 'Carico' : 'Scarico'} manuale`) };
    });
    if (new Set(items.map(row => row.id)).size !== items.length) invalid('Unire le quantità dello stesso prodotto prima del carico.');
    return rpc({ items });
  }
  invalid('Azione prodotti non riconosciuta.');
}
