import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import '../attendance-utils.js';

const source = await readFile(new URL('../Api/admin-app.js', import.meta.url), 'utf8');
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

async function fixture() {
  const state = { enabled: true, firstLogin: false, role: 'tecnico', records: [], reports: [], clients: [], users: [], tasks: [], assignments: [], components: [], products: [], quotes: [], blocks: [], attendance: [], daily: [], changes: [],
    vehicles: [], vehicleAssignments: [], maintenance: [], deadlines: [], documents: [], teamMembers: [],
    writes: [], reads: [], rpcCalls: [], rpcError: null, rpcData: null, fileCalls: [], files: new Map(), fileError: null, removeError: null,
    userQueries: [],
    beforeUpdate: null, failTable: null, adminRpcError: null };
  const backend = {
    createClient: (_url, _key, options) => ({
      from(table) {
        state.userQueries.push({ table, authorization: options.global.headers.Authorization });
        return backend.supabaseAdmin.from(table);
      },
      rpc: async (name, params) => {
        state.rpcCalls.push({ name, params, authorization: options.global.headers.Authorization });
        return { data: name === 'list_internal_threads' ? [] :
          ['propose_attendance_edit', 'propose_attendance_admin_operation'].includes(name) ? id(99) : state.rpcData, error: state.rpcError };
      },
      storage: { from: bucket => ({
        async upload(path, bytes, uploadOptions) {
          state.fileCalls.push({ op: 'upload', bucket, path, authorization: options.global.headers.Authorization });
          if (state.fileError) return { error: state.fileError };
          state.files.set(path, new Blob([bytes], { type: uploadOptions.contentType }));
          return { data: { path }, error: null };
        },
        async download(path) {
          state.fileCalls.push({ op: 'download', bucket, path, authorization: options.global.headers.Authorization });
          return state.files.has(path) ? { data: state.files.get(path), error: null } : { data: null, error: new Error('not found') };
        },
        async remove(paths) {
          state.fileCalls.push({ op: 'remove', bucket, paths, authorization: options.global.headers.Authorization });
          if (state.fileError || state.removeError) return { error: state.fileError || state.removeError };
          const removed = paths.filter(path => state.files.delete(path)).map(name => ({ name }));
          return { data: removed, error: null };
        }
      }) }
    }),
    authenticate: async () => ({ id: 'auth' }),
    getProfile: async () => ({ id: id(1), stato: 'attivo', ruolo: state.role, first_login: state.firstLogin }),
    sendError: (res, status, message, code) => res.status(status).json({ error: message, code }),
    unwrap: ({ data, error }) => { if (error) throw error; return data; },
    supabaseAdmin: {
      async rpc(name, params) {
        state.rpcCalls.push({ name, params });
        if (state.adminRpcError) return { data: null, error: state.adminRpcError };
        const row = state.attendance.find(item => item.id === params.p_id);
        return { data: row ? { ...row, ...params.p_values } : null, error: null };
      },
      from(table) {
        const filters = [], ordering = [];
        let update, insert, deleting = false, start = 0, end = Infinity, single = false;
        const q = {
          select(columns) { state.reads.push({ table, columns }); return this; },
          update(values) { update = values; return this; },
          insert(values) { insert = values; return this; },
          delete() { deleting = true; return this; },
          eq(key, value) { filters.push(row => row[key] === value); return this; },
          neq(key, value) { filters.push(row => row[key] != null && row[key] !== value); return this; },
          is(key, value) { filters.push(row => row[key] == null && value === null); return this; },
          not(key, operator, value) { filters.push(row => row[key] != null && row[key] !== (value === 'false' ? false : value)); return this; },
          in(key, values) { filters.push(row => values.includes(row[key])); return this; },
          gte(key, value) { filters.push(row => row[key] != null && row[key] >= value); return this; },
          lte(key, value) { filters.push(row => row[key] != null && row[key] <= value); return this; },
          or(expression) {
            const match = /^data\.gte\.(\d{4}-\d{2}-\d{2}),data_uscita\.gte\.(\d{4}-\d{2}-\d{2})$/.exec(expression);
            assert.ok(match);
            filters.push(row => row.data >= match[1] || (row.data_uscita != null && row.data_uscita >= match[2]));
            return this;
          },
          order(key) { ordering.push(key); return this; },
          range(a, b) { start = a; end = b; return this; },
          maybeSingle() { single = true; return this; },
          then(resolve, reject) {
            if (update && state.beforeUpdate) state.beforeUpdate();
            if (state.failTable === table) return Promise.resolve({ data: null, error: new Error('read failed') }).then(resolve, reject);
            const input = table === 'admin_app_access' ? [{ enabled: state.enabled, user_id: id(1) }]
              : table === 'requests' ? state.records : table === 'tasks' ? state.tasks
              : table === 'task_assignments' ? state.assignments : table === 'task_components' ? state.components
              : table === 'components' ? state.products
              : table === 'preventivi' ? state.quotes
              : table === 'team_members' ? state.teamMembers
              : table === 'giorni_bloccati' ? state.blocks
              : table === 'timbrature' ? state.attendance : table === 'timbrature_giornaliere' ? state.daily
              : table === 'timbrature_modifiche' ? state.changes
              : table === 'vehicles' ? state.vehicles : table === 'vehicle_assignments' ? state.vehicleAssignments
              : table === 'vehicle_maintenance' ? state.maintenance : table === 'v_upcoming_deadlines' ? state.deadlines
              : table === 'vehicle_documents' ? state.documents
              : table === 'relazioni_tecniche' ? state.reports : table === 'clients' ? state.clients : state.users;
            const rows = input.filter(row => filters.every(f => f(row)));
            if (insert) {
              if (table === 'timbrature' && input.some(row => row.id === insert.id))
                return Promise.resolve({ data: null, error: { code: '23505', message: 'duplicate id' } }).then(resolve, reject);
              if (table === 'vehicles' && input.some(row => row.id === insert.id || row.targa === insert.targa))
                return Promise.resolve({ data: null, error: { code: '23505', message: 'duplicate vehicle' } }).then(resolve, reject);
              if (table === 'vehicle_maintenance' && input.some(row => row.id === insert.id))
                return Promise.resolve({ data: null, error: { code: '23505', message: 'duplicate maintenance' } }).then(resolve, reject);
              const record = { ...insert, id: insert.id ?? id(99), numero: 1, updated_at: '2026-01-01T10:00:00Z' };
              input.push(record);
              rows.splice(0, rows.length, record);
              state.writes.push({ values: insert, count: 1 });
            }

            if (update) {
              rows.forEach(row => Object.assign(row, update));
              state.writes.push({ values: update, count: rows.length });
            }
            if (deleting) {
              rows.forEach(row => input.splice(input.indexOf(row), 1));
              state.writes.push({ deleted: rows.length });
            }
            rows.sort((a, b) => {
              for (const key of ordering) {
                const result = String(a[key]).localeCompare(String(b[key]));
                if (result) return result;
              }
              return 0;
            });

            return Promise.resolve({ data: single ? rows[0] ?? null : rows.slice(start, end + 1), error: null }).then(resolve, reject);
          }
        };
        return q;
      }
    }
  };
  const key = `__requests${crypto.randomUUID().replaceAll('-', '')}`;
  globalThis[key] = backend;
  const executable = source.replace("import { createClient } from '@supabase/supabase-js';", '')
    .replace("import '../attendance-utils.js';", '')
    .replace(/import \{ (\w+) \} from '\.\/admin-warehouse-[^']+\.js';/g, 'const $1 = async () => null;')
    .replace(/import \{\s*authenticate,[\s\S]*?\} from '\.\/admin-users\.js';/,
      `const { ${Object.keys(backend).join(',')} } = globalThis.${key};`);
  const { default: handler } = await import(`data:text/javascript;base64,${Buffer.from(executable).toString('base64')}`);
  delete globalThis[key];
  return {
    state,
    async request(body) {
      const response = { statusCode: 0, setHeader() {}, status(status) { this.statusCode = status; return this; },
        json(data) { this.body = data; return this; } };
      await handler({ method: 'POST', headers: { authorization: 'Bearer test' }, body }, response);
      return response;
    }
  };
}

