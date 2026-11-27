import { randomUUID } from 'node:crypto';

export const KIT_READ_ACTIONS = new Set(['kits-load', 'kits-history', 'kits-missing', 'kits-internal-orders',
  'kits-internal-order', 'kits-product-lookup', 'kits-availability', 'kits-task-options']);
export const KIT_MUTATIONS = new Set(['kits-save', 'kits-add-items', 'kits-update-item', 'kits-remove-item',
  'kits-set-state', 'kits-deliver', 'kits-delete', 'kits-restore', 'kits-create-product', 'kits-create-task']);
export const KIT_TASK_ROLES = ['dipendente', 'tecnico', 'titolare', 'segreteria', 'esterno'];
const QUOTE_STATES = ['accettato', 'inviato', 'bozza'];
const STATES = ['preparazione', 'pronto', 'consegnato', 'annullato', 'eliminato'];
const uuidPattern = /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i;

const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const num = value => Number(value ?? 0) || 0;
const clean = value => String(value ?? '').trim().toLowerCase();

function quantity(value, invalid) {
  const parsed = typeof value === 'string' && /^\d+$/.test(value.trim()) ? Number(value) : value;
  if (!Number.isInteger(parsed) || parsed < 1 || parsed > 100000) invalid('Quantita non valida: usare un numero intero da 1 a 100000.');
  return parsed;
}

function serials(value, invalid) {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value) || value.length > 1000) invalid('Elenco seriali non valido.');
  const result = [];
  for (const raw of value) {
    const item = typeof raw === 'string' ? raw.trim() : '';
    if (!item || item.length > 100) invalid('Ogni seriale deve essere un testo da 1 a 100 caratteri.');
    if (result.some(other => other.toLowerCase() === item.toLowerCase())) invalid(`Seriale ripetuto: ${item}`);
    result.push(item);
  }
  return result;
}

function text(body, key, max, invalid, required = false) {
  const value = body[key];
  if (value !== undefined && value !== null && typeof value !== 'string') invalid(`Campo ${key} non valido.`);
  const trimmed = (value ?? '').trim();
  if (required && !trimmed) invalid(`Campo ${key} obbligatorio.`);
  if (trimmed.length > max) invalid(`Campo ${key}: massimo ${max} caratteri.`);
  return trimmed || null;
}

function stamp(body, invalid) {
  if (typeof body.expected_updated_at !== 'string' || Number.isNaN(Date.parse(body.expected_updated_at))) {
    invalid('Versione kit mancante: aggiornare l\'elenco e riprovare.', 409);
  }
  return body.expected_updated_at;
}

const datePattern = /^\d{4}-\d{2}-\d{2}$/;
const timePattern = /^([01]\d|2[0-3]):[0-5]\d$/;
function date(value, label, invalid) {
  if (typeof value !== 'string' || !datePattern.test(value) || Number.isNaN(Date.parse(`${value}T00:00:00Z`))
    || new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) !== value) invalid(`${label} non valida.`);
  return value;
}

function ids(value, label, max, validId, invalid, required) {
  if (value === undefined || value === null) { if (required) invalid(`Seleziona almeno un ${label}.`); return []; }
  if (!Array.isArray(value) || value.length > max || (required && !value.length)) invalid(`Elenco ${label} non valido.`);
  const result = value.map(item => validId(item));
  if (new Set(result).size !== result.length) invalid(`${label} ripetuto.`);
  return result;
}

