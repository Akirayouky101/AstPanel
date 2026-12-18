import { createClient } from '@supabase/supabase-js';
import { createHash, randomUUID } from 'node:crypto';
import '../attendance-utils.js';
import { orderAction } from './admin-warehouse-orders.js';
import { productAction } from './admin-warehouse-products.js';
import { kitAction } from './admin-warehouse-kits.js';
import {
  authenticate, changeOwnPassword, createUser, deleteUser,
  getProfile, sendError, supabaseAdmin, unwrap, updateUser
} from './admin-users.js';

const SUPABASE_URL = process.env.SUPABASE_URL || 'https://hrqhckksrunniqnzqogk.supabase.co';
const PUBLIC_KEY = process.env.SUPABASE_PUBLISHABLE_KEY || 'sb_publishable_5ELJc_IthD1LTrZ9P9v1NA_CpA5G-4j';
const USER_COLUMNS = 'id,nome,cognome,email,telefono,ruolo,stato,created_at,updated_at,first_login,auth_id';

function userClient(request) {
  return createClient(SUPABASE_URL, PUBLIC_KEY, {
    global: { headers: { Authorization: request.headers.authorization } },
    auth: { persistSession: false, autoRefreshToken: false }
  });
}

export async function requireAppAccess(request) {
  const authUser = await authenticate(request);
  const profile = await getProfile(authUser.id);
  if (!profile || String(profile.stato).toLowerCase() !== 'attivo') {
    throw Object.assign(new Error('Accesso riservato agli utenti attivi abilitati.'), {
      status: 403, code: 'ADMIN_APP_ACCESS_DENIED'
    });
  }
  const grant = unwrap(await supabaseAdmin.from('admin_app_access')
    .select('enabled').eq('user_id', profile.id).maybeSingle());
  if (grant?.enabled !== true) {
    throw Object.assign(new Error('App amministratori non abilitata. Richiedere l’abilitazione dal pannello web.'), {
      status: 403, code: 'ADMIN_APP_ACCESS_DENIED'
    });
  }
  return { authUser, profile };
}

async function listUsers() {
  const users = await readAll('users', USER_COLUMNS, ['nome', 'cognome', 'id']);
  const grants = await readAll('admin_app_access', 'user_id,enabled', ['user_id']);
  const enabled = new Set(grants.filter(grant => grant.enabled).map(grant => grant.user_id));
  return users.map(user => ({ ...user, first_login: user.first_login === true, admin_app_enabled: enabled.has(user.id) }));
}

const reservationColumns = `id,prodotto_id,quantita_impegnata,tipo_impegno,
  preventivo_id,lavorazione_id,kit_id,note,stato,created_at,completed_at,
  components:prodotto_id(id,codice,nome,unita_misura),
  preventivi:preventivo_id(numero,cliente_nome),
  tasks:lavorazione_id(id,titolo),kits:kit_id(codice_kit)`;

export async function reservationAction(body) {
  if (body.action === 'reservations-list') {
    const records = await readAll('impegni_magazzino', reservationColumns, ['created_at', 'id']);
    return { records: records.reverse() };
  }
  if (body.action !== 'reservations-release') return null;
  const id = validId(body.id);
  const response = await supabaseAdmin.rpc('release_warehouse_reservation', { p_id: id });
  const match = /^KT(\d{3})$/.exec(response?.error?.code ?? '');
  if (match) invalid(response.error.message, Number(match[1]));
  if (['40001', '40P01'].includes(response?.error?.code)) {
    invalid('Operazione concorrente annullata senza modifiche. Aggiorna l’elenco e riprova.', 409);
  }
  const record = unwrap(response);
  if (!record || typeof record.id !== 'string' || record.id.toLowerCase() !== id.toLowerCase() || record.stato !== 'annullato') {
    throw new Error('Risposta inattesa dal database durante il rilascio dell’impegno.');
  }
  return { record };
}

export async function requestsAction(body) {
  if (body.action === 'requests-load') {
    const [requests, users] = await Promise.all([
      readAll('requests', '*', ['created_at', 'id']),
      readAll('users', 'id,nome,cognome,email', ['id'])
    ]);
    return { requests: requests.reverse(), users };
  }
  if (body.action !== 'requests-decide') return null;
  const id = validId(body.id);
  if (!['approvata', 'rifiutata'].includes(body.decision) ||
      !['pendente', 'pending', 'in_attesa'].includes(body.expected_state) ||
      (body.expected_updated_at !== null && (typeof body.expected_updated_at !== 'string' ||
        !Number.isFinite(Date.parse(body.expected_updated_at)))) ||
      typeof body.note !== 'string' || body.note.length > 10000) {
    invalid('Dati della richiesta non validi.');
  }
  let query = supabaseAdmin.from('requests').update({ stato: body.decision, note: body.note.trim() })
    .eq('id', id).eq('stato', body.expected_state);
  query = body.expected_updated_at === null ? query.is('updated_at', null) :
    query.eq('updated_at', body.expected_updated_at);
  const record = unwrap(await query.select('*').maybeSingle());
  if (!record) invalid('La richiesta e stata modificata. Aggiorna e riprova.', 409);
  return { record, message: `Richiesta ${body.decision}.` };
}

export async function sitesAction(body) {
  if (body.action !== 'sites-load') return null;
  const parents = (await readAll('tasks', `id,titolo,descrizione,stato,priorita,progresso,ore_stimate,costo_stimato,
    scadenza,data_inizio,data_completamento,note_progresso,client_id,assigned_user_id,assigned_team_id,visibile,created_at,
    clients:client_id(id,ragione_sociale,citta,tipo_cliente),users:assigned_user_id(nome,cognome,ruolo)`,
  ['created_at', 'id'], query => query.is('parent_task_id', null).not('visibile', 'eq', false))).reverse();
  async function byIds(table, columns, key, values, order) {
    const records = [];
    for (let offset = 0; offset < values.length; offset += 100) {
      const batch = values.slice(offset, offset + 100);
      records.push(...await readAll(table, columns, order, query => query.in(key, batch)));
    }
    return records;
  }
  const children = await byIds('tasks',
    'id,titolo,stato,progresso,ore_stimate,data_inizio,scadenza,parent_task_id,created_at',
    'parent_task_id', parents.map(row => row.id), ['created_at', 'id']);
  const ids = [...parents, ...children].map(row => row.id);
  const [assignments, components] = await Promise.all([
    byIds('task_assignments', 'id,task_id,user_id,ruolo_assegnazione,ore_assegnate,users:user_id(nome,cognome,ruolo,email)',
      'task_id', ids, ['task_id', 'id']),
    byIds('task_components', 'id,task_id,quantita,note,components:component_id(nome,codice,categoria,unita_misura,prezzo_unitario)',
      'task_id', ids, ['task_id', 'id'])
  ]);
  const group = (rows, key) => rows.reduce((map, row) => {
    const entries = map.get(row[key]) ?? [];
    entries.push(row);
    map.set(row[key], entries);
    return map;
  }, new Map());
  const assignedByTask = group(assignments, 'task_id');
  const componentsByTask = group(components, 'task_id');
  const childrenByParent = group(children, 'parent_task_id');
  const enrich = row => ({ ...row, assignments: assignedByTask.get(row.id) ?? [],
    components: componentsByTask.get(row.id) ?? [] });
  return { sites: parents.map(row => ({ ...enrich(row), children: (childrenByParent.get(row.id) ?? []).map(enrich) })) };
}

function calendarDate(value) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith('0000-')) invalid('Data non valida.');
  const parsed = new Date(`${value}T00:00:00Z`);
  if (!Number.isFinite(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== value) invalid('Data non valida.');
  return value;
}

async function loadWorkTasks(calendarOnly) {
  const taskRows = await readAll('tasks',
    `id,titolo,descrizione,stato,priorita,progresso,data_inizio,scadenza,ora_inizio,ora_fine,giornate_json,visibile,assigned_user_id,assigned_team_id,client_id,updated_at,parent_task_id,visit_kind,clients:client_id(id,ragione_sociale,nome,cognome)`,
    calendarOnly ? ['scadenza', 'id'] : ['id'],
    query => calendarOnly ? query.not('scadenza', 'is', null) : query);
  const tasks = calendarOnly ? taskRows.filter(task => task.visibile !== false) : taskRows;
  async function related(table, key, values, fields, order) {
    const rows = [];
    for (let offset = 0; offset < values.length; offset += 100) {
      rows.push(...await readAll(table, fields, order,
        query => query.in(key, values.slice(offset, offset + 100))));
    }
    return rows;
  }
  const teamIds = [...new Set(tasks.map(task => task.assigned_team_id).filter(Boolean))];
  const [assignments, members, components] = await Promise.all([
    related('task_assignments', 'task_id', tasks.map(task => task.id), 'id,task_id,user_id', ['task_id', 'id']),
    related('team_members', 'team_id', teamIds, 'team_id,user_id', ['team_id', 'user_id']),
    calendarOnly ? Promise.resolve([]) : related('task_components', 'task_id', tasks.map(task => task.id),
      'id,task_id,component_id,quantita,note,components:component_id(id,nome,codice,unita_misura)', ['task_id', 'id'])
  ]);
  function byKey(rows, key) {
    const map = new Map();
    for (const row of rows) map.set(row[key], [...(map.get(row[key]) ?? []), row.user_id]);
    return map;
  }
  const assigned = byKey(assignments, 'task_id'), teams = byKey(members, 'team_id');
  const componentsByTask = new Map();
  for (const component of components) {
    componentsByTask.set(component.task_id, [...(componentsByTask.get(component.task_id) ?? []), component]);
  }
  return tasks.map(task => ({ ...task,
    assigned_ids: [...new Set([task.assigned_user_id,
      ...(assigned.get(task.id) ?? []), ...(teams.get(task.assigned_team_id) ?? [])].filter(Boolean))],
    ...(calendarOnly ? {} : { materials: componentsByTask.get(task.id) ?? [] })
  }));
}

