import crypto from 'node:crypto';
import { createClient } from '@supabase/supabase-js';

const SUPABASE_URL = process.env.SUPABASE_URL || 'https://hrqhckksrunniqnzqogk.supabase.co';
const SUPABASE_ADMIN_KEY = process.env.SUPABASE_SECRET_KEY;
export const supabaseAdmin = SUPABASE_ADMIN_KEY
  ? createClient(SUPABASE_URL, SUPABASE_ADMIN_KEY, { auth: { persistSession: false, autoRefreshToken: false } })
  : null;
export const ADMIN_ROLES = new Set(['admin', 'amministratore', 'titolare', 'segreteria', 'tecnico']);
const USER_ROLES = new Set(['admin', 'amministratore', 'titolare', 'tecnico', 'segreteria', 'dipendente', 'esterno']);

export function sendError(response, status, message, code) {
  return response.status(status).json({ error: message, ...(code ? { code } : {}) });
}

export function unwrap({ data, error }) {
  if (error) throw error;
  return data;
}

export async function authenticate(request) {
  const authorization = request.headers.authorization || '';
  const accessToken = authorization.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!accessToken) {
    const error = new Error('Sessione mancante');
    error.status = 401;
    throw error;
  }

  const { data, error: authError } = await supabaseAdmin.auth.getUser(accessToken);
  if (authError) {
    if ([400, 401, 403].includes(authError.status)) {
      throw Object.assign(new Error('Sessione non valida. Accedere nuovamente.'), { status: 401 });
    }
    throw authError;
  }
  const user = data?.user;
  if (!user) throw Object.assign(new Error('Sessione non valida'), { status: 401 });
  return user;
}

export async function getProfile(authId) {
  return unwrap(await supabaseAdmin.from('users').select('id,nome,cognome,email,telefono,ruolo,stato,first_login').eq('auth_id', authId).maybeSingle());
}

function requireText(value, field) {
  const normalized = typeof value === 'string' ? value.trim() : '';
  if (!normalized) {
    const error = new Error(`Campo obbligatorio: ${field}`);
    error.status = 400;
    throw error;
  }
  return normalized;
}

function normalizeUser(input) {
  const ruolo = requireText(input.ruolo, 'ruolo').toLowerCase();
  if (!USER_ROLES.has(ruolo)) {
    const error = new Error('Ruolo non valido');
    error.status = 400;
    throw error;
  }

  const stato = typeof input.stato === 'string' && input.stato.trim() ? input.stato.trim().toLowerCase() : 'attivo';
  if (!['attivo', 'inattivo', 'sospeso'].includes(stato)) {
    throw Object.assign(new Error('Stato non valido'), { status: 400 });
  }
  const email = ruolo === 'esterno' ? (typeof input.email === 'string' ? input.email.trim() : '') : requireText(input.email, 'email').toLowerCase();
  if (ruolo !== 'esterno' && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw Object.assign(new Error('Email non valida'), { status: 400 });
  }
  return {
    nome: requireText(input.nome, 'nome'),
    cognome: requireText(input.cognome, 'cognome'),
    email,
    ruolo,
    telefono: typeof input.telefono === 'string' ? input.telefono.trim() || null : null,
    stato
  };
}

function generateTemporaryPassword() {
  return `Ast!${crypto.randomBytes(9).toString('base64url')}7a`;
}

function generateExternalEmail() {
  return `esterno_${Date.now()}_${crypto.randomBytes(4).toString('hex')}@nologin.local`;
}