test('Old admin apps must update before submitting attendance proposals', async () => {
  const { state, request } = await fixture();
  for (const action of ['hours-create', 'hours-edit', 'hours-delete', 'hours-decide']) {
    const response = await request({ action });
    assert.equal(response.statusCode, 409);
    assert.match(response.body.error, /Aggiorna l’app amministratori/);
  }
  assert.equal(state.rpcCalls.length, 0);
  assert.equal(state.writes.length, 0);
});

test('Hours edit preserves legacy timestamps and break deductions for metadata-only changes', async () => {
  const { state, request } = await fixture();
  const original = { id: id(2), user_id: id(3), data: '2026-10-25', data_uscita: '2026-10-25',
    ora_ingresso: '08:00:15', ora_uscita: '17:00:45', pausa_inizio: null, pausa_fine: null,
    pausa_minuti: 60, note: 'prima', tipo: 'normale', updated_at: '2026-11-25T10:00:00Z' };
  state.attendance = [original];
  const body = { action: 'hours-edit', attendance_consent_version: 1, id: id(2), expected_updated_at: original.updated_at, data: original.data,
    data_uscita: original.data_uscita, ora_ingresso: '08:00', ora_uscita: '17:00', pausa_inizio: '',
    pausa_fine: '', remove_break: false, tipo: 'normale', note: 'dopo', motivo: 'Correzione' };
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  state.role = 'tecnico';
  assert.equal((await request({ ...body, motivo: '' })).statusCode, 400);
  const edited = await request(body);
  assert.equal(edited.statusCode, 200);
  assert.deepEqual(state.rpcCalls[0].params.p_values, { tipo: 'normale', note: 'dopo' });
  assert.equal(state.rpcCalls[0].name, 'propose_attendance_edit');
  assert.equal(state.rpcCalls[0].authorization, 'Bearer test');
  assert.equal(state.rpcCalls[0].params.p_attendance_id, id(2));
  assert.equal(edited.body.proposal_id, id(99));
  assert.equal(state.attendance[0].note, 'prima');
  const cleared = await request({ ...body, remove_break: true });
  assert.equal(cleared.statusCode, 200);
  assert.equal(state.rpcCalls[1].params.p_values.pausa_minuti, 0);
  const night = await request({ ...body, data: '2026-03-28', data_uscita: '',
    ora_ingresso: '22:00', ora_uscita: '06:00', pausa_inizio: '23:30', pausa_fine: '00:30' });
  assert.equal(night.statusCode, 200);
  const patch = state.rpcCalls[2].params.p_values;
  assert.equal(patch.data_uscita, '2026-03-29');
  assert.equal(patch.ingresso_at, '2026-03-28T21:00:00.000Z');
  assert.equal(patch.uscita_at, '2026-03-29T04:00:00.000Z');
  assert.equal(patch.pausa_minuti, 60);
  assert.equal((await request({ ...body, data: '2026-03-29', data_uscita: '',
    ora_ingresso: '02:30', ora_uscita: '06:00' })).statusCode, 400);
  state.rpcError = { code: '40001', message: 'stale' };
  assert.equal((await request(body)).statusCode, 409);
  assert.equal((await request({ ...body, ora_uscita: 'xx' })).statusCode, 400);
});

test('Hours live loads old open shifts and calendar absences, rejecting access and failed reads', async () => {
  const { state, request } = await fixture();
  const today = globalThis.AttendanceUtils.dateKey();
  state.users = [{ id: id(1), nome: 'Anna', cognome: 'Rossi', ruolo: 'dipendente' },
    { id: id(2), nome: 'Mario', cognome: 'Bianchi', ruolo: 'tecnico' },
    { id: id(3), nome: 'Other', cognome: 'User', ruolo: 'esterno' }];
  state.attendance = [
    { id: id(4), user_id: id(1), data: '2020-01-01', ora_ingresso: '08:00:00', ora_uscita: null, stato: 'approved' },
    { id: id(5), user_id: id(1), data: '2020-01-02', ora_ingresso: '08:00:00', ora_uscita: null, stato: 'approved' },
    { id: id(6), user_id: id(2), data: today, ora_ingresso: '08:00:00', ora_uscita: '09:00:00', stato: 'rejected' }
  ];
  state.blocks = [{ id: id(7), data_inizio: today, data_fine: today, user_ids: [id(1)], motivo: 'Ferie' }];
  state.role = 'dipendente';
  assert.equal((await request({ action: 'hours-live' })).statusCode, 403);
  state.role = 'tecnico';
  const result = await request({ action: 'hours-live' });
  assert.equal(result.statusCode, 200);
  assert.equal(result.body.employees.length, 2);
  const anna = result.body.employees.find(item => item.user.id === id(1));
  assert.equal(anna.openCount, 2);
  assert.equal(anna.row.id, id(5));
  assert.equal(anna.needsReview, true);
  assert.equal(anna.absence.tipo, 'Ferie');
  assert.equal(result.body.employees.find(item => item.user.id === id(2)).row, null);
  state.failTable = 'giorni_bloccati';
  assert.equal((await request({ action: 'hours-live' })).statusCode, 500);
});