function taskPayload(body, data, validId, invalid) {
  data.titolo = text(body, 'titolo', 255, invalid, true);
  data.descrizione = text(body, 'descrizione', 10000, invalid);
  data.categoria = text(body, 'categoria', 100, invalid);
  if (!body.cliente_id) invalid('Seleziona un cliente.');
  data.cliente_id = validId(body.cliente_id);
  data.priorita = body.priorita ?? 'media';
  if (!['bassa', 'media', 'alta'].includes(data.priorita)) invalid('Priorita non valida.');
  data.data_inizio = date(body.data_inizio, 'Data inizio', invalid);
  data.scadenza = date(body.scadenza, 'Scadenza', invalid);
  if (data.scadenza < data.data_inizio) invalid('La scadenza deve seguire la data di inizio.');
  if (!Array.isArray(body.giornate) || !body.giornate.length || body.giornate.length > 367) invalid('La lavorazione deve avere almeno una giornata.');
  const seen = new Set();
  data.giornate = body.giornate.map(day => {
    if (!object(day)) invalid('Giornata non valida.');
    const value = date(day.data, 'Giornata', invalid);
    if (value < data.data_inizio || value > data.scadenza) invalid(`Giornata ${value} fuori dall'intervallo.`);
    if (seen.has(value)) invalid(`Giornata ${value} ripetuta.`);
    seen.add(value);
    const full = day.giornata_intera === true;
    const start = full ? '08:00' : String(day.ora_inizio ?? '').trim(), end = full ? '17:00' : String(day.ora_fine ?? '').trim();
    if ((start || end) && (!timePattern.test(start) || !timePattern.test(end) || end <= start)) {
      invalid(`Orari non validi per il ${value}: ora fine successiva all'ora inizio.`);
    }
    return { data: value, ora_inizio: start, ora_fine: end, giornata_intera: full };
  });
  data.dipendenti = ids(body.dipendenti, 'dipendente', 50, validId, invalid, true);
  data.preventivi = ids(body.preventivi, 'preventivo', 20, validId, invalid, false);
  if (body.parent_task_id) data.parent_task_id = validId(body.parent_task_id);
}

