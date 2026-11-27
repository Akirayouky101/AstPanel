import { randomUUID } from 'node:crypto';

const ORDER_STATES = new Set(['da_ordinare', 'ordinato', 'in_arrivo', 'parzialmente_ricevuto', 'ricevuto', 'annullato']);
const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const escape = value => String(value ?? '').replace(/[&<>"']/g, char => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
}[char]));
const withSupplierName = order => ({ ...order, fornitore_nome: order.fornitore?.ragione_sociale || order.fornitore_nome });

export async function orderAction(body, profile, context) {
  const { supabaseAdmin, unwrap, readAll, validId, invalid, authorization,
    fetcher = fetch, supabaseUrl, publicKey } = context;
  const action = body.action;
  if (!action?.startsWith('orders-')) return null;
  if (action === 'orders-load') {
    const [orders, suppliers, products, offers, barcodes] = await Promise.all([
      readAll('ordini_fornitore', '*,fornitore:fornitori(ragione_sociale)', ['data_ordine', 'id']),
      readAll('fornitori', 'id,ragione_sociale,email,referente_email,email_ufficio,referente_commerciale,telefono,giorni_consegna,attivo', ['ragione_sociale', 'id']),
      readAll('components', 'id,nome,codice,descrizione,um,unita_misura,fornitore_id,prezzo_acquisto,giacenza,barcode,ha_seriale,stato', ['nome', 'id']),
      readAll('component_fornitori', 'component_id,fornitore_id,prezzo_acquisto,codice_fornitore,attivo,principale', ['id'],
        query => query.eq('attivo', true)),
      readAll('component_barcodes', 'component_id,barcode', ['id'])
    ]);
    return { orders: orders.reverse().map(withSupplierName), suppliers, products, offers, barcodes };
  }
  const id = body.id ? validId(body.id) : null;
  if (action === 'orders-detail') {
    if (!id) invalid('Selezionare un ordine.');
    const record = unwrap(await supabaseAdmin.from('ordini_fornitore').select('*,fornitore:fornitori(ragione_sociale)').eq('id', id).maybeSingle());
    if (!record) invalid('Ordine non trovato.', 404);
    const [items, emails, deliveryRequests] = await Promise.all([
      readAll('ordini_fornitore_items', '*', ['created_at', 'id'], query => query.eq('ordine_id', id)),
      readAll('ordini_email_log', '*', ['inviato_il', 'id'], query => query.eq('ordine_id', id)),
      readAll('admin_warehouse_email_requests', 'id,status,created_at,actor_id', ['created_at', 'id'], query => query.eq('ordine_id', id))
    ]);
    return { record: withSupplierName(record), items, emails: emails.reverse(), deliveryRequests: deliveryRequests.reverse() };
  }
  if (action === 'orders-email') {
    if (!id) invalid('Selezionare un ordine.');
    const requestId = validId(body.requestId);
    const recipients = body.recipients;
    const cc = body.cc ?? [];
    if (!Array.isArray(recipients) || !recipients.length || recipients.length > 10 ||
        !Array.isArray(cc) || cc.length > 20 || [...recipients, ...cc].some(value =>
          typeof value !== 'string' || value.length > 254 || !emailPattern.test(value))) invalid('Destinatari email non validi.');
    const record = unwrap(await supabaseAdmin.from('ordini_fornitore').select('*').eq('id', id).maybeSingle());
    if (!record) invalid('Ordine non trovato.', 404);
    if (record.stato === 'annullato') invalid('Non inviare un ordine annullato.', 409);
    if (!body.expectedUpdatedAt || body.expectedUpdatedAt !== record.updated_at) invalid('Ordine modificato. Ricaricare prima di inviarlo.', 409);
    const supplier = unwrap(await supabaseAdmin.from('fornitori').select('*').eq('id', record.fornitore_id).maybeSingle());
    if (!supplier) invalid('Fornitore non trovato.', 404);
    const items = await readAll('ordini_fornitore_items', '*,product:components(nome)', ['created_at', 'id'],
      query => query.eq('ordine_id', id));
    if (!items.length) invalid('Ordine senza articoli.');
    const existing = unwrap(await supabaseAdmin.from('admin_warehouse_email_requests')
      .select('id,status').eq('id', requestId).maybeSingle());
    if (existing) invalid(existing.status === 'sent' ? 'Email gia inviata. Consulta il registro.' :
      'Invio gia richiesto: esito da verificare prima di inviare nuovamente.', 409);
    unwrap(await supabaseAdmin.rpc('admin_warehouse_order', { p_actor: profile.id, p_action: 'email-prepare',
      p_data: { id, requestId, expectedUpdatedAt: record.updated_at } }));
    const payload = {
      to: recipients[0], cc: [...new Set([...recipients.slice(1), ...cc])],
      toName: escape(supplier.referente_commerciale || supplier.ragione_sociale),
      fornitoreNome: escape(supplier.ragione_sociale), numeroOrdine: escape(record.numero),
      oggetto: escape(record.oggetto), dataOrdine: record.data_ordine, dataConsegna: record.data_consegna_prevista,
      destinazioni: (record.destinazioni || []).map(dest => ({
        id: dest.id, nome: escape(dest.nome), indirizzo: escape(dest.indirizzo)
      })),
      prodotti: items.map(item => ({ codice: escape(item.codice),
        descrizione: escape(item.product?.nome || item.descrizione), quantita: item.quantita_ordinata,
        um: escape(item.um || 'pz'), destinazione_id: item.destinazione_id })), note: escape(record.note_interne)
    };
    try {
      const response = await fetcher(`${supabaseUrl}/functions/v1/dynamic-responder`, {
        method: 'POST', headers: { Authorization: authorization, apikey: publicKey, 'Content-Type': 'application/json' },
        body: JSON.stringify(payload), signal: AbortSignal.timeout(60_000), redirect: 'error'
      });
      if (!response.ok) throw new Error(`Servizio email HTTP ${response.status}`);
      const delivery = await response.json();
      if (delivery?.success !== true || typeof delivery.id !== 'string' || !delivery.id) throw new Error('Risposta del servizio email priva di conferma invio');
      unwrap(await supabaseAdmin.rpc('admin_warehouse_order', { p_actor: profile.id, p_action: 'email-complete',
        p_data: { id, requestId, recipients, cc: payload.cc,
          actorName: `${profile.nome} ${profile.cognome}`.trim() } }));
      return { message: 'Email inviata e registrata.' };
    } catch (error) {
      if (error.code === '42501') throw error;
      throw Object.assign(new Error(`Invio email non confermato: ${error.message}. Verifica il registro e il destinatario prima di riprovare.`), { status: 502 });
    }
  }
  if (!['orders-save', 'orders-receive', 'orders-delete', 'orders-substitute'].includes(action)) invalid('Operazione ordine non valida.');
  if (action !== 'orders-save' && !id) invalid('Selezionare un ordine.');
  if (action === 'orders-save') {
    const record = body.record;
    if (!record || typeof record !== 'object' || Array.isArray(record)) invalid('Dati ordine obbligatori.');
    validId(record.fornitore_id);
    if (typeof record.oggetto !== 'string' || !record.oggetto.trim() || record.oggetto.length > 500) invalid('Oggetto ordine obbligatorio (massimo 500 caratteri).');
    if (!ORDER_STATES.has(record.stato)) invalid('Stato ordine non valido.');
    for (const field of ['data_ordine', 'data_consegna_prevista']) {
      const value = record[field];
      if (!value && field === 'data_consegna_prevista') continue;
      if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value) ||
          Number.isNaN(Date.parse(value)) || new Date(value).toISOString().slice(0, 10) !== value) invalid('Data ordine o consegna non valida.');
    }
    if (record.destinazioni != null && (!Array.isArray(record.destinazioni) || record.destinazioni.length > 100 ||
        record.destinazioni.some(dest => !dest || typeof dest.id !== 'string' || !dest.id ||
          typeof dest.nome !== 'string' || !dest.nome.trim() || dest.nome.length > 500 ||
          (dest.indirizzo != null && (typeof dest.indirizzo !== 'string' || dest.indirizzo.length > 2000))) ||
        new Set(record.destinazioni.map(dest => dest.id)).size !== record.destinazioni.length)) invalid('Destinazioni non valide.');
    if (!Array.isArray(body.items) || !body.items.length || body.items.length > 500) invalid('Inserire da 1 a 500 articoli.');
    for (const item of body.items) {
      if (item.id) validId(item.id);
      if (item.prodotto_id) validId(item.prodotto_id);
      if (typeof item.descrizione !== 'string' || !item.descrizione.trim() || item.descrizione.length > 10000) invalid('Descrizione articolo obbligatoria.');
      if (!Number.isSafeInteger(item.quantita_ordinata) || item.quantita_ordinata <= 0 || item.quantita_ordinata > 99999999 ||
          !Number.isFinite(item.prezzo_acquisto) || item.prezzo_acquisto < 0 || item.prezzo_acquisto > 99999999.99) invalid('Quantita intera positiva e prezzo non negativo obbligatori.');
      if (Math.abs(item.prezzo_acquisto * 100 - Math.round(item.prezzo_acquisto * 100)) > 0.00001) invalid('Il prezzo di acquisto ammette al massimo due decimali.');
    }
    if (body.items.reduce((total, item) => total + Math.round(item.quantita_ordinata * item.prezzo_acquisto * 100), 0) > 9999999999) invalid('Il totale supera il limite contabile di 99.999.999,99 EUR.');
  }
  if (action === 'orders-receive') {
    if (!Array.isArray(body.items) || !body.items.length || body.items.length > 500) invalid('Articoli da ricevere obbligatori.');
    const ids = new Set();
    for (const item of body.items) {
      validId(item.id);
      if (ids.has(item.id)) invalid('Articolo ripetuto nella ricezione.');
      ids.add(item.id);
      if (!Number.isSafeInteger(item.quantity) || item.quantity < 0) invalid('Quantita ricevuta intera non negativa obbligatoria.');
      if (!Array.isArray(item.serials) || item.serials.some(serial => typeof serial !== 'string' || !serial.trim() || serial.length > 200) ||
          new Set(item.serials).size !== item.serials.length) invalid('Seriali non validi o duplicati.');
    }
  }
  if (action === 'orders-substitute') {
    validId(body.itemId); validId(body.productId);
  }
  if (action === 'orders-delete' && typeof body.reverseStock !== 'boolean') invalid('Specificare se stornare il magazzino.');
  const data = { ...body, id, operationId: body.operationId ? validId(body.operationId) : randomUUID() };
  const result = unwrap(await supabaseAdmin.rpc('admin_warehouse_order', {
    p_actor: profile.id, p_action: action.slice(7), p_data: data
  }));
  if (!result || typeof result.id !== 'string' || typeof result.message !== 'string' || !result.message) invalid("Risposta ordine priva di conferma. Verificare l'ordine prima di riprovare.", 502);
  return result;
}