test('Hours export uses daily hours and shared night calculations and excludes rejected records', async () => {
  const { state, request } = await fixture();
  state.daily = [
    { id: id(2), user_id: id(1), giorno: '2026-11-25', data: '2026-11-25', data_uscita: '2026-11-26',
      ingresso_at: '2026-11-25T21:00:00Z', uscita_at: '2026-11-26T05:00:00Z',
      ora_ingresso: '22:00:00', ora_uscita: '06:00:00', calcolo_versione: 2,
      ore_giornaliere: 2, tipo: 'normale', stato: 'approved', note: 'test' },
    { id: id(3), user_id: id(1), giorno: '2026-11-25', data: '2026-11-25',
      ore_giornaliere: 1, tipo: 'normale', stato: 'rejected' },
    { id: id(4), user_id: id(1), giorno: '2026-11-25', data: '2026-11-25',
      ora_ingresso: '09:00:00', ore_giornaliere: null, tipo: 'normale', stato: 'pending' }
  ];
  state.users = [{ id: id(1), nome: 'Anna', cognome: 'Rossi', ruolo: 'tecnico', stato: 'attivo' }];
  const body = { action: 'hours-export', start: '2026-11-25', end: '2026-11-25' };
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  state.role = 'titolare';
  assert.equal((await request(body)).statusCode, 403);
  state.role = 'tecnico';
  const result = await request(body);
  assert.equal(result.statusCode, 200);
  assert.equal(result.body.rows.length, 2);
  assert.equal(result.body.rows[0].ore_notturne_giorno, 2);
  assert.equal(result.body.rows[0].ore, 2);
  assert.equal(result.body.rows[1].ore_notturne_giorno, null);
  assert.equal(result.body.users[0].nome, 'Anna');
  assert.equal((await request({ ...body, start: '2026-11-26' })).statusCode, 400);
});

test('Vehicle document reads use authenticated storage and reject untrusted paths and roles', async () => {
  const { state, request } = await fixture();
  const path = `${id(2)}/example.pdf`;
  state.documents = [{ id: id(7), vehicle_id: id(2), nome_file: 'example.pdf', mime_type: 'application/pdf',
    url_file: `https://hrqhckksrunniqnzqogk.supabase.co/storage/v1/object/public/vehicle-documents/${path}` }];
  state.files.set(path, new Blob([Buffer.from('test')], { type: 'application/pdf' }));
  const body = { action: 'vehicles-read-document', id: id(7), vehicle_id: id(2), offset: 0 };
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  assert.equal(state.fileCalls.length, 0);
  state.role = 'tecnico';
  const response = await request(body);
  assert.equal(Buffer.from(response.body.data, 'base64').toString(), 'test');
  assert.equal(response.body.mime_type, 'application/pdf');
  assert.equal(response.body.sha256, '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08');
  assert.equal(state.fileCalls[0].authorization, 'Bearer test');
  state.documents[0].url_file = 'https://example.com/storage/v1/object/public/vehicle-documents/other.pdf';
  assert.equal((await request(body)).statusCode, 400);
  assert.equal(state.fileCalls.length, 1);
  assert.equal((await request({ ...body, vehicle_id: id(3) })).statusCode, 404);
  state.documents[0].url_file = `https://hrqhckksrunniqnzqogk.supabase.co/storage/v1/object/public/vehicle-documents/${path}`;
  assert.equal((await request({ ...body, offset: 4 })).statusCode, 400);
  state.documents[0].mime_type = 'application/octet-stream';
  assert.equal((await request(body)).statusCode, 400);
  state.documents[0].mime_type = 'application/pdf';
  state.files.set(path, new Blob([Buffer.alloc(10 * 1024 * 1024 + 1)]));
  assert.equal((await request(body)).statusCode, 400);
});

test('Vehicle maintenance validates input, authorizes office users, and rejects duplicate retries', async () => {
  const { state, request } = await fixture();
  const body = { action: 'vehicles-add-maintenance', id: id(7), vehicle_id: id(2),
    tipo: 'tagliando', data_intervento: '2026-11-25', descrizione: 'Tagliando',
    officina: '', referente: '', telefono_officina: '', numero_fattura: '', note: '',
    prossima_manutenzione_data: '', km_intervento: '0', prossima_manutenzione_km: '50000',
    costo_manodopera: '50.20', costo_ricambi: '20', costo_totale: '70.20' };
  assert.equal((await request({ ...body, data_intervento: '2026-02-30' })).statusCode, 400);
  assert.equal((await request({ ...body, costo_totale: '-5' })).statusCode, 400);
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  state.role = 'tecnico';
  const saved = await request(body);
  assert.equal(saved.body.record.costo_totale, '70.20');
  assert.equal(saved.body.record.km_intervento, 0);
  assert.equal((await request(body)).statusCode, 409);
  assert.equal(state.maintenance.length, 1);
});

test('Vehicle save validates data, preserves status on edit, and rejects concurrent edits and duplicates', async () => {
  const { state, request } = await fixture();
  const vehicle = { nome: 'furgone', targa: 'ab123cd', tipo: 'furgone', marca: '', modello: '',
    proprieta: 'aziendale', azienda_noleggio: '', note_noleggio: '', costo_giornaliero: '',
    data_inizio_noleggio: '', data_fine_noleggio: '', data_scadenza_assicurazione: '',
    data_scadenza_revisione: '', data_scadenza_bollo: '', data_ultimo_tagliando: '', data_ultima_revisione: '',
    km_attuali: '0', ultimo_tagliando_km: '', prossimo_tagliando_km: '' };
  const body = { action: 'vehicles-save', id: id(2), creating: true, vehicle };
  assert.equal((await request({ ...body, vehicle: { ...vehicle, km_attuali: '-1' } })).statusCode, 400);
  assert.equal((await request({ ...body, vehicle: { ...vehicle, data_scadenza_bollo: '2026-02-30' } })).statusCode, 400);
  assert.equal((await request({ ...body, vehicle: { ...vehicle, proprieta: 'noleggio',
    data_inizio_noleggio: '2026-12-10', data_fine_noleggio: '2026-12-09' } })).statusCode, 400);
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  state.role = 'tecnico';
  state.enabled = false;
  assert.equal((await request(body)).body.code, 'ADMIN_APP_ACCESS_DENIED');
  state.enabled = true;
  const created = await request(body);
  assert.equal(created.body.record.targa, 'AB123CD');
  assert.equal(created.body.record.km_attuali, 0);
  assert.equal((await request(body)).statusCode, 409);
  state.vehicles[0].stato = 'in_uso';
  const edit = { ...body, creating: false, expected_updated_at: '2026-01-01T10:00:00Z',
    vehicle: { ...vehicle, nome: 'furgone aggiornato' } };
  assert.equal((await request({ ...edit, expected_updated_at: '2026-01-02T10:00:00Z' })).statusCode, 409);
  assert.equal(state.vehicles[0].nome, 'FURGONE');
  const saved = await request(edit);
  assert.equal(saved.body.record.stato, 'in_uso');
  assert.equal(saved.body.record.nome, 'FURGONE AGGIORNATO');
});