function payload(action, body, validId, invalid) {
  const requestId = typeof body.requestId === 'string' && uuidPattern.test(body.requestId) ? body.requestId : randomUUID();
  const data = { requestId };
  const kit = () => { data.kit_id = validId(body.kit_id); data.expected_updated_at = stamp(body, invalid); };
  if (action === 'kits-save') {
    if (body.kit_id) kit();
    const type = text(body, 'destinatario_tipo', 20, invalid, true);
    if (!['cliente', 'dipendente', 'altro'].includes(type)) invalid('Tipo destinatario non valido.');
    data.destinatario_tipo = type;
    data.nome_kit = text(body, 'nome_kit', 255, invalid, true);
    data.descrizione = text(body, 'descrizione', 5000, invalid);
    if (type === 'cliente') data.cliente_id = validId(body.cliente_id);
    if (type === 'dipendente') data.dipendente_id = validId(body.dipendente_id);
    if (type === 'altro') data.destinatario_altro = text(body, 'destinatario_altro', 255, invalid, true);
  } else if (action === 'kits-add-items' && body.order_id !== undefined) {
    kit();
    data.order_id = validId(body.order_id);
    if (!Array.isArray(body.order_lines) || !body.order_lines.length || body.order_lines.length > 500) invalid('Indicare da 1 a 500 righe dell\'ordine interno.');
    data.order_lines = body.order_lines.map(line => {
      if (!object(line)) invalid('Riga ordine non valida.');
      return { line_id: validId(line.line_id), quantita: quantity(line.quantita, invalid) };
    });
    if (new Set(data.order_lines.map(line => line.line_id)).size !== data.order_lines.length) invalid('Riga ordine ripetuta.');
    data.allow_shortage = body.allow_shortage === true;
  } else if (action === 'kits-add-items') {
    kit();
    if (!Array.isArray(body.items) || !body.items.length || body.items.length > 200) invalid('Indicare da 1 a 200 prodotti da aggiungere.');
    data.items = body.items.map(item => {
      if (!object(item)) invalid('Riga prodotto non valida.');
      return { prodotto_id: validId(item.prodotto_id), quantita: quantity(item.quantita, invalid), seriali: serials(item.seriali, invalid) };
    });
    data.allow_shortage = body.allow_shortage === true;
    data.source = text(body, 'source', 120, invalid);
  } else if (action === 'kits-update-item') {
    kit();
    data.item_id = validId(body.item_id);
    data.quantita = quantity(body.quantita, invalid);
    data.seriali = serials(body.seriali, invalid);
    if (data.seriali.length > data.quantita) invalid('Seriali superiori alla quantita.');
    data.allow_shortage = body.allow_shortage === true;
  } else if (action === 'kits-remove-item') {
    kit();
    data.item_id = validId(body.item_id);
  } else if (action === 'kits-set-state') {
    kit();
    if (!['preparazione', 'pronto'].includes(body.stato)) invalid('Stato non valido.');
    data.stato = body.stato;
    data.picking_verified = body.picking_verified === true;
  } else if (action === 'kits-deliver') {
    kit();
    data.kit_code = text(body, 'kit_code', 200, invalid, true);
    data.delivery_code = text(body, 'delivery_code', 200, invalid, true);
    data.consegnato_da_nome = text(body, 'consegnato_da_nome', 200, invalid);
    data.note = text(body, 'note', 2000, invalid);
    if (body.latitudine !== undefined && body.latitudine !== null) {
      const lat = Number(body.latitudine), lng = Number(body.longitudine);
      if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180) invalid('Coordinate non valide.');
      Object.assign(data, { latitudine: lat, longitudine: lng });
    }
  } else if (action === 'kits-delete') {
    kit();
  } else if (action === 'kits-create-task') {
    kit();
    taskPayload(body, data, validId, invalid);
  } else if (action === 'kits-restore') {
    kit();
  } else if (action === 'kits-create-product') {
    if (body.kit_id) kit();
    data.nome = text(body, 'nome', 255, invalid, true);
    data.categoria = text(body, 'categoria', 100, invalid, true);
    data.barcode = text(body, 'barcode', 100, invalid, true);
    data.codice = text(body, 'codice', 100, invalid);
    data.descrizione = text(body, 'descrizione', 5000, invalid);
    if (body.fornitore_id) data.fornitore_id = validId(body.fornitore_id);
    data.ha_seriale = body.ha_seriale === true;
    if (body.kit_id) {
      data.quantita = quantity(body.quantita ?? 1, invalid);
      data.seriali = serials(body.seriali, invalid);
      if (data.seriali.length > data.quantita) invalid('Seriali superiori alla quantita.');
    }
  }
  return data;
}

const KIT_MESSAGES = {
  'kits-save': 'Kit salvato.', 'kits-add-items': 'Prodotti aggiunti al kit.', 'kits-update-item': 'Componente aggiornato.',
  'kits-remove-item': 'Componente rimosso.', 'kits-set-state': 'Stato kit aggiornato.', 'kits-deliver': 'Kit consegnato.',
  'kits-delete': 'Kit eliminato.', 'kits-restore': 'Kit ripristinato.', 'kits-create-product': 'Prodotto creato.',
  'kits-create-task': 'Lavorazione creata dal kit.'
};

async function mutate(action, body, profile, context) {
  const { supabaseAdmin, unwrap, validId, invalid } = context;
  if (!object(body)) invalid('Dati non validi.');
  const p_data = payload(action, body, validId, invalid);
  const response = await supabaseAdmin.rpc('admin_warehouse_kit', { p_actor: profile.id, p_action: action, p_data });
  const match = /^KT(\d{3})$/.exec(response?.error?.code ?? '');
  if (match) invalid(response.error.message, Number(match[1]));
  const result = unwrap(response) ?? {};
  let message = KIT_MESSAGES[action];
  if (action === 'kits-delete' && result.returned?.length) message = 'Kit eliminato: materiali reintegrati in magazzino.';
  if (action === 'kits-create-task' && result.codice_lavorazione) message = `Lavorazione ${result.codice_lavorazione} creata dal kit.`;
  const warning = action === 'kits-create-task' ? taskNotificationWarning(result.notifiche) : null;
  if (warning) message = `${message} Attenzione: ${warning}`;
  return { ok: true, message, ...result, ...(warning ? { warning } : {}) };
}