export async function createUser(input) {
  const user = normalizeUser(input);
  const isExternal = user.ruolo === 'esterno';
  if (isExternal) {
    user.email = generateExternalEmail();
  }

  const createdProfile = unwrap(await supabaseAdmin
    .from('users')
    .insert({ ...user, first_login: !isExternal })
    .select('*')
    .single());

  if (isExternal) return { user: createdProfile };

  const temporaryPassword = generateTemporaryPassword();
  let createdAuthId;
  try {
    const authResult = unwrap(await supabaseAdmin.auth.admin.createUser({
        email: user.email,
        password: temporaryPassword,
        email_confirm: true,
        user_metadata: { nome: user.nome, cognome: user.cognome, ruolo: user.ruolo }
    }));
    const authUser = authResult.user;
    createdAuthId = authUser.id;

    unwrap(await supabaseAdmin.from('users').update({ auth_id: authUser.id }).eq('id', createdProfile.id));

    return { user: { ...createdProfile, auth_id: authUser.id }, temporaryPassword };
  } catch (error) {
    const cleanup = await supabaseAdmin.from('users').delete().eq('id', createdProfile.id);
    const authCleanup = createdAuthId ? await supabaseAdmin.auth.admin.deleteUser(createdAuthId) : { error: null };
    if (cleanup.error || authCleanup.error) {
      console.error('Ripristino creazione utente non riuscito:', cleanup.error?.message, authCleanup.error?.message);
      throw Object.assign(new Error('Creazione account non completata e ripristino non riuscito. Contattare l’assistenza.'), { status: 500 });
    }
    throw error;
  }
}

export async function createProfileOnly(input) {
  const ruolo = requireText(input.ruolo, 'ruolo').toLowerCase();
  if (!['dipendente', 'tecnico', 'segreteria', 'titolare'].includes(ruolo)) {
    throw Object.assign(new Error('Ruolo non valido'), { status: 400 });
  }
  const email = requireText(input.email, 'email').toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw Object.assign(new Error('Email non valida'), { status: 400 });
  }
  const user = unwrap(await supabaseAdmin.from('users').insert({
    nome: requireText(input.nome, 'nome'),
    cognome: requireText(input.cognome, 'cognome'),
    email,
    telefono: typeof input.telefono === 'string' ? input.telefono.trim() || null : null,
    ruolo, stato: 'attivo', auth_id: null
  }).select('id,nome,cognome,email,telefono,ruolo,stato').single());
  return { user };
}

export async function updateUser(id, input) {
  const user = normalizeUser(input);
  const password = typeof input.password === 'string' ? input.password.trim() : '';
  if (password && password.length < 8) {
    throw Object.assign(new Error('La password deve contenere almeno 8 caratteri'), { status: 400 });
  }
  const previous = unwrap(await supabaseAdmin.from('users')
    .select('nome,cognome,email,telefono,ruolo,stato,auth_id,first_login').eq('id', id).maybeSingle());
  if (!previous) throw Object.assign(new Error('Utente non trovato'), { status: 404 });
  const isExternal = user.ruolo === 'esterno';
  if (isExternal) user.email = previous.ruolo === 'esterno' ? previous.email : generateExternalEmail();

  let newAuthId;
  let temporaryPassword;
  if (!isExternal && !previous.auth_id) {
    temporaryPassword = generateTemporaryPassword();
    const created = unwrap(await supabaseAdmin.auth.admin.createUser({
      email: user.email,
      password: temporaryPassword,
      email_confirm: true,
      user_metadata: { nome: user.nome, cognome: user.cognome, ruolo: user.ruolo }
    }));
    newAuthId = created.user.id;
  }
  const changes = {
    ...user,
    auth_id: isExternal ? null : (newAuthId || previous.auth_id),
    first_login: isExternal ? false : (newAuthId ? true : previous.first_login)
  };
  try {
    unwrap(await supabaseAdmin.from('users').update(changes).eq('id', id));
  } catch (error) {
    if (newAuthId) {
      const cleanup = await supabaseAdmin.auth.admin.deleteUser(newAuthId);
      if (cleanup.error) {
        console.error('Ripristino credenziali utente non riuscito:', cleanup.error.message);
        throw Object.assign(new Error('Salvataggio non completato e credenziali non rimosse. Contattare l’assistenza.'), { status: 500 });
      }
    }
    throw error;
  }
  try {
    if (isExternal && previous.auth_id) {
      unwrap(await supabaseAdmin.auth.admin.deleteUser(previous.auth_id));
    } else if (!isExternal && previous.auth_id) {
      unwrap(await supabaseAdmin.auth.admin.updateUserById(previous.auth_id, {
        email: user.email,
        email_confirm: true,
        ...(password ? { password } : {}),
        user_metadata: { nome: user.nome, cognome: user.cognome, ruolo: user.ruolo }
      }));
    }
  } catch (error) {
    const rollback = await supabaseAdmin.from('users').update(previous).eq('id', id);
    if (rollback.error) {
      console.error('Ripristino profilo utente non riuscito:', rollback.error.message);
      throw Object.assign(new Error('Aggiornamento account non completato. Verificare profilo e credenziali con l’assistenza.'), { status: 500 });
    }
    throw error;
  }

  return { success: true, ...(temporaryPassword ? { temporaryPassword } : {}) };
}