test('Vehicles checks office access, reads history and details, and only completes unchanged active assignments', async () => {
  const { state, request } = await fixture();
  const updated = '2026-11-25T10:00:00Z';
  state.vehicles = [{ id: id(2), nome: 'Furgone' }];
  state.vehicleAssignments = [{ id: id(3), vehicle_id: id(2), user_id: id(4), stato: 'attiva',
    data_inizio: '2026-11-01', updated_at: updated }];
  state.maintenance = [{ id: id(5), vehicle_id: id(2), data_intervento: '2026-11-02' }];
  state.documents = [{ id: id(6), vehicle_id: id(2), created_at: updated }];
  const load = { action: 'vehicles-load' };
  const detail = { action: 'vehicles-detail', id: id(2) };
  const complete = { action: 'vehicles-complete-assignment', id: id(3), expected_updated_at: updated };
  state.role = 'dipendente';
  assert.equal((await request(load)).statusCode, 403);
  assert.equal((await request(detail)).statusCode, 403);
  assert.equal((await request(complete)).statusCode, 403);
  state.role = 'tecnico';
  state.enabled = false;
  assert.equal((await request(load)).body.code, 'ADMIN_APP_ACCESS_DENIED');
  state.enabled = true;
  assert.equal((await request(load)).body.assignments.length, 1);
  const details = await request(detail);
  assert.equal(details.body.maintenance.length, 1);
  assert.equal(details.body.documents.length, 1);
  assert.equal((await request({ ...complete, expected_updated_at: '2026-11-24T10:00:00Z' })).statusCode, 409);
  assert.equal(state.vehicleAssignments[0].stato, 'attiva');
  const result = await request(complete);
  assert.equal(result.body.record.stato, 'completata');
  assert.equal(result.body.record.data_fine, globalThis.AttendanceUtils.dateKey());
  assert.equal((await request(complete)).statusCode, 409);
  state.failTable = 'vehicle_documents';
  assert.equal((await request(detail)).statusCode, 500);
});

test('Vehicle assignment edits validate dates and reject stale updates', async () => {
  const { state, request } = await fixture();
  const updated = '2026-11-25T10:00:00Z';
  state.vehicleAssignments = [{ id: id(3), stato: 'attiva', updated_at: updated, data_inizio: '2026-11-25' }];
  const edit = { action: 'vehicles-edit-assignment', id: id(3), expected_updated_at: updated,
    data_inizio: '2026-11-25', data_fine: '2026-11-26', ora_inizio: '08:30:25',
    ora_fine: '09:00', stato: 'completata', note: 'Fatto' };
  assert.equal((await request({ ...edit, data_fine: '2026-11-24' })).statusCode, 400);
  assert.equal((await request({ ...edit, data_fine: '' })).statusCode, 400);
  assert.equal((await request({ ...edit, expected_updated_at: '2026-11-24T10:00:00Z' })).statusCode, 409);
  assert.equal(state.vehicleAssignments[0].stato, 'attiva');
  const saved = await request(edit);
  assert.equal(saved.body.record.ora_inizio, '08:30:25');
  assert.equal(saved.body.record.stato, 'completata');
});

test('Manual attendance uses Rome timestamps, validates input and preserves caller identity', async () => {
  const { state, request } = await fixture();
  const body = { action: 'hours-create', attendance_consent_version: 1, id: id(30), user_id: id(2), data: '2026-10-24', data_uscita: '',
    ora_ingresso: '22:00', ora_uscita: '06:00', tipo: 'normale', motivo: 'Recupero', note: '' };
  assert.equal((await request({ ...body, motivo: ' ' })).statusCode, 400);
  assert.equal((await request({ ...body, ora_ingresso: '25:00' })).statusCode, 400);
  assert.equal((await request({ ...body, data: '2026-03-29', ora_ingresso: '02:30' })).statusCode, 400);
  state.firstLogin = true;
  assert.equal((await request(body)).body.code, 'PASSWORD_CHANGE_REQUIRED');
  state.firstLogin = false;
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  assert.equal(state.writes.length, 0);
  state.role = 'segreteria';
  const result = await request(body);
  assert.equal(result.statusCode, 200);
  assert.equal(result.body.proposal_id, id(99));
  const proposal = state.rpcCalls.at(-1);
  assert.equal(proposal.name, 'propose_attendance_admin_operation');
  assert.equal(proposal.authorization, 'Bearer test');
  assert.equal(proposal.params.p_kind, 'create');
  assert.equal(proposal.params.p_values.data_uscita, '2026-10-25');
  assert.equal((Date.parse(proposal.params.p_values.uscita_at) - Date.parse(proposal.params.p_values.ingresso_at)) / 3600000, 9);
  assert.equal(state.attendance.length, 0);
  state.rpcError = { code: '23505', message: 'Proposta già presente' };
  assert.equal((await request(body)).statusCode, 409);
  state.rpcError = null;
  const open = await request({ ...body, id: id(31), ora_uscita: '' });
  assert.equal(open.statusCode, 200);
  assert.equal(state.rpcCalls.at(-1).params.p_values.uscita_at, null);
});

test('Attendance history and deletion require access and deletion rejects a stale record', async () => {
  const { state, request } = await fixture();
  const updated = '2026-11-25T10:00:00Z';
  state.attendance = [{ id: id(10), updated_at: updated }];
  state.changes = [
    { id: id(12), timbratura_id: id(10), created_at: updated, campo_modificato: 'note' },
    { id: id(13), timbratura_id: id(11), created_at: updated, campo_modificato: 'tipo' }
  ];
  const history = { action: 'hours-history', id: id(10) };
  const deletion = { action: 'hours-delete', attendance_consent_version: 1, id: id(10), expected_updated_at: updated, reason: 'Turno errato' };
  state.role = 'dipendente';
  assert.equal((await request(history)).statusCode, 403);
  assert.equal((await request(deletion)).statusCode, 403);
  state.role = 'tecnico';
  state.enabled = false;
  assert.equal((await request(deletion)).body.code, 'ADMIN_APP_ACCESS_DENIED');
  state.enabled = true;
  assert.deepEqual((await request(history)).body.changes.map(row => row.id), [id(12)]);
  state.rpcError = { code: '40001', message: 'Timbratura cambiata' };
  assert.equal((await request({ ...deletion, expected_updated_at: '2026-11-24T10:00:00Z' })).statusCode, 409);
  state.rpcError = null;
  assert.equal(state.attendance.length, 1);
  assert.equal((await request(deletion)).body.proposal_id, id(99));
  assert.equal(state.rpcCalls.at(-1).params.p_kind, 'delete');
  assert.equal(state.attendance.length, 1);
  state.failTable = 'timbrature_modifiche';
  assert.equal((await request(history)).statusCode, 500);
});