export async function calendarAction(body, profile, request) {
  if (body.action === 'tasks-create-options' || body.action === 'tasks-create') {
    if (!['titolare', 'tecnico', 'segreteria'].includes(String(profile.ruolo).toLowerCase())) {
      invalid('Creazione lavorazioni riservata a titolare, tecnico e segreteria.', 403);
    }
    if (body.action === 'tasks-create-options') {
      const [clients, products, quotes] = await Promise.all([
        readAll('clients', 'id,ragione_sociale,nome,cognome', ['ragione_sociale', 'id']),
        readAll('components', 'id,nome,codice,unita_misura', ['nome', 'id'], q => q.is('deleted_at', null)),
        readAll('preventivi', 'id,cliente_id,numero,oggetto,stato', ['numero', 'id'],
          q => q.in('stato', ['accettato', 'inviato', 'bozza']))
      ]);
      return { clients, products, quotes };
    }
    const id = validId(body.id);
    if (!body.data || typeof body.data !== 'object' || Array.isArray(body.data)) invalid('Dati della lavorazione non validi.');
    const result = await userClient(request).rpc('admin_create_task', { p_id: id, p_data: body.data });
    if (result.error) {
      if (result.error.code === '42501') result.error.status = 403;
      else if (['22023', '22P02', '22007', '22008', '22003'].includes(result.error.code)) result.error.status = 400;
      else if (['23505', '40001'].includes(result.error.code)) result.error.status = 409;
    }
    const record = unwrap(result);
    if (!record || record.id !== id) throw new Error('Risposta creazione lavorazione non valida.');
    return { record, message: 'Lavorazione creata.' };
  }
  if (body.action === 'calendar-load' || body.action === 'tasks-load') {
    const calendarOnly = body.action === 'calendar-load';
    if (!calendarOnly && !['titolare', 'tecnico', 'segreteria'].includes(String(profile.ruolo).toLowerCase())) {
      invalid('Accesso alle lavorazioni riservato a titolare, tecnico e segreteria.', 403);
    }
    const [users, tasks, blocks] = await Promise.all([
      readAll('users', 'id,nome,cognome,ruolo,stato', ['nome', 'cognome', 'id']),
      loadWorkTasks(calendarOnly),
      calendarOnly ? readAll('giorni_bloccati', '*', ['data_inizio', 'id']) : Promise.resolve(null)
    ]);
    return calendarOnly ? { blocks, users, tasks } : { users, tasks };
  }
  if (body.action === 'calendar-task-edit' || body.action === 'tasks-visibility') {
    if (!['titolare', 'tecnico', 'segreteria'].includes(String(profile.ruolo).toLowerCase())) {
      invalid('Modifica lavorazioni riservata a titolare, tecnico e segreteria.', 403);
    }
    const id = validId(body.id);
    if (typeof body.expected_updated_at !== 'string' || !Number.isFinite(Date.parse(body.expected_updated_at))) {
      invalid('Dati della lavorazione non validi.');
    }
    let update, expectedVisibility;
    if (body.action === 'calendar-task-edit') {
      if (typeof body.titolo !== 'string' || !body.titolo.trim() || body.titolo.trim().length > 255 ||
          typeof body.descrizione !== 'string' || body.descrizione.length > 10000 ||
          !['bassa', 'media', 'alta'].includes(body.priorita)) invalid('Dati della lavorazione non validi.');
      update = { titolo: body.titolo.trim(), descrizione: body.descrizione.trim() || null, priorita: body.priorita };
    } else {
      expectedVisibility = body.expected_visibility;
      if (![true, false, null].includes(expectedVisibility) || typeof body.visible !== 'boolean' ||
          body.visible !== (expectedVisibility === false)) invalid('Visibilita non valida.');
      update = { visibile: body.visible };
    }
    let query = supabaseAdmin.from('tasks').update(update).eq('id', id).eq('updated_at', body.expected_updated_at);
    if (body.action === 'tasks-visibility') query = expectedVisibility === null
      ? query.is('visibile', null) : query.eq('visibile', expectedVisibility);
    const record = unwrap(await query.select('*').maybeSingle());
    if (!record) invalid('La lavorazione e stata modificata o eliminata. Aggiornare e riprovare.', 409);
    return { record, message: body.action === 'tasks-visibility'
      ? (body.visible ? 'Lavorazione resa visibile.' : 'Lavorazione spostata in standby.')
      : 'Lavorazione aggiornata.' };
  }
  if (body.action === 'tasks-status') {
    if (!['titolare', 'tecnico', 'segreteria'].includes(String(profile.ruolo).toLowerCase())) {
      invalid('Modifica lavorazioni riservata a titolare, tecnico e segreteria.', 403);
    }
    const id = validId(body.id);
    const editable = ['da_fare', 'in_corso', 'revisione'];
    if (typeof body.expected_updated_at !== 'string' || !Number.isFinite(Date.parse(body.expected_updated_at)) ||
        !editable.includes(body.expected_state) || ![...editable, 'completato'].includes(body.state) ||
        body.expected_state === body.state) invalid('Cambio di stato non valido.');
    const record = unwrap(await userClient(request).from('tasks').update({ stato: body.state })
      .eq('id', id).eq('stato', body.expected_state).eq('updated_at', body.expected_updated_at)
      .select('*').maybeSingle());
    if (!record) invalid('La lavorazione e stata modificata, eliminata o non e accessibile. Aggiornare e riprovare.', 409);
    return { record, message: 'Stato lavorazione aggiornato.' };
  }
  if (body.action === 'tasks-dates') {
    if (!['titolare', 'tecnico', 'segreteria'].includes(String(profile.ruolo).toLowerCase())) {
      invalid('Modifica lavorazioni riservata a titolare, tecnico e segreteria.', 403);
    }
    const id = validId(body.id);
    if (typeof body.expected_updated_at !== 'string' || !Number.isFinite(Date.parse(body.expected_updated_at))) {
      invalid('Dati della lavorazione non validi.');
    }
    const start = body.data_inizio === null ? null : calendarDate(body.data_inizio);
    const end = body.scadenza === null ? null : calendarDate(body.scadenza);
    if ((start && !end) || (start && end && start > end)) invalid('Intervallo date non valido.');
    const record = unwrap(await userClient(request).from('tasks')
      .update({ data_inizio: start, scadenza: end }).eq('id', id).eq('updated_at', body.expected_updated_at)
      .is('giornate_json', null).select('*').maybeSingle());
    if (!record) invalid('La lavorazione e cambiata, non e accessibile o ha giornate dettagliate. Aggiornare e verificare.', 409);
    return { record, message: 'Date della lavorazione aggiornate.' };
  }
  if (body.action === 'calendar-block-create') {
    const start = calendarDate(body.data_inizio);
    const end = calendarDate(body.data_fine);
    if (end < start) invalid('La data finale deve essere successiva o uguale alla data iniziale.');
    const hasTimes = body.ora_inizio != null || body.ora_fine != null;
    const validTime = value => typeof value === 'string' && /^(?:[01]\d|2[0-3]):[0-5]\d$/.test(value);
    if (hasTimes && (!validTime(body.ora_inizio) || !validTime(body.ora_fine) || body.ora_fine <= body.ora_inizio)) {
      invalid('Inserire un intervallo orario valido.');
    }
    if (typeof body.motivo !== 'string' || body.motivo.length > 500) invalid('Motivo non valido.');
    if (typeof body.colore !== 'string' || !/^#[0-9a-f]{6}$/i.test(body.colore)) invalid('Colore non valido.');
    let userIds = null;
    if (body.user_ids !== null) {
      if (!Array.isArray(body.user_ids) || !body.user_ids.length || body.user_ids.length > 500) invalid('Selezionare almeno un dipendente.');
      userIds = body.user_ids.map(validId);
      if (new Set(userIds.map(id => id.toLowerCase())).size !== userIds.length) invalid('Dipendenti duplicati.');
      const users = await readAll('users', 'id', ['id'], query => query.in('id', userIds));
      if (users.length !== userIds.length) invalid('Uno o piu dipendenti non sono disponibili.');
    }
    const record = unwrap(await supabaseAdmin.from('giorni_bloccati').insert({
      data_inizio: start, data_fine: end, user_ids: userIds,
      motivo: body.motivo.trim() || null, colore: body.colore,
      ora_inizio: hasTimes ? body.ora_inizio : null, ora_fine: hasTimes ? body.ora_fine : null,
      created_by: profile.id
    }).select('*').maybeSingle());
    if (!record) throw new Error('Risposta inattesa durante il salvataggio del blocco.');
    return { record, message: 'Blocco calendario salvato.' };
  }
  if (body.action === 'calendar-block-delete') {
    const id = validId(body.id);
    const start = calendarDate(body.data_inizio);
    const end = calendarDate(body.data_fine);
    const deleted = unwrap(await supabaseAdmin.from('giorni_bloccati').delete()
      .eq('id', id).eq('data_inizio', start).eq('data_fine', end).select('id').maybeSingle());
    if (!deleted) invalid('Il blocco e stato modificato o eliminato. Aggiornare e riprovare.', 409);
    return { id: deleted.id, message: 'Blocco calendario eliminato.' };
  }
  return null;
}

export async function vehiclesAction(body, profile, request) {
  if (!body.action?.startsWith('vehicles-')) return null;
  if (!['titolare', 'tecnico', 'segreteria'].includes(String(profile.ruolo).toLowerCase())) {
    invalid('Accesso ai mezzi riservato a titolare, tecnico e segreteria.', 403);
  }
  if (body.action === 'vehicles-load') {
    const [vehicles, assignments, users] = await Promise.all([
      readAll('vehicles', '*', ['nome', 'id']),
      readAll('vehicle_assignments', '*', ['data_inizio', 'id']),
      readAll('users', 'id,nome,cognome', ['cognome', 'nome', 'id'])
    ]);
    return { vehicles, assignments: assignments.reverse(), users };
  }
  if (body.action === 'vehicles-detail') {
    const id = validId(body.id);
    const [maintenance, deadlines, documents] = await Promise.all([
      readAll('vehicle_maintenance', '*', ['data_intervento', 'id'], query => query.eq('vehicle_id', id)),
      readAll('v_upcoming_deadlines', '*', ['data_scadenza', 'tipo_scadenza'], query => query.eq('vehicle_id', id)),
      readAll('vehicle_documents', 'id,vehicle_id,nome_file,tipo_documento,descrizione,data_scadenza,created_at',
        ['created_at', 'id'], query => query.eq('vehicle_id', id))
    ]);
    return { maintenance: maintenance.reverse(), deadlines, documents: documents.reverse() };
  }
  if (body.action === 'vehicles-read-document') {
    const id = validId(body.id), vehicleId = validId(body.vehicle_id);
    if (!Number.isInteger(body.offset) || body.offset < 0 || body.offset >= internalMaxFileSize) invalid('Posizione non valida.');
    const document = unwrap(await supabaseAdmin.from('vehicle_documents')
      .select('id,vehicle_id,url_file,nome_file,mime_type').eq('id', id).eq('vehicle_id', vehicleId).maybeSingle());
    if (!document) invalid('Documento non disponibile.', 404);
    let url;
    try { url = new URL(document.url_file); } catch { invalid('Percorso documento non valido.'); }
    const base = new URL(SUPABASE_URL);
    const prefix = '/storage/v1/object/public/vehicle-documents/';
    if (url.origin !== base.origin || !url.pathname.startsWith(prefix) || url.search || url.hash)
      invalid('Percorso documento non valido.');
    let path;
    try { path = decodeURIComponent(url.pathname.slice(prefix.length)); } catch { invalid('Percorso documento non valido.'); }
    const segments = path.split('/');
    if (segments.length !== 2 || segments[0].toLowerCase() !== vehicleId.toLowerCase() ||
        !/^[a-zA-Z0-9._-]{1,200}$/.test(segments[1]) || ['.', '..'].includes(segments[1]))
      invalid('Percorso documento non valido.');
    if (!['application/pdf', 'image/jpeg', 'image/png', 'image/gif', 'image/webp'].includes(document.mime_type))
      invalid('Formato documento non supportato.');
    const blob = unwrap(await userClient(request).storage.from('vehicle-documents').download(path));
    if (!blob || blob.size < 1 || blob.size > internalMaxFileSize || body.offset >= blob.size) invalid('Documento non disponibile.');
    const bytes = Buffer.from(await blob.arrayBuffer());
    const digest = createHash('sha256').update(bytes).digest('hex');
    return { data: bytes.subarray(body.offset, body.offset + internalChunkSize).toString('base64'),
      size: blob.size, offset: body.offset, mime_type: document.mime_type, sha256: digest };
  }
  if (body.action === 'vehicles-add-maintenance') {
    const id = validId(body.id), vehicleId = validId(body.vehicle_id);
    if (!['tagliando', 'revisione', 'riparazione', 'pneumatici', 'altro'].includes(body.tipo)) invalid('Tipo manutenzione non valido.');
    const values = { id, vehicle_id: vehicleId, tipo: body.tipo, data_intervento: calendarDate(body.data_intervento) };
    for (const [field, max] of Object.entries({ descrizione: 10000, officina: 255, referente: 255,
      telefono_officina: 50, numero_fattura: 100, note: 10000 })) {
      if (typeof body[field] !== 'string' || body[field].length > max) invalid(`Campo ${field} non valido.`);
      values[field] = body[field].trim() || null;
    }
    if (!values.descrizione) invalid('Inserire la descrizione della manutenzione.');
    if (typeof body.prossima_manutenzione_data !== 'string') invalid('Data manutenzione non valida.');
    values.prossima_manutenzione_data = body.prossima_manutenzione_data ? calendarDate(body.prossima_manutenzione_data) : null;
    for (const field of ['km_intervento', 'prossima_manutenzione_km']) {
      if (typeof body[field] !== 'string' || (body[field] && (!/^\d{1,10}$/.test(body[field]) || Number(body[field]) > 2147483647)))
        invalid(`Campo ${field} non valido.`);
      values[field] = body[field] ? Number(body[field]) : null;
    }
    for (const field of ['costo_manodopera', 'costo_ricambi', 'costo_totale']) {
      if (typeof body[field] !== 'string' || (body[field] && !/^\d{1,8}(?:\.\d{1,2})?$/.test(body[field])) ||
          (field === 'costo_totale' && !body[field])) invalid(`Campo ${field} non valido.`);
      values[field] = body[field] || null;
    }
    const response = await supabaseAdmin.from('vehicle_maintenance').insert(values).select('*').maybeSingle();
    if (response.error?.code === '23505') invalid('Manutenzione gia registrata. Aggiornare prima di riprovare.', 409);
    const record = unwrap(response);
    if (!record || record.id.toLowerCase() !== id.toLowerCase()) throw new Error('Risposta manutenzione non valida.');
    return { record, message: 'Manutenzione registrata.' };
  }
  if (body.action === 'vehicles-save') {
    const id = validId(body.id);
    if (typeof body.creating !== 'boolean') invalid('Operazione mezzo non valida.');
    const input = body.vehicle;
    if (!input || typeof input !== 'object' || Array.isArray(input)) invalid('Dati del mezzo non validi.');
    const lengths = { nome: 100, targa: 20, tipo: 50, marca: 50, modello: 50,
      azienda_noleggio: 100, note_noleggio: 10000 };
    const values = {};
    for (const [field, max] of Object.entries(lengths)) {
      if (typeof input[field] !== 'string' || input[field].length > max) invalid(`Campo ${field} non valido.`);
      values[field] = input[field].trim() || null;
    }
    if (!values.nome || !values.targa || !values.tipo ||
        !['aziendale', 'noleggio'].includes(input.proprieta) ||
        !['FURGONE', 'AUTO', 'VAN', 'CAMION', 'PIATTAFORMA_AEREA'].includes(values.tipo.toUpperCase())) {
      invalid('Inserire nome, targa, tipo e proprieta validi.');
    }
    for (const field of ['nome', 'targa', 'tipo', 'marca', 'modello', 'azienda_noleggio']) {
      if (values[field]) values[field] = values[field].toUpperCase();
    }
    for (const field of ['data_scadenza_assicurazione', 'data_scadenza_revisione', 'data_scadenza_bollo',
      'data_ultimo_tagliando', 'data_ultima_revisione', 'data_inizio_noleggio', 'data_fine_noleggio']) {
      if (typeof input[field] !== 'string') invalid(`Campo ${field} non valido.`);
      values[field] = input[field] ? calendarDate(input[field]) : null;
    }
    if (values.data_inizio_noleggio && values.data_fine_noleggio && values.data_fine_noleggio < values.data_inizio_noleggio)
      invalid('La fine del noleggio precede l\'inizio.');
    for (const field of ['km_attuali', 'ultimo_tagliando_km', 'prossimo_tagliando_km']) {
      if (typeof input[field] !== 'string' || (input[field] && (!/^\d{1,10}$/.test(input[field]) || Number(input[field]) > 2147483647)))
        invalid(`Campo ${field} non valido.`);
      values[field] = input[field] ? Number(input[field]) : null;
    }
    if (typeof input.costo_giornaliero !== 'string' ||
        (input.costo_giornaliero && !/^\d{1,8}(?:\.\d{1,2})?$/.test(input.costo_giornaliero))) invalid('Costo giornaliero non valido.');
    values.costo_giornaliero = input.costo_giornaliero || null;
    values.proprieta = input.proprieta;
    if (input.proprieta === 'aziendale') {
      for (const field of ['data_inizio_noleggio', 'data_fine_noleggio', 'azienda_noleggio', 'costo_giornaliero', 'note_noleggio']) delete values[field];
    }
    let response;
    if (body.creating) {
      response = await supabaseAdmin.from('vehicles').insert({ ...values, id, stato: 'disponibile', created_by: profile.id }).select('*').maybeSingle();
    } else {
      if (body.expected_updated_at !== null && (typeof body.expected_updated_at !== 'string' ||
          !Number.isFinite(Date.parse(body.expected_updated_at)))) invalid('Dati del mezzo non validi.');
      let query = supabaseAdmin.from('vehicles').update(values).eq('id', id).eq('proprieta', input.proprieta);
      query = body.expected_updated_at === null ? query.is('updated_at', null) : query.eq('updated_at', body.expected_updated_at);
      response = await query.select('*').maybeSingle();
    }
    if (response.error?.code === '23505') invalid('Targa o mezzo gia presente. Aggiornare prima di riprovare.', 409);
    const record = unwrap(response);
    if (!record) invalid('Il mezzo e stato modificato o eliminato. Aggiornare e riprovare.', 409);
    if (record.id.toLowerCase() !== id.toLowerCase()) throw new Error('Risposta inattesa durante il salvataggio del mezzo.');
    return { record, message: body.creating ? 'Mezzo creato.' : 'Mezzo aggiornato.' };
  }
  if (body.action === 'vehicles-complete-assignment') {
    const id = validId(body.id);
    if (body.expected_updated_at !== null && (typeof body.expected_updated_at !== 'string' ||
        !Number.isFinite(Date.parse(body.expected_updated_at)))) invalid('Dati dell\'assegnazione non validi.');
    let query = supabaseAdmin.from('vehicle_assignments')
      .update({ stato: 'completata', data_fine: globalThis.AttendanceUtils.dateKey() })
      .eq('id', id).eq('stato', 'attiva');
    query = body.expected_updated_at === null ? query.is('updated_at', null) :
      query.eq('updated_at', body.expected_updated_at);
    const record = unwrap(await query.select('*').maybeSingle());
    if (!record) invalid('Assegnazione modificata o non piu attiva. Aggiornare e riprovare.', 409);
    return { record, message: 'Assegnazione completata.' };
  }
  if (body.action === 'vehicles-edit-assignment') {
    const id = validId(body.id);
    if (body.expected_updated_at !== null && (typeof body.expected_updated_at !== 'string' ||
        !Number.isFinite(Date.parse(body.expected_updated_at)))) invalid('Dati dell\'assegnazione non validi.');
    if (typeof body.data_fine !== 'string') invalid('Data fine non valida.');
    const start = calendarDate(body.data_inizio);
    const end = body.data_fine ? calendarDate(body.data_fine) : null;
    const time = /^(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d{1,6})?)?$/;
    if (typeof body.ora_inizio !== 'string' || (body.ora_inizio && !time.test(body.ora_inizio)) ||
        typeof body.ora_fine !== 'string' || (body.ora_fine && !time.test(body.ora_fine)) ||
        (!end && body.ora_fine) || (end && end < start) ||
        (end === start && body.ora_inizio && body.ora_fine && body.ora_fine < body.ora_inizio) ||
        !['attiva', 'completata', 'annullata'].includes(body.stato) ||
        typeof body.note !== 'string' || body.note.length > 10000) invalid('Dati dell\'assegnazione non validi.');
    let query = supabaseAdmin.from('vehicle_assignments').update({
      data_inizio: start, data_fine: end, ora_inizio: body.ora_inizio || null,
      ora_fine: body.ora_fine || null, stato: body.stato, note: body.note || null
    }).eq('id', id);
    query = body.expected_updated_at === null ? query.is('updated_at', null) :
      query.eq('updated_at', body.expected_updated_at);
    const record = unwrap(await query.select('*').maybeSingle());
    if (!record) invalid('Assegnazione modificata o eliminata. Aggiornare e riprovare.', 409);
    return { record, message: 'Assegnazione aggiornata.' };
  }
  return null;
}