// Le notifiche push dei dipendenti sono accodate dai trigger di produzione nella stessa transazione della lavorazione:
// qui si segnala solo, senza ritentare la creazione, chi non riceverà alcuna notifica.
function taskNotificationWarning(info) {
  if (!info || typeof info !== 'object') return null;
  if (info.disponibili === false) return 'notifiche push non disponibili; avvisare i dipendenti manualmente.';
  if (info.attive === false) return 'notifiche push disattivate; avvisare i dipendenti manualmente.';
  const missing = Array.isArray(info.non_notificati) ? info.non_notificati.filter(Boolean) : [];
  return missing.length ? `nessuna notifica push per ${missing.join(', ')} (utente non attivo); avvisare manualmente.` : null;
}

function userName(user) {
  return user ? [user.nome, user.cognome].filter(Boolean).join(' ').trim() || user.email || '' : '';
}

async function availability(body, context) {
  const { readAll, validId, invalid } = context;
  const kitId = body.kit_id ? validId(body.kit_id) : null;
  const requested = new Map();
  if (body.items !== undefined) {
    if (!Array.isArray(body.items) || body.items.length > 200) invalid('Elenco prodotti non valido.');
    for (const item of body.items) {
      if (!object(item)) invalid('Riga prodotto non valida.');
      const id = validId(item.prodotto_id);
      requested.set(id, (requested.get(id) ?? 0) + quantity(item.quantita, invalid));
    }
  }
  const items = kitId ? await readAll('kit_items', 'prodotto_id,quantita', ['id'],
    query => query.eq('kit_id', kitId).is('deleted_at', null)) : [];
  const current = new Map();
  for (const item of items) if (item.prodotto_id) current.set(item.prodotto_id, (current.get(item.prodotto_id) ?? 0) + num(item.quantita));
  const wholeKit = body.items === undefined;
  const ids = [...new Set(wholeKit ? current.keys() : requested.keys())];
  if (!ids.length) return { shortages: [] };
  const [products, commitments] = await Promise.all([
    readAll('components', 'id,nome,codice,quantita_disponibile', ['id'], query => query.in('id', ids)),
    readAll('impegni_magazzino', 'prodotto_id,kit_id,quantita_impegnata', ['id'], query => query.in('prodotto_id', ids).eq('stato', 'attivo'))
  ]);
  const shortages = [];
  for (const product of products) {
    const reserved = commitments.filter(row => row.prodotto_id === product.id && row.kit_id !== kitId)
      .reduce((sum, row) => sum + num(row.quantita_impegnata), 0);
    const free = Math.max(num(product.quantita_disponibile) - reserved, 0);
    const existing = wholeKit ? 0 : current.get(product.id) ?? 0;
    const request = wholeKit ? current.get(product.id) ?? 0 : requested.get(product.id);
    const missing = Math.max(existing + request - free, 0) - Math.max(existing - free, 0);
    if (missing > 0) shortages.push({ prodotto_id: product.id, nome: product.nome, codice: product.codice,
      richiesto: request, disponibile: Math.max(free - existing, 0), mancante: missing });
  }
  if (products.length < ids.length) invalid('Prodotto non trovato. Aggiornare il catalogo.', 404);
  return { shortages };
}