test('Hours loads overnight intervals and daily totals; decisions require office role and unchanged pending state', async () => {
  const { state, request } = await fixture();
  const updated = '2026-12-01T10:00:00Z';
  state.attendance = [
    { id: id(10), user_id: id(2), data: '2026-11-30', data_uscita: '2026-12-01', stato: 'approved', created_at: updated, updated_at: updated },
    { id: id(11), user_id: id(2), data: '2026-10-01', stato: 'pending', created_at: updated, updated_at: updated }
  ];
  state.daily = [{ id: id(10), user_id: id(2), giorno: '2026-12-01', stato: 'approved', ore_giornaliere: 3 }];
  const load = { action: 'hours-load', start: '2026-12-01', end: '2026-12-31' };
  const result = await request(load);
  assert.equal(result.statusCode, 200);
  assert.deepEqual(result.body.records.map(row => row.id), [id(10)]);
  assert.equal(result.body.daily[0].ore_giornaliere, 3);
  assert.deepEqual(result.body.pending.map(row => row.id), [id(11)]);
  assert.equal((await request({ ...load, start: '2026-02-30' })).statusCode, 400);
  const decide = { action: 'hours-decide', attendance_consent_version: 1, id: id(11), decision: 'rejected', reason: ' motivo ', expected_updated_at: updated };
  state.role = 'dipendente';
  assert.equal((await request(load)).statusCode, 403);
  assert.equal((await request(decide)).statusCode, 403);
  assert.equal(state.writes.length, 0);
  state.role = 'tecnico';
  state.enabled = false;
  assert.equal((await request(decide)).body.code, 'ADMIN_APP_ACCESS_DENIED');
  state.enabled = true;
  state.rpcError = { code: '40001', message: 'Timbratura cambiata' };
  assert.equal((await request({ ...decide, expected_updated_at: '2026-12-02T10:00:00Z' })).statusCode, 409);
  state.rpcError = null;
  const saved = await request(decide);
  assert.equal(saved.statusCode, 200);
  assert.equal(saved.body.proposal_id, id(99));
  assert.equal(state.rpcCalls.at(-1).params.p_values.stato, 'rejected');
  assert.equal(state.rpcCalls.at(-1).params.p_reason, 'motivo');
  assert.equal(state.attendance.find(row => row.id === id(11)).stato, 'pending');
});

test('Calendar returns visible dated work and merges employee and team assignments', async () => {
  const { state, request } = await fixture();
  state.tasks = [
    { id: id(10), titolo: 'Intervento', scadenza: '2026-12-10', visibile: true, assigned_user_id: id(1), assigned_team_id: id(5) },
    { id: id(11), titolo: 'Standby', scadenza: '2026-12-10', visibile: false },
    { id: id(12), titolo: 'Senza data', scadenza: null, visibile: true }
  ];
  state.assignments = [{ id: id(20), task_id: id(10), user_id: id(2) }, { id: id(21), task_id: id(10), user_id: id(1) }];
  state.teamMembers = [{ team_id: id(5), user_id: id(3) }];
  const result = await request({ action: 'calendar-load' });
  assert.equal(result.statusCode, 200);
  assert.equal(result.body.tasks.length, 1);
  assert.deepEqual(result.body.tasks[0].assigned_ids, [id(1), id(2), id(3)]);
  state.failTable = 'team_members';
  assert.equal((await request({ action: 'calendar-load' })).statusCode, 500);
});

test('Task creation options and RPC enforce access and preserve caller identity', async () => {
  const { state, request } = await fixture();
  state.clients = [{ id: id(3), ragione_sociale: 'Cliente' }];
  state.products = [{ id: id(4), nome: 'Cavo', deleted_at: null },
    { id: id(8), nome: 'Eliminato', deleted_at: '2026-01-01' }];
  state.quotes = [{ id: id(10), cliente_id: id(3), stato: 'accettato' },
    { id: id(11), cliente_id: id(3), stato: 'rifiutato' }];
  state.role = 'dipendente';
  assert.equal((await request({ action: 'tasks-create-options' })).statusCode, 403);
  assert.equal((await request({ action: 'tasks-create', id: id(5), data: {} })).statusCode, 403);
  state.role = 'tecnico';
  const options = await request({ action: 'tasks-create-options' });
  assert.equal(options.statusCode, 200);
  assert.deepEqual(options.body.products.map(row => row.id), [id(4)]);
  assert.deepEqual(options.body.quotes.map(row => row.id), [id(10)]);
  assert.equal((await request({ action: 'tasks-create', id: id(5), data: [] })).statusCode, 400);
  state.rpcData = { id: id(5), titolo: 'Intervento' };
  const data = { titolo: 'Intervento' };
  const result = await request({ action: 'tasks-create', id: id(5), data });
  assert.equal(result.statusCode, 200);
  assert.deepEqual(state.rpcCalls.at(-1), {
    name: 'admin_create_task', params: { p_id: id(5), p_data: data }, authorization: 'Bearer test'
  });
  state.rpcError = { code: '42501', message: 'Accesso negato' };
  assert.equal((await request({ action: 'tasks-create', id: id(5), data })).statusCode, 403);
  state.enabled = false;
  assert.equal((await request({ action: 'tasks-create-options' })).statusCode, 403);
});

test('Work list includes undated and standby tasks, pages results and enforces office access', async () => {
  const { state, request } = await fixture();
  state.tasks = Array.from({ length: 501 }, (_, n) => ({
    id: id(n + 10), titolo: `Lavorazione ${n}`, scadenza: n === 0 ? null : '2026-12-10',
    visibile: n !== 1, assigned_user_id: id(1), assigned_team_id: n === 0 ? id(5) : null
  }));
  state.assignments = [{ id: id(700), task_id: id(10), user_id: id(2) }];
  state.teamMembers = [{ team_id: id(5), user_id: id(3) }];
  state.components = [{ id: id(701), task_id: id(10), component_id: id(702), quantita: 2,
    components: { id: id(702), nome: 'Cavo', unita_misura: 'm' } }];
  state.role = 'dipendente';
  assert.equal((await request({ action: 'tasks-load' })).statusCode, 403);
  assert.equal(state.reads.filter(read => read.table === 'tasks').length, 0);
  state.role = 'tecnico';
  const result = await request({ action: 'tasks-load' });
  assert.equal(result.statusCode, 200);
  assert.equal(result.body.tasks.length, 501);
  assert.equal(result.body.tasks.find(task => task.id === id(10)).scadenza, null);
  assert.equal(result.body.tasks.find(task => task.id === id(11)).visibile, false);
  assert.deepEqual(result.body.tasks.find(task => task.id === id(10)).assigned_ids, [id(1), id(2), id(3)]);
  assert.equal(result.body.tasks.find(task => task.id === id(10)).materials[0].components.nome, 'Cavo');
  assert.deepEqual(result.body.tasks.find(task => task.id === id(11)).materials, []);
  assert.ok(state.reads.filter(read => read.table === 'task_assignments').length >= 6);
  state.failTable = 'task_assignments';
  assert.equal((await request({ action: 'tasks-load' })).statusCode, 500);
  state.failTable = 'task_components';
  assert.equal((await request({ action: 'tasks-load' })).statusCode, 500);
});