export async function deleteUser(id) {
  const profile = unwrap(await supabaseAdmin.from('users').select('auth_id').eq('id', id).maybeSingle());
  if (!profile) throw Object.assign(new Error('Utente non trovato'), { status: 404 });

  unwrap(await supabaseAdmin.from('users').delete().eq('id', id));
  if (profile.auth_id) {
    const { error } = await supabaseAdmin.auth.admin.deleteUser(profile.auth_id);
    if (error) {
      console.error('Profilo eliminato, eliminazione Auth non riuscita:', error.message);
      throw Object.assign(new Error('Profilo eliminato, ma rimozione delle credenziali non riuscita. Contattare l’assistenza.'), { status: 502 });
    }
  }
  return { success: true };
}

async function listUsers() {
  return unwrap(await supabaseAdmin
    .from('users')
    .select('id,nome,cognome,ruolo,stato')
    .order('nome', { ascending: true })
    .order('cognome', { ascending: true }));
}

export async function changeOwnPassword(authUser, profile, password) {
  const normalizedPassword = requireText(password, 'password');
  if (normalizedPassword.length < 8) throw Object.assign(new Error('La password deve contenere almeno 8 caratteri'), { status: 400 });

  unwrap(await supabaseAdmin.auth.admin.updateUserById(authUser.id, { password: normalizedPassword }));
  unwrap(await supabaseAdmin.from('users').update({ first_login: false }).eq('id', profile.id));
  return { success: true };
}

export default async function handler(request, response) {
  response.setHeader('Cache-Control', 'no-store');
  if (request.method === 'OPTIONS') return response.status(204).end();
  if (request.method !== 'POST') return sendError(response, 405, 'Metodo non consentito');
  if (!SUPABASE_ADMIN_KEY) return sendError(response, 500, 'Configurazione server incompleta');

  try {
    const authUser = await authenticate(request);
    const profile = await getProfile(authUser.id);
    if (!profile) return sendError(response, 403, 'Profilo utente non trovato');

    const { action, id, user, password } = request.body || {};
    if (action === 'change-own-password') {
      return response.status(200).json(await changeOwnPassword(authUser, profile, password));
    }
    if (!ADMIN_ROLES.has(String(profile.ruolo || '').toLowerCase()) || String(profile.stato || '').toLowerCase() !== 'attivo') {
      return sendError(response, 403, 'Permessi amministrativi richiesti');
    }

    if (action === 'list') return response.status(200).json({ users: await listUsers() });
    if (action === 'create') return response.status(201).json(await createUser(user || {}));
    if (action === 'create-profile-only') return response.status(201).json(await createProfileOnly(user || {}));
    if (action === 'update' && id) return response.status(200).json(await updateUser(id, user || {}));
    if (action === 'delete' && id) return response.status(200).json(await deleteUser(id));
    return sendError(response, 400, 'Operazione non valida');
  } catch (error) {
    console.error('admin-users:', error.message);
    return sendError(response, error.status || 500, error.message, error.code);
  }
}