export async function hoursAction(body, profile, request) {
  if (!body.action?.startsWith('hours-')) return null;
  if (!['titolare', 'tecnico', 'segreteria'].includes(String(profile.ruolo).toLowerCase())) {
    invalid('Accesso agli orari riservato a titolare, tecnico e segreteria.', 403);
  }
  if (['hours-create', 'hours-edit', 'hours-delete', 'hours-decide'].includes(body.action) &&
      body.attendance_consent_version !== 1) {
    invalid('Aggiorna l’app amministratori per inviare modifiche agli orari con il consenso del dipendente.', 409);
  }
  if (body.action === 'hours-load') {
    const start = calendarDate(body.start);
    const end = calendarDate(body.end);
    if (end < start) invalid('La data finale deve essere successiva o uguale alla data iniziale.');
    const [records, daily, pending, users] = await Promise.all([
      readAll('timbrature', '*', ['data', 'id'],
        query => query.lte('data', end).or(`data.gte.${start},data_uscita.gte.${start}`)),
      readAll('timbrature_giornaliere', '*', ['giorno', 'id'],
        query => query.gte('giorno', start).lte('giorno', end)),
      readAll('timbrature', '*', ['created_at', 'id'], query => query.eq('stato', 'pending')),
      readAll('users', 'id,nome,cognome,ruolo,stato', ['cognome', 'nome', 'id'])
    ]);
    return { records: records.reverse(), daily, pending: pending.reverse(), users };
  }
  if (body.action === 'hours-export') {
    if (!['tecnico', 'segreteria'].includes(String(profile.ruolo).toLowerCase())) {
      invalid('Esportazione modificabile riservata a tecnico e segreteria.', 403);
    }
    const start = calendarDate(body.start);
    const end = calendarDate(body.end);
    if (end < start) invalid('La data finale deve essere successiva o uguale alla data iniziale.');
    const utils = globalThis.AttendanceUtils;
    if (!utils?.dailyRecord || !utils?.hoursBreakdown || !utils?.entryLabel || !utils?.exitLabel)
      throw new Error('Calcolo orari non disponibile.');
    const [daily, users] = await Promise.all([
      readAll('timbrature_giornaliere', '*', ['giorno', 'id'],
        query => query.gte('giorno', start).lte('giorno', end)),
      readAll('users', 'id,nome,cognome,ruolo,stato', ['cognome', 'nome', 'id'])
    ]);
    const reportRows = daily.filter(row => !['rejected', 'rifiutato'].includes(row.stato));
    const grouped = new Map();
    for (const row of reportRows) {
      const key = `${row.user_id}:${row.giorno}`;
      const dayRows = grouped.get(key) || [];
      dayRows.push(row);
      grouped.set(key, dayRows);
    }
    const breakdowns = new Map([...grouped].map(([key, rows]) => [key, utils.hoursBreakdown(rows)]));
    const reportedDays = new Set();
    const rows = reportRows.map(row => {
      const record = utils.dailyRecord(row);
      const key = `${row.user_id}:${row.giorno}`;
      const isFirst = !reportedDays.has(key);
      reportedDays.add(key);
      const breakdown = isFirst ? breakdowns.get(key) : null;
      return {
        id: row.id,
        user_id: row.user_id,
        data: row.giorno,
        tipo: row.tipo,
        stato: row.stato,
        ingresso: utils.entryLabel(record),
        uscita: utils.exitLabel(record),
        ore: row.ore_giornaliere,
        ore_ordinarie_giorno: breakdown?.ordinary ?? null,
        ore_straordinarie_giorno: breakdown?.overtime ?? null,
        ore_festive_giorno: breakdown?.holiday ?? null,
        ore_notturne_giorno: breakdown?.night ?? null,
        ore_notturne_festive: breakdown?.holidayNight ?? null,
        stato_calcolo_fasce: breakdown ? (breakdown.unverified ? 'Da verificare' : 'Calcolato') : '',
        note: row.note
      };
    });
    return { rows, users };
  }
  if (body.action === 'hours-live') {
    const utils = globalThis.AttendanceUtils;
    if (!utils?.dateKey || !utils?.liveAttendance || !utils?.calendarAbsenceLabel || !utils?.currentCalendarAbsence)
      throw new Error('Calcolo stato live non disponibile.');
    const now = new Date();
    const today = utils.dateKey(now);
    const [users, todayRecords, openRecords, blocks] = await Promise.all([
      readAll('users', 'id,nome,cognome,ruolo', ['cognome', 'nome', 'id'],
        query => query.in('ruolo', ['dipendente', 'tecnico', 'segreteria'])),
      readAll('timbrature', '*', ['data', 'id'], query => query.eq('data', today)),
      readAll('timbrature', '*', ['data', 'id'], query => query.not('ora_ingresso', 'is', null)
        .is('ora_uscita', null).neq('stato', 'rejected')),
      readAll('giorni_bloccati', 'data_inizio,data_fine,user_ids,motivo', ['data_inizio', 'data_fine', 'id'],
        query => query.lte('data_inizio', today).gte('data_fine', today))
    ]);
    const records = [...new Map([...todayRecords, ...openRecords].map(row => [row.id, row])).values()];
    const absences = blocks.map(block => ({ ...block, tipo: utils.calendarAbsenceLabel(block.motivo) }))
      .filter(block => block.tipo);
    return { updated_at: now.toISOString(), employees: users.map(user => {
      const live = utils.liveAttendance(records.filter(row => row.user_id === user.id), now);
      const absence = utils.currentCalendarAbsence(absences, user.id);
      return { user, ...live, absence };
    }) };
  }
  if (body.action === 'hours-decide') {
    const id = validId(body.id);
    if (!['approved', 'rejected'].includes(body.decision) ||
        typeof body.reason !== 'string' || body.reason.length > 500 ||
        (body.expected_updated_at !== null && (typeof body.expected_updated_at !== 'string' ||
          !Number.isFinite(Date.parse(body.expected_updated_at))))) invalid('Dati della decisione non validi.');
    const response = await userClient(request).rpc('propose_attendance_admin_operation', {
      p_kind: 'decision', p_attendance_id: id, p_expected_updated_at: body.expected_updated_at,
      p_reason: body.reason.trim() || (body.decision === 'approved' ? 'Approvazione proposta' : 'Rifiuto proposto'),
      p_values: { stato: body.decision }
    });
    if (response.error?.code === '40001' || response.error?.code === '23505') invalid(response.error.message, 409);
    if (response.error?.code === '42501') invalid('Accesso agli orari non consentito.', 403);
    if (response.error?.code === '22023') invalid(response.error.message);
    const proposalId = unwrap(response);
    if (typeof proposalId !== 'string' || !proposalId) throw new Error('Risposta proposta non valida.');
    return { proposal_id: proposalId, message: 'Decisione proposta. La timbratura resta invariata fino all’accettazione.' };
  }
  if (body.action === 'hours-history') {
    const id = validId(body.id);
    const changes = await readAll('timbrature_modifiche', '*', ['created_at', 'id'],
      query => query.eq('timbratura_id', id));
    return { changes: changes.reverse() };
  }
  if (body.action === 'hours-edit') {
    const id = validId(body.id);
    if (body.expected_updated_at !== null && (typeof body.expected_updated_at !== 'string' ||
        !Number.isFinite(Date.parse(body.expected_updated_at)))) invalid('Dati della timbratura non validi.');
    const day = calendarDate(body.data);
    if (typeof body.data_uscita !== 'string') invalid('Data uscita non valida.');
    const endDay = body.data_uscita ? calendarDate(body.data_uscita) : '';
    const time = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
    for (const key of ['ora_ingresso', 'ora_uscita', 'pausa_inizio', 'pausa_fine']) {
      if (typeof body[key] !== 'string' || (body[key] && !time.test(body[key]))) invalid('Orari non validi.');
    }
    if ((!body.ora_uscita && endDay) || (body.ora_uscita && !body.ora_ingresso) ||
        (body.pausa_fine && !body.pausa_inizio) || typeof body.remove_break !== 'boolean' ||
        (body.remove_break && (body.pausa_inizio || body.pausa_fine)) ||
        !['normale', 'straordinario', 'permesso', 'ferie', 'malattia', 'trasferta'].includes(body.tipo) ||
        typeof body.motivo !== 'string' || !body.motivo.trim() || body.motivo.length > 500 ||
        typeof body.note !== 'string' || body.note.length > 2000) invalid('Dati della modifica non validi.');
    const original = unwrap(await supabaseAdmin.from('timbrature').select('*').eq('id', id).maybeSingle());
    if (!original) invalid('La timbratura e stata modificata o eliminata. Aggiornare e riprovare.', 409);
    const utils = globalThis.AttendanceUtils;
    if (!utils?.sameClock || !utils?.manualInterval || !utils?.manualBreak)
      throw new Error('Calcolo orari non disponibile.');
    const intervalChanged = day !== original.data || !utils.sameClock(body.ora_ingresso, original.ora_ingresso) ||
      !utils.sameClock(body.ora_uscita, original.ora_uscita) ||
      (body.ora_uscita && (endDay || day) !== (original.data_uscita || original.data));
    const breakChanged = !utils.sameClock(body.pausa_inizio, original.pausa_inizio) ||
      !utils.sameClock(body.pausa_fine, original.pausa_fine) || body.remove_break;
    const values = { tipo: body.tipo, note: body.note || null };
    try {
      const interval = intervalChanged ? utils.manualInterval(day, body.ora_ingresso, body.ora_uscita, endDay) : {};
      Object.assign(values, interval);
      if (breakChanged || intervalChanged) {
        const reset = breakChanged || day !== original.data;
        const breakRow = { ...original, ...interval, ...(reset ? {
          pausa_inizio: body.pausa_inizio || null, pausa_fine: body.pausa_fine || null,
          pausa_inizio_at: null, pausa_fine_at: null
        } : {}) };
        const breaks = utils.manualBreak(breakRow);
        if (breakChanged || original.pausa_inizio || original.pausa_inizio_at) Object.assign(values, breaks);
      }
    } catch (error) {
      if (error instanceof Error && [
        'Data o ora inesistente nel fuso Europe/Rome',
        "La data e ora di uscita devono essere successive all'ingresso.",
        "Inserisci l'ora di ingresso prima dell'uscita.",
        "Inserisci l'ingresso prima della pausa.",
        "Inserisci prima l'inizio pausa.",
        'Completa la fine pausa oppure usa Rimuovi pausa prima di salvare l\'uscita.',
        'La pausa deve essere compresa tra ingresso e uscita.'
      ].includes(error.message)) invalid(error.message);
      throw error;
    }
    const response = await userClient(request).rpc('propose_attendance_edit', {
      p_attendance_id: id, p_expected_updated_at: body.expected_updated_at,
      p_reason: body.motivo.trim(), p_values: values
    });
    if (response.error?.code === '40001') invalid('La timbratura e stata modificata o eliminata. Aggiornare e riprovare.', 409);
    if (response.error?.code === '23505') invalid('Esiste gia una proposta attiva per questa timbratura.', 409);
    if (response.error?.code === '42501') invalid('Accesso agli orari non consentito.', 403);
    if (['22023', '22007', '22008', '23514'].includes(response.error?.code)) invalid(response.error.message);
    const proposalId = unwrap(response);
    if (typeof proposalId !== 'string' || !proposalId) throw new Error('Risposta proposta non valida.');
    return { proposal_id: proposalId, message: 'Proposta inviata. Gli orari restano invariati fino all’accettazione.' };
  }
  if (body.action === 'hours-delete') {
    const id = validId(body.id);
    if (body.expected_updated_at !== null && (typeof body.expected_updated_at !== 'string' ||
        !Number.isFinite(Date.parse(body.expected_updated_at)))) invalid('Dati della timbratura non validi.');
    if (typeof body.reason !== 'string' || !body.reason.trim() || body.reason.length > 500) invalid('Inserire il motivo.');
    const response = await userClient(request).rpc('propose_attendance_admin_operation', {
      p_kind: 'delete', p_attendance_id: id, p_expected_updated_at: body.expected_updated_at,
      p_reason: body.reason.trim(), p_values: {}
    });
    if (response.error?.code === '40001' || response.error?.code === '23505') invalid(response.error.message, 409);
    if (response.error?.code === '42501') invalid('Accesso agli orari non consentito.', 403);
    if (response.error?.code === '22023') invalid(response.error.message);
    const proposalId = unwrap(response);
    if (typeof proposalId !== 'string' || !proposalId) throw new Error('Risposta proposta non valida.');
    return { proposal_id: proposalId, message: 'Eliminazione proposta. La timbratura resta valida fino all’accettazione.' };
  }
  if (body.action === 'hours-create') {
    const id = validId(body.id);
    const userId = validId(body.user_id);
    const day = calendarDate(body.data);
    const endDay = body.data_uscita ? calendarDate(body.data_uscita) : '';
    const time = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
    if (typeof body.ora_ingresso !== 'string' || !time.test(body.ora_ingresso) ||
        typeof body.ora_uscita !== 'string' || (body.ora_uscita && !time.test(body.ora_uscita)) ||
        (!body.ora_uscita && endDay)) invalid('Orari non validi.');
    if (!['normale', 'straordinario', 'permesso', 'ferie', 'malattia', 'trasferta'].includes(body.tipo) ||
        typeof body.motivo !== 'string' || !body.motivo.trim() || body.motivo.length > 500 ||
        typeof body.note !== 'string' || body.note.length > 2000) invalid('Dati della timbratura non validi.');
    if (typeof globalThis.AttendanceUtils?.manualInterval !== 'function') throw new Error('Calcolo orari non disponibile.');
    let interval;
    try {
      interval = globalThis.AttendanceUtils.manualInterval(day, body.ora_ingresso, body.ora_uscita, endDay);
    } catch (error) {
      if (error instanceof Error && [
        'Data o ora inesistente nel fuso Europe/Rome',
        "La data e ora di uscita devono essere successive all'ingresso."
      ].includes(error.message)) invalid(error.message);
      throw error;
    }
    const response = await userClient(request).rpc('propose_attendance_admin_operation', {
      p_kind: 'create', p_attendance_id: id, p_expected_updated_at: null, p_reason: body.motivo.trim(),
      p_values: { user_id: userId, ...interval, tipo: body.tipo, note: body.note.trim() || null }
    });
    if (response.error?.code === '40001' || response.error?.code === '23505') invalid(response.error.message, 409);
    if (response.error?.code === '42501') invalid('Accesso agli orari non consentito.', 403);
    if (['22023', '22007', '22008', '23514'].includes(response.error?.code)) invalid(response.error.message);
    const proposalId = unwrap(response);
    if (typeof proposalId !== 'string' || !proposalId) throw new Error('Risposta proposta non valida.');
    return { proposal_id: proposalId, message: 'Inserimento proposto. Il turno sarà creato solo dopo l’accettazione.' };
  }
  return null;
}