test('Calendar task edit preserves scheduling and assignments and rejects unauthorized or stale edits', async () => {
  const { state, request } = await fixture();
  const original = { id: id(10), titolo: 'Prima', descrizione: 'Nota', priorita: 'media', stato: 'in_corso',
    scadenza: '2026-12-10', giornate_json: [{ data: '2026-12-08' }], assigned_user_id: id(2),
    updated_at: '2026-11-25T10:00:00Z' };
  state.tasks = [original];
  const body = { action: 'calendar-task-edit', id: id(10), expected_updated_at: original.updated_at,
    titolo: '  Nuovo  ', descrizione: '  Dopo  ', priorita: 'alta', stato: 'completato',
    scadenza: '2026-12-31', assigned_user_id: id(3) };
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  state.role = 'tecnico';
  assert.equal((await request({ ...body, titolo: ' ' })).statusCode, 400);
  assert.equal((await request({ ...body, priorita: 'urgente' })).statusCode, 400);
  state.enabled = false;
  assert.equal((await request(body)).statusCode, 403);
  state.enabled = true;
  const saved = await request(body);
  assert.equal(saved.statusCode, 200);
  assert.deepEqual(state.writes[0].values, { titolo: 'Nuovo', descrizione: 'Dopo', priorita: 'alta' });
  assert.equal(original.stato, 'in_corso');
  assert.equal(original.scadenza, '2026-12-10');
  assert.equal(original.assigned_user_id, id(2));
  assert.deepEqual(original.giornate_json, [{ data: '2026-12-08' }]);
  state.beforeUpdate = () => { original.updated_at = '2026-11-26T10:00:00Z'; };
  assert.equal((await request({ ...body, titolo: 'Perso' })).statusCode, 409);
  assert.equal(original.titolo, 'Nuovo');
});

test('Task standby changes are authorized, conditional and preserve other task fields', async () => {
  const { state, request } = await fixture();
  const timestamp = '2026-11-25T10:00:00Z';
  const task = { id: id(10), titolo: 'Intervento', stato: 'in_corso', scadenza: '2026-12-10', visibile: null, updated_at: timestamp };
  state.tasks = [task];
  const body = { action: 'tasks-visibility', id: task.id, expected_updated_at: timestamp, expected_visibility: null, visible: false };
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  state.role = 'tecnico';
  assert.equal((await request({ ...body, visible: true })).statusCode, 400);
  assert.equal((await request(body)).statusCode, 200);
  assert.equal(task.visibile, false);
  assert.equal(task.stato, 'in_corso');
  assert.equal(task.scadenza, '2026-12-10');
  assert.equal((await request(body)).statusCode, 409);
  assert.equal((await request({ ...body, expected_visibility: false, visible: true })).statusCode, 200);
  assert.equal(task.visibile, true);
  task.updated_at = '2026-11-26T10:00:00Z';
  assert.equal((await request({ ...body, expected_visibility: true })).statusCode, 409);
  assert.equal(task.visibile, true);
});

test('Task completion uses the caller identity and rejects stale changes and reopening', async () => {
  const { state, request } = await fixture();
  const task = { id: id(10), titolo: 'Intervento', stato: 'in_corso', updated_at: '2026-11-25T10:00:00Z' };
  state.tasks = [task];
  const body = { action: 'tasks-status', id: task.id, expected_updated_at: task.updated_at,
    expected_state: 'in_corso', state: 'completato' };
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  assert.equal(state.userQueries.length, 0);
  state.role = 'tecnico';
  assert.equal((await request({ ...body, state: 'annullato' })).statusCode, 400);
  assert.equal((await request(body)).statusCode, 200);
  assert.equal(task.stato, 'completato');
  assert.deepEqual(state.userQueries[0], { table: 'tasks', authorization: 'Bearer test' });
  assert.deepEqual(state.writes[0].values, { stato: 'completato' });
  assert.equal((await request(body)).statusCode, 409);
  assert.equal((await request({ ...body, expected_state: 'completato', state: 'da_fare' })).statusCode, 400);
  assert.equal(task.stato, 'completato');
});

test('Task dates preserve detailed daily schedules and reject invalid or concurrent changes', async () => {
  const { state, request } = await fixture();
  const task = { id: id(10), stato: 'da_fare', updated_at: '2026-11-25T10:00:00Z', giornate_json: null,
    data_inizio: null, scadenza: null, ora_inizio: '08:00' };
  state.tasks = [task];
  const body = { action: 'tasks-dates', id: task.id, expected_updated_at: task.updated_at,
    data_inizio: '2026-12-01', scadenza: '2026-12-03' };
  assert.equal((await request({ ...body, data_inizio: '2026-12-04' })).statusCode, 400);
  assert.equal((await request({ ...body, scadenza: null })).statusCode, 400);
  state.role = 'dipendente';
  assert.equal((await request(body)).statusCode, 403);
  state.role = 'tecnico';
  assert.equal((await request(body)).statusCode, 200);
  assert.equal(task.scadenza, '2026-12-03');
  assert.equal(task.ora_inizio, '08:00');
  assert.equal(state.userQueries[0].authorization, 'Bearer test');
  task.giornate_json = '[{"data":"2026-12-01"}]';
  assert.equal((await request({ ...body, scadenza: '2026-12-04' })).statusCode, 409);
  assert.equal(task.scadenza, '2026-12-03');
  task.giornate_json = null;
  task.updated_at = '2026-11-26T10:00:00Z';
  assert.equal((await request(body)).statusCode, 409);
});