export async function kitAction(body, profile, context) {
  const action = body?.action;
  if (typeof action !== 'string' || !action.startsWith('kits-')) return null;
  const { supabaseAdmin, unwrap, readAll, validId, invalid } = context;
  if (KIT_MUTATIONS.has(action)) return mutate(action, body, profile, context);
  if (!KIT_READ_ACTIONS.has(action)) invalid('Operazione kit non valida.');

  if (action === 'kits-load') {
    const [kits, items, products, barcodes, commitments, clients, users, suppliers] = await Promise.all([
      readAll('kits', '*', ['created_at', 'id']),
      readAll('kit_items', 'id,kit_id,prodotto_id,quantita,quantita_mancante,prodotto_nome,prodotto_codice,prodotto_barcode,seriali,aggiunto_da,aggiunto_il',
        ['aggiunto_il', 'id'], query => query.is('deleted_at', null)),
      readAll('components', 'id,nome,codice,barcode,categoria,descrizione,ha_seriale,um,unita_misura,quantita_disponibile,fornitore_id,fornitore_preferito_id,stato',
        ['nome', 'id'], query => query.is('deleted_at', null)),
      readAll('component_barcodes', 'component_id,barcode', ['id']),
      readAll('impegni_magazzino', 'prodotto_id,kit_id,quantita_impegnata', ['id'], query => query.eq('stato', 'attivo')),
      readAll('clients', 'id,ragione_sociale,nome,cognome,email,telefono,indirizzo,citta', ['ragione_sociale', 'id']),
      readAll('users', 'id,nome,cognome,email,telefono,stato,ruolo', ['cognome', 'nome', 'id']),
      readAll('fornitori', 'id,ragione_sociale,attivo', ['ragione_sociale', 'id'])
    ]);
    const reserved = new Map();
    for (const row of commitments) reserved.set(row.prodotto_id, (reserved.get(row.prodotto_id) ?? 0) + num(row.quantita_impegnata));
    const aliases = new Map();
    for (const row of barcodes) aliases.set(row.component_id, [...(aliases.get(row.component_id) ?? []), row.barcode]);
    const clientById = new Map(clients.map(row => [row.id, row]));
    const userById = new Map(users.map(row => [row.id, row]));
    const itemsByKit = new Map();
    for (const item of items) itemsByKit.set(item.kit_id, [...(itemsByKit.get(item.kit_id) ?? []), item]);
    const clientName = row => row ? row.ragione_sociale || [row.nome, row.cognome].filter(Boolean).join(' ') : '';
    const rows = kits.reverse().map(kit => {
      const kitItems = itemsByKit.get(kit.id) ?? [];
      return {
        ...kit,
        destinatario_nome: kit.destinatario_tipo === 'cliente' ? clientName(clientById.get(kit.cliente_id)) :
          kit.destinatario_tipo === 'dipendente' ? userName(userById.get(kit.dipendente_id)) : kit.destinatario_altro ?? '',
        creato_da_nome: userName(userById.get(kit.created_by)),
        consegnato_da_nome_completo: kit.consegnato_da_nome || userName(userById.get(kit.consegnato_da_user)),
        numero_componenti: kitItems.length,
        quantita_totale: kitItems.reduce((sum, item) => sum + num(item.quantita), 0),
        quantita_mancante: kitItems.reduce((sum, item) => sum + num(item.quantita_mancante), 0),
        items: kitItems
      };
    });
    const stats = Object.fromEntries(STATES.map(state => [state, rows.filter(kit => kit.stato === state).length]));
    stats.totale = rows.filter(kit => kit.stato !== 'eliminato').length;
    stats.con_mancanti = rows.filter(kit => kit.stato !== 'eliminato' && kit.quantita_mancante > 0).length;
    return {
      kits: rows,
      products: products.filter(row => (row.stato ?? 'attivo') === 'attivo').map(row => ({
        ...row, impegnata: reserved.get(row.id) ?? 0,
        libera: num(row.quantita_disponibile) - (reserved.get(row.id) ?? 0), alias: aliases.get(row.id) ?? []
      })),
      clients: clients.map(row => ({ ...row, nome_visualizzato: clientName(row) })),
      employees: users.filter(row => (row.stato ?? 'attivo') === 'attivo').map(row => ({ ...row, nome_completo: userName(row) })),
      suppliers: suppliers.filter(row => row.attivo !== false),
      categories: [...new Set(products.map(row => row.categoria).filter(Boolean))].sort((a, b) => a.localeCompare(b, 'it')),
      stats,
      read_actions: [...KIT_READ_ACTIONS]
    };
  }

  if (action === 'kits-availability') return availability(body, context);

  if (action === 'kits-product-lookup') {
    const code = typeof body.code === 'string' ? body.code.trim() : '';
    if (!code || code.length > 200) invalid('Codice non valido.');
    const columns = 'id,nome,codice,barcode,categoria,ha_seriale,um,quantita_disponibile,stato';
    const exact = unwrap(await supabaseAdmin.from('components').select(columns).is('deleted_at', null)
      .or(`barcode.eq.${JSON.stringify(code)},codice.eq.${JSON.stringify(code)}`).limit(5));
    if (exact?.length) return { code, matches: exact, exact: true };
    const alias = unwrap(await supabaseAdmin.from('component_barcodes').select('component_id').eq('barcode', code).limit(5));
    if (alias?.length) {
      const matches = unwrap(await supabaseAdmin.from('components').select(columns).is('deleted_at', null)
        .in('id', alias.map(row => row.component_id)));
      if (matches?.length) return { code, matches, exact: true };
    }
    const pattern = `%${code.replace(/[%_\\]/g, char => `\\${char}`)}%`;
    const matches = unwrap(await supabaseAdmin.from('components').select(columns).is('deleted_at', null)
      .ilike('nome', pattern).order('nome').limit(20));
    return { code, matches: matches ?? [], exact: false };
  }

  if (action === 'kits-internal-orders') {
    const orders = await readAll('ordini_interni', 'id,numero,codice_ordine,oggetto,stato,data_ordine,cliente_id,cliente_nome_cache,fornitore_nome',
      ['data_ordine', 'id']);
    return { orders: orders.reverse().filter(order => order.stato !== 'annullato') };
  }

  const id = validId(action === 'kits-internal-order' ? body.order_id : body.kit_id);
  if (action === 'kits-internal-order') {
    const order = unwrap(await supabaseAdmin.from('ordini_interni').select('*').eq('id', id).maybeSingle());
    if (!order) invalid('Ordine interno non trovato.', 404);
    const lines = await readAll('ordini_interni_items', 'id,prodotto_id,codice,descrizione,um,quantita,cliente_id,cliente_nome_cache,posizione',
      ['posizione', 'id'], query => query.eq('ordine_id', id));
    const codes = [...new Set(lines.filter(line => !line.prodotto_id && line.codice).map(line => line.codice))];
    const ids = [...new Set(lines.map(line => line.prodotto_id).filter(Boolean))];
    const [byCode, byId] = await Promise.all([
      codes.length ? readAll('components', 'id,nome,codice,barcode,ha_seriale', ['id'], query => query.in('codice', codes).is('deleted_at', null)) : [],
      ids.length ? readAll('components', 'id,nome,codice,barcode,ha_seriale', ['id'], query => query.in('id', ids)) : []
    ]);
    const products = new Map([...byId, ...byCode].map(row => [row.id, row]));
    const codeMap = new Map(byCode.map(row => [clean(row.codice), row]));
    const groups = new Map();
    for (const line of lines) {
      const product = line.prodotto_id ? products.get(line.prodotto_id) : codeMap.get(clean(line.codice));
      const key = line.cliente_id || line.cliente_nome_cache || order.cliente_id || 'generale';
      const name = line.cliente_nome_cache || order.cliente_nome_cache || 'Senza cliente';
      if (!groups.has(key)) groups.set(key, { key, cliente_id: line.cliente_id || order.cliente_id || null, cliente_nome: name, lines: [] });
      groups.get(key).lines.push({ ...line, prodotto_id: product?.id ?? null, prodotto: product ?? null,
        quantita: num(line.quantita), frazionaria: !Number.isInteger(num(line.quantita)) });
    }
    return { order, groups: [...groups.values()] };
  }

  const kit = unwrap(await supabaseAdmin.from('kits').select('id,codice_kit,nome_kit,cliente_id,stato').eq('id', id).maybeSingle());
  if (!kit) invalid('Kit non trovato.', 404);
  if (action === 'kits-task-options') {
    const clientId = body.cliente_id ? validId(body.cliente_id) : kit.cliente_id;
    const [users, linked, quotes, parents] = await Promise.all([
      readAll('users', 'id,nome,cognome,email,ruolo,stato', ['nome', 'id'], query => query.in('ruolo', KIT_TASK_ROLES)),
      readAll('tasks', 'id,codice_lavorazione,titolo,stato,scadenza,client_id', ['created_at', 'id'], query => query.eq('kit_id', id)),
      clientId ? readAll('preventivi', 'id,numero,oggetto,stato,totale,data_emissione', ['data_emissione', 'id'],
        query => query.eq('cliente_id', clientId).in('stato', QUOTE_STATES)) : [],
      clientId ? unwrap(await supabaseAdmin.from('tasks').select('id,codice_lavorazione,titolo,stato,scadenza')
        .eq('client_id', clientId).is('parent_task_id', null).not('stato', 'in', '(completato,annullato)')
        .order('updated_at', { ascending: false }).limit(40)) : []
    ]);
    return {
      kit, cliente_id: clientId ?? null,
      employees: users.map(row => ({ ...row, nome_completo: userName(row) })),
      quotes: quotes.reverse(), parents: parents ?? [], linked_tasks: linked.reverse()
    };
  }
  if (action === 'kits-history') {
    const [audit, commitments, movements] = await Promise.all([
      readAll('kit_audit', 'id,created_at,user_name,operation,description,component_name,quantity,old_value,new_value', ['created_at', 'id'],
        query => query.eq('kit_id', id)),
      readAll('impegni_magazzino', 'id,prodotto_id,quantita_impegnata,stato,note,created_at,completed_at', ['created_at', 'id'],
        query => query.eq('kit_id', id)),
      readAll('movimenti_magazzino', 'id,prodotto_id,codice,descrizione,tipo_movimento,quantita,causale,data_movimento', ['data_movimento', 'id'],
        query => query.ilike('causale', `%${kit.codice_kit}%`))
    ]);
    return { kit, audit: audit.reverse(), commitments: commitments.reverse(), movements: movements.reverse() };
  }
  // kits-missing
  const [items, orders] = await Promise.all([
    readAll('kit_items', 'id,prodotto_id,prodotto_nome,prodotto_codice,quantita,quantita_mancante', ['aggiunto_il', 'id'],
      query => query.eq('kit_id', id).is('deleted_at', null).gt('quantita_mancante', 0)),
    readAll('ordini_fornitore', 'id,numero,codice_ordine,fornitore_nome,stato,data_ordine,totale_ordine,oggetto', ['data_ordine', 'id'],
      query => query.or(`oggetto.ilike.%${kit.codice_kit}%,descrizione.ilike.%${kit.codice_kit}%`))
  ]);
  const productIds = new Set(items.map(item => item.prodotto_id).filter(Boolean));
  const orderLines = orders.length ? await readAll('ordini_fornitore_items', 'id,ordine_id,prodotto_id,descrizione,quantita_ordinata,quantita_ricevuta,stato',
    ['id'], query => query.in('ordine_id', orders.map(order => order.id))) : [];
  return { kit, items, orders: orders.reverse().map(order => ({ ...order,
    lines: orderLines.filter(line => line.ordine_id === order.id && productIds.has(line.prodotto_id)) })) };
}