const reportFields = {
  cliente_nome: 255, cliente_indirizzo: 10000, cliente_citta: 255, cliente_cap: 20,
  cliente_provincia: 10, cliente_telefono: 100, cliente_email: 255, cliente_partita_iva: 50,
  cliente_codice_fiscale: 50, luogo_intervento: 10000, oggetto: 2000, descrizione: 100000,
  intervento_eseguito: 100000, esito: 100000, note: 100000, tecnico: 255
};

export async function reportsAction(body) {
  if (body.action === 'reports-load') {
    const [reports, clients] = await Promise.all([
      readAll('relazioni_tecniche', '*', ['data_intervento', 'numero', 'id']),
      readAll('clients', 'id,ragione_sociale,nome,cognome,indirizzo,citta,cap,provincia,telefono,email,partita_iva,codice_fiscale',
        ['ragione_sociale', 'id'])
    ]);
    return { reports: reports.reverse(), clients };
  }
  if (!['reports-create', 'reports-update', 'reports-delete'].includes(body.action)) return null;
  const isCreate = body.action === 'reports-create';
  const id = isCreate ? null : validId(body.id);
  if (!isCreate && (typeof body.expected_updated_at !== 'string' || !Number.isFinite(Date.parse(body.expected_updated_at)))) {
    invalid('Versione della relazione mancante. Aggiornare e riprovare.', 409);
  }
  if (body.action === 'reports-delete') {
    const deleted = unwrap(await supabaseAdmin.from('relazioni_tecniche').delete()
      .eq('id', id).eq('updated_at', body.expected_updated_at).select('id').maybeSingle());
    if (!deleted) invalid('La relazione e stata modificata o eliminata. Aggiornare e riprovare.', 409);
    return { id: deleted.id, message: 'Relazione eliminata.' };
  }
  const input = body.record;
  const data = textFields(input, reportFields);
  if (!data.cliente_nome || !data.oggetto) invalid('Cliente e oggetto sono obbligatori.');
  if (!['relazione_lavorazione', 'dichiarazione_tecnica'].includes(input.tipo_documento)) invalid('Tipo documento non valido.');
  const date = input.data_intervento;
  if (typeof date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(date) ||
      !Number.isFinite(Date.parse(`${date}T00:00:00Z`)) ||
      new Date(`${date}T00:00:00Z`).toISOString().slice(0, 10) !== date) invalid('Data intervento non valida.');
  data.tipo_documento = input.tipo_documento;
  data.data_intervento = date;
  data.cliente_id = input.cliente_id == null || input.cliente_id === '' ? null : validId(input.cliente_id);
  const query = isCreate ? supabaseAdmin.from('relazioni_tecniche').insert(data)
    : supabaseAdmin.from('relazioni_tecniche').update(data).eq('id', id).eq('updated_at', body.expected_updated_at);
  const record = unwrap(await query.select('*').maybeSingle());
  if (!record) invalid('La relazione e stata modificata o eliminata. Aggiornare e riprovare.', 409);
  return { record, message: 'Relazione salvata.' };
}