test('Calendar blocks validate inputs, enforce access and reject stale deletions', async () => {
  const { state, request } = await fixture();
  state.users = [{ id: id(2), nome: 'Mario', cognome: 'Test' }];
  const block = { action: 'calendar-block-create', data_inizio: '2026-12-01', data_fine: '2026-12-02',
    user_ids: [id(2)], motivo: 'Ferie', colore: '#ef4444', ora_inizio: null, ora_fine: null };
  assert.equal((await request({ ...block, data_inizio: '2026-02-30' })).statusCode, 400);
  assert.equal((await request({ ...block, data_fine: '2026-11-30' })).statusCode, 400);
  assert.equal((await request({ ...block, ora_inizio: '10:00', ora_fine: '09:00' })).statusCode, 400);
  assert.equal((await request({ ...block, user_ids: [id(2), id(2)] })).statusCode, 400);
  assert.equal((await request({ ...block, user_ids: [id(9)] })).statusCode, 400);
  state.enabled = false;
  assert.equal((await request(block)).body.code, 'ADMIN_APP_ACCESS_DENIED');
  assert.equal(state.writes.length, 0);
  state.enabled = true;
  const saved = await request(block);
  assert.equal(saved.statusCode, 200);
  assert.equal(saved.body.record.created_by, id(1));
  assert.equal((await request({ action: 'calendar-load' })).body.blocks.length, 1);
  const deletion = { action: 'calendar-block-delete', id: saved.body.record.id,
    data_inizio: block.data_inizio, data_fine: block.data_fine };
  state.blocks[0].data_fine = '2026-12-03';
  assert.equal((await request(deletion)).statusCode, 409);
  assert.equal(state.blocks.length, 1);
  assert.equal((await request({ ...deletion, data_fine: '2026-12-03' })).statusCode, 200);
  assert.equal(state.blocks.length, 0);
  const allUsers = await request({ ...block, user_ids: null, ora_inizio: '08:00', ora_fine: '12:00' });
  assert.equal(allUsers.statusCode, 200);
  assert.equal(allUsers.body.record.user_ids, null);
  assert.equal(allUsers.body.record.ora_fine, '12:00');
});

test('Requests load pages all records only after access and first-login checks', async () => {
  const { state, request } = await fixture();
  state.records = Array.from({ length: 501 }, (_, n) => ({ id: id(n + 10), created_at: '2026-01-01' }));
  state.users = [{ id: id(2), nome: 'Test' }];
  const result = await request({ action: 'requests-load' });
  assert.equal(result.statusCode, 200);
  assert.equal(result.body.requests.length, 501);
  assert.equal(result.body.requests[0].id, id(510));
  assert.deepEqual(result.body.users, state.users);
  assert.equal(state.writes.length, 0);
  const reads = state.reads.length;
  state.enabled = false;
  assert.equal((await request({ action: 'requests-load' })).body.code, 'ADMIN_APP_ACCESS_DENIED');
  assert.equal(state.reads.length, reads + 1);
  state.enabled = true;
  state.firstLogin = true;
  assert.equal((await request({ action: 'requests-load' })).body.code, 'PASSWORD_CHANGE_REQUIRED');
});

test('Requests decision is conditional, preserves unrelated fields and rejects stale or invalid input', async () => {
  const { state, request } = await fixture();
  const timestamp = '2026-01-01T10:00:00+00:00';
  state.records = [{ id: id(10), stato: 'pendente', updated_at: timestamp, titolo: 'Ferie', user_id: id(2), note: '' }];
  const body = { action: 'requests-decide', id: id(10), expected_state: 'pendente', expected_updated_at: timestamp,
    decision: 'approvata', note: '  confermato  ', user_id: id(999) };
  const response = await request(body);
  assert.equal(response.statusCode, 200);
  assert.equal(state.records[0].note, 'confermato');
  assert.equal(state.records[0].user_id, id(2));
  assert.deepEqual(state.writes[0].values, { stato: 'approvata', note: 'confermato' });
  assert.equal((await request(body)).statusCode, 409);
  state.records[0].stato = 'pendente';
  state.beforeUpdate = () => { state.records[0].updated_at = '2026-01-02T10:00:00+00:00'; };
  assert.equal((await request(body)).statusCode, 409);
  assert.equal(state.records[0].stato, 'pendente');
  state.beforeUpdate = null;
  const writes = state.writes.length;
  assert.equal((await request({ ...body, decision: 'other' })).statusCode, 400);
  assert.equal((await request({ ...body, expected_updated_at: 'invalid' })).statusCode, 400);
  assert.equal((await request({ ...body, note: 'x'.repeat(10001) })).statusCode, 400);
  assert.equal(state.writes.length, writes);
});

test('Sites load paginates and joins parent and child data, rejecting unauthorized or failed reads', async () => {
  const { state, request } = await fixture();
  state.tasks = Array.from({ length: 101 }, (_, n) => ({
    id: id(n + 10), parent_task_id: null, visibile: true, created_at: '2026-01-01', titolo: `Cantiere ${n}`
  }));
  state.tasks.push({ id: id(200), parent_task_id: id(10), created_at: '2026-01-02', titolo: 'Intervento' });
  state.tasks.push({ id: id(201), parent_task_id: null, visibile: false, created_at: '2026-01-03' });
  state.assignments = Array.from({ length: 501 }, (_, n) => ({
    id: id(n + 1000), task_id: id(200), user_id: id(2), ore_assegnate: 1
  }));
  state.components = [{ id: id(5000), task_id: id(10), quantita: 2, components: { nome: 'Test' } }];
  const result = await request({ action: 'sites-load' });
  assert.equal(result.statusCode, 200);
  assert.equal(result.body.sites.length, 101);
  const parent = result.body.sites.find(site => site.id === id(10));
  assert.equal(parent.children.length, 1);
  assert.equal(parent.children[0].assignments.length, 501);
  assert.equal(parent.components[0].components.nome, 'Test');
  assert.equal(state.writes.length, 0);
  state.enabled = false;
  assert.equal((await request({ action: 'sites-load' })).body.code, 'ADMIN_APP_ACCESS_DENIED');
  state.enabled = true;
  state.firstLogin = true;
  assert.equal((await request({ action: 'sites-load' })).body.code, 'PASSWORD_CHANGE_REQUIRED');
  state.firstLogin = false;
  state.failTable = 'task_components';
  assert.equal((await request({ action: 'sites-load' })).statusCode, 500);
});