export async function internalCommunicationsAction(body, request) {
  const action = body.action;
  if (action?.startsWith('internal-file-')) return internalFileAction(body, request);
  const functions = {
    'internal-threads': 'list_internal_threads',
    'internal-messages': 'get_internal_messages',
    'internal-draft': 'get_internal_draft',
    'internal-read': 'read_internal_thread',
    'internal-prepare': 'prepare_internal_message',
    'internal-save-draft': 'save_internal_draft',
    'internal-publish': 'publish_internal_message'
  };
  if (!Object.hasOwn(functions, action)) return null;
  const params = {};
  if (['internal-messages', 'internal-draft', 'internal-read'].includes(action)) {
    params.conversation = validId(body.conversation);
  }
  if (action === 'internal-read') {
    if (typeof body.through_time !== 'string' || !Number.isFinite(Date.parse(body.through_time))) {
      invalid('Data del messaggio non valida.');
    }
    params.through_time = body.through_time;
  }
  if (['internal-prepare', 'internal-save-draft', 'internal-publish'].includes(action)) {
    params.message_id = validId(body.message_id);
  }
  if (action === 'internal-prepare') {
    params.conversation = body.conversation == null ? null : validId(body.conversation);
    if (typeof body.title !== 'string' || body.title.length > 180 ||
        typeof body.message_body !== 'string' || !body.message_body.trim() || body.message_body.length > 10000) {
      invalid('Oggetto o messaggio non validi.');
    }
    params.title = body.title;
    params.message_body = body.message_body;
  }
  if (['internal-save-draft', 'internal-publish'].includes(action)) {
    if (!Array.isArray(body.files) || body.files.length > 5) invalid('Massimo 5 allegati per messaggio.');
    const paths = new Set();
    params.files = body.files.map(file => {
      if (!file || typeof file !== 'object' || Array.isArray(file) ||
          typeof file.path !== 'string' || typeof file.name !== 'string' ||
          !file.name.trim() || file.name.length > 200) invalid('Allegato non valido.');
      const parts = file.path.split('/');
      if (parts.length !== 3 || !uuid.test(parts[0]) || parts[1] !== params.message_id ||
          !parts[2] || parts[2] === '.' || parts[2] === '..' || paths.has(file.path)) invalid('Percorso allegato non valido.');
      paths.add(file.path);
      return { path: file.path, name: file.name };
    });
  }
  const result = await userClient(request).rpc(functions[action], params);
  if (result.error) {
    if (result.error.code === '42501') result.error.status = 403;
    else if (['P0001', '22023', '22P02'].includes(result.error.code)) result.error.status = 400;
  }
  return { result: unwrap(result) };
}

const internalFileTypes = {
  'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'image/gif': 'gif',
  'application/pdf': 'pdf', 'text/plain': 'txt', 'application/msword': 'doc',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document': 'docx',
  'application/vnd.ms-excel': 'xls',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': 'xlsx'
};
const internalChunkSize = 2 * 1024 * 1024;
const internalMaxFileSize = 10 * 1024 * 1024;

async function internalFileAction(body, request) {
  const allowed = ['internal-file-chunk', 'internal-file-finish', 'internal-file-cancel', 'internal-file-read', 'internal-file-delete'];
  if (!allowed.includes(body.action)) invalid('Operazione allegato non valida.');
  const bucket = userClient(request).storage.from('internal-communications');
  function checkedPath(value) {
    if (typeof value !== 'string') invalid('Percorso allegato non valido.');
    const parts = value.split('/');
    if (parts.length !== 3 || !uuid.test(parts[0]) || !uuid.test(parts[1]) ||
        !/^[a-zA-Z0-9._-]{1,200}$/.test(parts[2]) || parts[2] === '.' || parts[2] === '..') {
      invalid('Percorso allegato non valido.');
    }
    return value;
  }
  function missingPaths(paths, removed) {
    const names = new Set((removed || []).map(file => file.name));
    return paths.filter(path => !names.has(path));
  }
  if (body.action === 'internal-file-delete') {
    if (!Array.isArray(body.paths) || !body.paths.length || body.paths.length > 5) invalid('Elenco allegati non valido.');
    const paths = body.paths.map(checkedPath);
    if (new Set(paths).size !== paths.length) invalid('Allegati duplicati.');
    const removed = unwrap(await bucket.remove(paths));
    if (missingPaths(paths, removed).length) invalid('Alcuni allegati non sono stati eliminati. Aggiornare e verificare.', 409);
    return { removed: true };
  }
  if (body.action === 'internal-file-read') {
    const file = checkedPath(body.path);
    if (!Number.isInteger(body.offset) || body.offset < 0 || body.offset >= internalMaxFileSize) invalid('Posizione non valida.');
    const blob = unwrap(await bucket.download(file));
    if (!blob || blob.size < 1 || blob.size > internalMaxFileSize || body.offset >= blob.size) invalid('Allegato non disponibile.');
    const bytes = Buffer.from(await blob.slice(body.offset, body.offset + internalChunkSize).arrayBuffer());
    return { data: bytes.toString('base64'), size: blob.size, offset: body.offset };
  }
  const thread = validId(body.thread_id), message = validId(body.message_id), upload = validId(body.upload_id);
  if (typeof body.content_type !== 'string' || !Object.hasOwn(internalFileTypes, body.content_type)) invalid('Formato allegato non supportato.');
  const extension = internalFileTypes[body.content_type];
  const base = `${thread}/${message}/${upload}`;
  const path = index => `${base}.part-${index}.${extension}`;
  if (body.action === 'internal-file-chunk') {
    if (!Number.isInteger(body.index) || body.index < 0 || body.index > 4 ||
        typeof body.data !== 'string' || body.data.length > Math.ceil(internalChunkSize / 3) * 4 ||
        !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(body.data)) invalid('Parte allegato non valida.');
    const bytes = Buffer.from(body.data, 'base64');
    if (!bytes.length || bytes.length > internalChunkSize || bytes.toString('base64') !== body.data) invalid('Parte allegato non valida.');
    unwrap(await bucket.upload(path(body.index), bytes, { contentType: body.content_type, upsert: true }));
    return { index: body.index };
  }
  if (!Number.isInteger(body.chunks) || body.chunks < 1 || body.chunks > 5) invalid('Numero di parti non valido.');
  const paths = Array.from({ length: body.chunks }, (_, index) => path(index));
  if (body.action === 'internal-file-cancel') {
    const removed = unwrap(await bucket.remove(paths));
    if (missingPaths(paths, removed).length) invalid('Alcune parti non sono state eliminate. Aggiornare e verificare.', 409);
    return { removed: true };
  }
  const parts = [];
  let total = 0;
  for (const part of paths) {
    const blob = unwrap(await bucket.download(part));
    if (!blob || blob.size < 1 || blob.size > internalChunkSize) invalid('Parte allegato non disponibile.');
    total += blob.size;
    if (total > internalMaxFileSize) invalid('Allegato oltre 10 MB.');
    parts.push(Buffer.from(await blob.arrayBuffer()));
  }
  const finalPath = `${base}.${extension}`;
  unwrap(await bucket.upload(finalPath, Buffer.concat(parts), { contentType: body.content_type, upsert: true }));
  const cleanup = await bucket.remove(paths);
  const cleanupError = cleanup.error?.message || (missingPaths(paths, cleanup.data).length ? 'alcune parti non sono state eliminate.' : '');
  return { path: finalPath, ...(cleanupError ? { warning: `Allegato caricato, ma pulizia delle parti non riuscita: ${cleanupError}` } : {}) };
}