test('Technical reports validate writes and prevent stale updates and deletes', async () => {
  const { state, request } = await fixture();
  state.clients = [{ id: id(1), ragione_sociale: 'Cliente' }];
  const record = { cliente_nome: ' Cliente ', oggetto: ' Impianto ', data_intervento: '2026-11-25',
    tipo_documento: 'relazione_lavorazione', cliente_id: id(1), numero: 999 };
  const created = await request({ action: 'reports-create', record });
  assert.equal(created.statusCode, 200);
  assert.equal(created.body.record.cliente_nome, 'Cliente');
  assert.equal(created.body.record.numero, 1);
  assert.equal((await request({ action: 'reports-load' })).body.reports.length, 1);
  const version = created.body.record.updated_at;
  assert.equal((await request({ action: 'reports-update', id: id(99), expected_updated_at: version,
    record: { ...record, oggetto: 'Nuovo' } })).body.record.oggetto, 'Nuovo');
  state.reports[0].updated_at = '2026-11-26T10:00:00Z';
  assert.equal((await request({ action: 'reports-delete', id: id(99), expected_updated_at: version })).statusCode, 409);
  assert.equal((await request({ action: 'reports-update', id: id(99), expected_updated_at: version, record })).statusCode, 409);
  assert.equal(state.reports.length, 1);
  assert.equal((await request({ action: 'reports-create', record: { ...record, data_intervento: '2026-02-30' } })).statusCode, 400);
  assert.equal((await request({ action: 'reports-create', record: { ...record, cliente_id: 0 } })).statusCode, 400);
  state.enabled = false;
  assert.equal((await request({ action: 'reports-load' })).body.code, 'ADMIN_APP_ACCESS_DENIED');
  state.enabled = true;
  state.firstLogin = true;
  assert.equal((await request({ action: 'reports-create', record })).body.code, 'PASSWORD_CHANGE_REQUIRED');
  state.firstLogin = false;
  assert.equal((await request({ action: 'reports-delete', id: id(99), expected_updated_at: state.reports[0].updated_at })).statusCode, 200);
  assert.equal(state.reports.length, 0);
});

test('Internal communications use the caller identity and reject invalid or unauthorized requests', async () => {
  const { state, request } = await fixture();
  const list = await request({ action: 'internal-threads' });
  assert.deepEqual(list.body.result, []);
  assert.deepEqual(state.rpcCalls[0], { name: 'list_internal_threads', params: {}, authorization: 'Bearer test' });
  const message = { action: 'internal-prepare', message_id: id(10), conversation: id(11),
    title: '', message_body: 'Messaggio', sender_id: id(999) };
  await request(message);
  assert.deepEqual(state.rpcCalls[1].params, { message_id: id(10), conversation: id(11), title: '', message_body: 'Messaggio' });
  const count = state.rpcCalls.length;
  assert.equal((await request({ ...message, message_body: ' '.repeat(2) })).statusCode, 400);
  assert.equal((await request({ action: 'internal-publish', message_id: id(10),
    files: [{ path: `${id(11)}/${id(12)}/file.pdf`, name: 'File' }] })).statusCode, 400);
  assert.equal(state.rpcCalls.length, count);
  state.rpcError = Object.assign(new Error('Accesso riservato.'), { code: '42501' });
  assert.equal((await request({ action: 'internal-threads' })).statusCode, 403);
  state.rpcError = null;
  state.enabled = false;
  assert.equal((await request({ action: 'internal-threads' })).body.code, 'ADMIN_APP_ACCESS_DENIED');
  state.enabled = true;
  state.firstLogin = true;
  assert.equal((await request(message)).body.code, 'PASSWORD_CHANGE_REQUIRED');
  assert.equal(state.rpcCalls.length, count + 1);
});

test('Internal attachments upload in bounded pieces with caller identity and explicit access checks', async () => {
  const { state, request } = await fixture();
  const fields = { thread_id: id(1), message_id: id(2), upload_id: id(3), content_type: 'application/pdf' };
  for (const [index, text] of ['abc', 'def'].entries()) {
    const result = await request({ action: 'internal-file-chunk', ...fields, index, data: Buffer.from(text).toString('base64') });
    assert.equal(result.statusCode, 200);
  }
  const finish = await request({ action: 'internal-file-finish', ...fields, chunks: 2 });
  assert.equal(finish.statusCode, 200);
  assert.equal(state.files.size, 1);
  const result = await request({ action: 'internal-file-read', path: finish.body.path, offset: 0 });
  assert.equal(Buffer.from(result.body.data, 'base64').toString(), 'abcdef');
  assert.equal(result.body.size, 6);
  assert.ok(state.fileCalls.every(call => call.authorization === 'Bearer test' && call.bucket === 'internal-communications'));
  const calls = state.fileCalls.length;
  assert.equal((await request({ action: 'internal-file-chunk', ...fields, index: 0, data: 'invalid' })).statusCode, 400);
  assert.equal((await request({ action: 'internal-file-chunk', ...fields, content_type: 'toString', index: 0, data: 'YWJj' })).statusCode, 400);
  assert.equal((await request({ action: 'internal-file-read', path: finish.body.path, offset: 6 })).statusCode, 400);
  assert.equal(state.fileCalls.length, calls + 1);
  state.enabled = false;
  assert.equal((await request({ action: 'internal-file-read', path: finish.body.path, offset: 0 })).body.code, 'ADMIN_APP_ACCESS_DENIED');
  assert.equal(state.fileCalls.length, calls + 1);
});

test('Internal attachments accept 10 MB in five parts and reject oversized or inaccessible parts', async () => {
  const { state, request } = await fixture();
  const fields = { thread_id: id(1), message_id: id(2), upload_id: id(4), content_type: 'application/pdf' };
  const data = Buffer.alloc(2 * 1024 * 1024, 97).toString('base64');
  for (let index = 0; index < 5; index++) {
    assert.equal((await request({ action: 'internal-file-chunk', ...fields, index, data })).statusCode, 200);
  }
  const finish = await request({ action: 'internal-file-finish', ...fields, chunks: 5 });
  assert.equal(finish.statusCode, 200);
  const last = await request({ action: 'internal-file-read', path: finish.body.path, offset: 8 * 1024 * 1024 });
  assert.equal(last.body.size, 10 * 1024 * 1024);
  assert.equal(Buffer.from(last.body.data, 'base64').length, 2 * 1024 * 1024);
  assert.equal((await request({ action: 'internal-file-chunk', ...fields, index: 0,
    data: Buffer.alloc(2 * 1024 * 1024 + 1).toString('base64') })).statusCode, 400);
  state.fileError = Object.assign(new Error('Accesso non consentito'), { code: '42501' });
  assert.equal((await request({ action: 'internal-file-chunk', ...fields, index: 0, data: 'YWJj' })).statusCode, 403);
});

test('Internal upload reports successful final file and cleanup failure separately', async () => {
  const { state, request } = await fixture();
  const fields = { thread_id: id(1), message_id: id(2), upload_id: id(5), content_type: 'application/pdf' };
  await request({ action: 'internal-file-chunk', ...fields, index: 0, data: 'YWJj' });
  state.removeError = new Error('Storage non disponibile');
  const result = await request({ action: 'internal-file-finish', ...fields, chunks: 1 });
  assert.equal(result.statusCode, 200);
  assert.ok(state.files.has(result.body.path));
  assert.match(result.body.warning, /pulizia.*non riuscita/);
});