export default async function handler(request, response) {
  response.setHeader('Cache-Control', 'no-store');
  if (request.method !== 'POST') return sendError(response, 405, 'Metodo non consentito');
  if (!supabaseAdmin) return sendError(response, 500, 'Configurazione server incompleta');
  try {
    // Verifica nuova a ogni richiesta, prima di qualsiasi lettura o scrittura privilegiata.
    const { authUser, profile } = await requireAppAccess(request);
    const { action, id, user, password, enabled } = request.body || {};
    if (typeof action !== 'string') return sendError(response, 400, 'Operazione non valida');
    if (action === 'session') return response.status(200).json({ profile: { ...profile, first_login: profile.first_login === true } });
    if (action === 'change-own-password') {
      return response.status(200).json(await changeOwnPassword(authUser, profile, password));
    }
    if (profile.first_login) return sendError(response, 403, 'Cambiare la password prima di continuare.', 'PASSWORD_CHANGE_REQUIRED');
    const warehouseContext = { supabaseAdmin, unwrap, readAll, validId, invalid,
      authorization: request.headers.authorization, supabaseUrl: SUPABASE_URL, publicKey: PUBLIC_KEY };
    const warehouseHandler = action?.startsWith('orders-') ? orderAction :
      action?.startsWith('products-') ? productAction : action?.startsWith('kits-') ? kitAction : null;
    if (warehouseHandler) {
      try {
        return response.status(200).json(await warehouseHandler(request.body, profile, warehouseContext));
      } catch (error) {
        if (error.code === '42501') throw Object.assign(error, { status: 403, code: 'ADMIN_APP_ACCESS_DENIED' });
        if (['40001', '23505'].includes(error.code)) error.status = 409;
        if (error.code === '40P01') {
          error.status = 409;
          error.message = 'Operazione concorrente annullata senza modifiche. Ricaricare la sezione prima di riprovare.';
        }
        if (['22023', '22003', '22007', '22008', '22P02', '23514', '23503'].includes(error.code)) error.status = 400;
        if (error.code === 'P0002') error.status = 404;
        throw error;
      }
    }
    const reservation = await reservationAction(request.body || {});
    if (reservation) return response.status(200).json(reservation);
    const requests = await requestsAction(request.body || {});
    if (requests) return response.status(200).json(requests);
    const sites = await sitesAction(request.body || {});
    if (sites) return response.status(200).json(sites);
    const calendar = await calendarAction(request.body || {}, profile, request);
    if (calendar) return response.status(200).json(calendar);
    const vehicles = await vehiclesAction(request.body || {}, profile, request);
    if (vehicles) return response.status(200).json(vehicles);
    const hours = await hoursAction(request.body || {}, profile, request);
    if (hours) return response.status(200).json(hours);
    const reports = await reportsAction(request.body || {});
    if (reports) return response.status(200).json(reports);
    const communications = await internalCommunicationsAction(request.body || {}, request);
    if (communications) return response.status(200).json(communications);
    const directory = await directoryAction(request.body || {}, profile);
    if (directory) return response.status(directory.status).json(directory.body);
    if (action === 'users-list') return response.status(200).json({ users: await listUsers() });
    if (action === 'users-create') return response.status(201).json(await createUser(user || {}));
    if (action === 'users-update' && id) {
      return response.status(200).json(await updateUser(id, user || {}));
    }
    if (action === 'users-delete' && id) {
      if (id === profile.id) return sendError(response, 400, 'Non è possibile eliminare il proprio account dall’app.');
      return response.status(200).json(await deleteUser(id));
    }
    if (action === 'set-app-access' && id && typeof enabled === 'boolean') {
      unwrap(await userClient(request).rpc('set_admin_app_access', { target_user_id: id, access_enabled: enabled }));
      return response.status(200).json({ success: true });
    }
    if (action === 'verification-access' && id) {
      const grant = unwrap(await supabaseAdmin.from('verifiche_access').select('enabled').eq('user_id', id).maybeSingle());
      return response.status(200).json({ canManage: true, enabled: grant?.enabled === true });
    }
    if (action === 'set-verification-access' && id && typeof enabled === 'boolean') {
      const target = unwrap(await supabaseAdmin.from('users').select('id,ruolo,auth_id').eq('id', id).maybeSingle());
      if (!target || String(target.ruolo).toLowerCase() === 'esterno' || !target.auth_id) {
        return sendError(response, 400, 'Utente non trovato o senza credenziali di accesso.');
      }
      unwrap(await supabaseAdmin.from('verifiche_access').upsert({
        user_id: id, enabled, updated_by: profile.id, updated_at: new Date().toISOString()
      }, { onConflict: 'user_id' }));
      return response.status(200).json({ success: true });
    }
    return sendError(response, 400, 'Operazione non valida');
  } catch (error) {
    console.error('admin-app:', error.message);
    const status = error.code === '42501' ? 403 : (error.status || 500);
    return sendError(response, status, error.message, error.code);
  }
}

const CLIENT_FIELDS = {
  tipo_cliente: 50, ragione_sociale: 255, nome: 100, cognome: 100,
  nome_referente: 100, cognome_referente: 100, settore: 100,
  telefono: 50, telefono_referente: 50, email: 255, pec: 255,
  partita_iva: 50, codice_fiscale: 50, indirizzo: 10000, citta: 100,
  provincia: 10, cap: 10, note: 20000, rif_preventivo: 2000,
  sede_legale_indirizzo: 10000, sede_legale_citta: 100,
  sede_legale_provincia: 10, sede_legale_cap: 10,
  nome_amministratore: 100, cognome_amministratore: 100,
  telefono_amministratore: 50, email_amministratore: 255, pec_amministratore: 255
};
const SUPPLIER_FIELDS = {
  ragione_sociale: 200, codice_fornitore: 50, categoria: 100,
  partita_iva: 20, codice_fiscale: 20, email: 200, pec: 200,
  telefono: 50, cellulare: 50, indirizzo: 10000, citta: 100, cap: 10,
  provincia: 2, iban: 50, referente_commerciale: 200, referente_email: 200,
  referente_telefono: 50, email_ufficio: 200, note: 20000
};
const RELATIONS = ['amministratore_id', 'comune_id', 'azienda_id'];
const CLIENT_TYPES = new Set(['azienda', 'privato', 'condominio', 'associazione',
  'comune', 'amministratore_condominio', 'scuola', 'struttura', 'luogo']);
const clientColumns = ['id', ...Object.keys(CLIENT_FIELDS), ...RELATIONS,
  'latitudine', 'longitudine', 'created_at', 'updated_at'].join(',');
const supplierColumns = ['id', ...Object.keys(SUPPLIER_FIELDS), 'attivo',
  'giorni_consegna', 'logo_url', 'created_at', 'updated_at'].join(',');
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function invalid(message, status = 400) {
  throw Object.assign(new Error(message), { status });
}

function validId(id) {
  if (typeof id !== 'string' || !uuid.test(id)) invalid('Identificativo non valido.');
  return id;
}

async function readAll(table, columns, ordering, filter = query => query) {
  const rows = [];
  const pageSize = 500;
  for (let offset = 0; ; offset += pageSize) {
    let query = filter(supabaseAdmin.from(table).select(columns));
    for (const column of ordering) query = query.order(column, { ascending: true });
    const page = unwrap(await query.range(offset, offset + pageSize - 1));
    rows.push(...page);
    if (page.length < pageSize) return rows;
  }
}

function textFields(input, fields) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) invalid('Dati anagrafici non validi.');
  const data = {};
  for (const [field, max] of Object.entries(fields)) {
    if (!Object.hasOwn(input, field)) continue;
    if (input[field] !== null && typeof input[field] !== 'string') invalid(`Campo ${field} non valido.`);
    const value = input[field]?.trim() || null;
    if (value && value.length > max) invalid(`Campo ${field}: massimo ${max} caratteri.`);
    if (value && (field.includes('email') || field.startsWith('pec')) &&
        !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value)) invalid(`Indirizzo ${field} non valido.`);
    data[field] = field.includes('provincia') ? value?.toUpperCase() || null : value;
  }
  return data;
}

async function clientInput(input, previous, id) {
  const data = textFields(input, CLIENT_FIELDS);
  const type = data.tipo_cliente ?? previous?.tipo_cliente;
  if (!CLIENT_TYPES.has(type)) invalid('Selezionare un tipo cliente valido.');
  data.tipo_cliente = type;
  if (type === 'privato') {
    data.ragione_sociale = [data.nome ?? previous?.nome, data.cognome ?? previous?.cognome]
      .filter(Boolean).join(' ').trim();
  }
  if (!(data.ragione_sociale ?? previous?.ragione_sociale)?.trim()) invalid('Il nome del cliente e obbligatorio.');
  for (const field of RELATIONS) {
    if (!Object.hasOwn(input, field)) continue;
    const target = input[field] === null || input[field] === '' ? null : validId(input[field]);
    if (target === id) invalid('Un cliente non puo essere collegato a se stesso.');
    if (target) {
      const related = unwrap(await supabaseAdmin.from('clients').select('id').eq('id', target).maybeSingle());
      if (!related) invalid('Il cliente collegato non esiste piu. Aggiornare la selezione.');
    }
    data[field] = target;
  }
  for (const [field, limit] of [['latitudine', 90], ['longitudine', 180]]) {
    if (!Object.hasOwn(input, field)) continue;
    const value = input[field];
    if (value !== null && (typeof value !== 'number' || !Number.isFinite(value) || Math.abs(value) > limit)) {
      invalid(`Valore ${field} non valido.`);
    }
    data[field] = value;
  }
  const merged = { ...previous, ...data };
  if ((merged.latitudine == null) !== (merged.longitudine == null)) invalid('Indicare entrambe le coordinate o nessuna.');
  if (type === 'condominio') {
    data.telefono = merged.telefono_amministratore || null;
    data.email = merged.email_amministratore || null;
    data.pec = merged.pec_amministratore || null;
  }
  return data;
}

function supplierInput(input, previous) {
  const data = textFields(input, SUPPLIER_FIELDS);
  if (!(data.ragione_sociale ?? previous?.ragione_sociale)?.trim()) invalid('La ragione sociale e obbligatoria.');
  if (Object.hasOwn(input, 'giorni_consegna')) {
    if (!Number.isInteger(input.giorni_consegna) || input.giorni_consegna < 0 || input.giorni_consegna > 3650) {
      invalid('I giorni di consegna devono essere un intero da 0 a 3650.');
    }
    data.giorni_consegna = input.giorni_consegna;
  }
  if (Object.hasOwn(input, 'attivo')) {
    if (typeof input.attivo !== 'boolean') invalid('Stato del fornitore non valido.');
    data.attivo = input.attivo;
  }
  return data;
}

function logoBytes(logo) {
  const types = { 'image/png': 'png', 'image/jpeg': 'jpg', 'image/webp': 'webp' };
  if (!logo || !types[logo.contentType] || typeof logo.base64 !== 'string' ||
      !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(logo.base64)) {
    invalid('Logo non valido: scegliere PNG, JPEG o WebP.');
  }
  const bytes = Buffer.from(logo.base64, 'base64');
  if (!bytes.length || bytes.length > 2 * 1024 * 1024) invalid('Il logo deve avere dimensione massima di 2 MB.');
  const valid = logo.contentType === 'image/png'
    ? bytes.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex'))
    : logo.contentType === 'image/jpeg' ? bytes.subarray(0, 3).equals(Buffer.from('ffd8ff', 'hex'))
      : bytes.toString('ascii', 0, 4) === 'RIFF' && bytes.toString('ascii', 8, 12) === 'WEBP';
  if (!valid) invalid('Il contenuto del logo non corrisponde al formato.');
  return { bytes, extension: types[logo.contentType] };
}

async function supplierProducts(id) {
  validId(id);
  const columns = 'id,prezzo_acquisto,codice_fornitore,principale,product:components!inner(id,nome,codice,barcode,descrizione,quantita_disponibile,unita_misura,categoria)';
  const rows = await readAll('component_fornitori', columns, ['id'],
    query => query.eq('fornitore_id', id).eq('attivo', true).eq('product.stato', 'attivo'));
  return rows.map(({ product, ...link }) => ({
    ...product, codice: link.codice_fornitore || product.codice,
    prezzo_acquisto: link.prezzo_acquisto ?? 0, principale: link.principale === true
  })).sort((a, b) => (a.nome || '').localeCompare(b.nome || '', 'it'));
}

export async function directoryAction(body, profile) {
  const { action, id, record, logo, removeLogo } = body;
  if (action === 'clients-list') {
    const records = await readAll('clients', clientColumns, ['ragione_sociale', 'id']);
    const countResult = await supabaseAdmin.from('tasks').select('id', { count: 'exact', head: true }).neq('stato', 'completato');
    unwrap(countResult);
    return { status: 200, body: { records, activeTasks: countResult.count } };
  }
  if (action === 'suppliers-list') {
    return { status: 200, body: { records: await readAll('fornitori', supplierColumns, ['ragione_sociale', 'id']) } };
  }
  if (action === 'supplier-products') return { status: 200, body: { products: await supplierProducts(id) } };
  const match = /^(clients|suppliers)-(create|update|delete)$/.exec(action || '');
  if (!match) return null;
  const [, kind, operation] = match;
  const table = kind === 'clients' ? 'clients' : 'fornitori';
  const columns = kind === 'clients' ? clientColumns : supplierColumns;
  const recordId = operation === 'create' ? randomUUID() : validId(id);
  const previous = operation === 'create' ? null :
    unwrap(await supabaseAdmin.from(table).select(columns).eq('id', recordId).maybeSingle());
  if (operation !== 'create' && !previous) invalid('Anagrafica non piu presente. Aggiornare l’elenco.', 404);
  if (operation === 'delete') {
    const deleted = unwrap(await supabaseAdmin.from(table).delete().eq('id', recordId).select('id'));
    if (deleted.length !== 1) invalid('Anagrafica non eliminata: aggiornare e riprovare.', 409);
    return { status: 200, body: { success: true } };
  }
  const data = kind === 'clients' ? await clientInput(record, previous, recordId) : supplierInput(record, previous);
  let uploadedPath;
  if (kind === 'suppliers') {
    if (logo && removeLogo) invalid('Non si puo caricare e rimuovere il logo insieme.');
    if (removeLogo === true) data.logo_url = null;
    if (logo) {
      const { bytes, extension } = logoBytes(logo);
      uploadedPath = `fornitore_${recordId}_${randomUUID()}.${extension}`;
      unwrap(await supabaseAdmin.storage.from('loghi-fornitori').upload(uploadedPath, bytes, {
        contentType: logo.contentType, upsert: false
      }));
      data.logo_url = supabaseAdmin.storage.from('loghi-fornitori').getPublicUrl(uploadedPath).data.publicUrl;
    }
    if (operation === 'create') data.created_by = profile.id;
  }
  try {
    const query = operation === 'create'
      ? supabaseAdmin.from(table).insert({ ...data, id: recordId })
      : supabaseAdmin.from(table).update(data).eq('id', recordId);
    const saved = unwrap(await query.select(columns).single());
    return { status: operation === 'create' ? 201 : 200, body: { record: saved } };
  } catch (error) {
    if (uploadedPath) {
      const cleanup = await supabaseAdmin.storage.from('loghi-fornitori').remove([uploadedPath]);
      if (cleanup.error) throw new Error(`${error.message} Pulizia del logo non riuscita: ${cleanup.error.message}`);
    }
    throw error;
  }
}
