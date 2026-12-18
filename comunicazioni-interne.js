(function () {
    'use strict';
    const db = window.supabaseClient;
    const $ = id => document.getElementById(id);
    const allowed = new Set(['titolare', 'segreteria', 'tecnico']);
    const types = new Set(['image/jpeg','image/png','image/webp','image/gif','application/pdf','text/plain',
        'application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet']);
    let user, selected = null, threads = [], attempt = null, busy = false, loading = false;
    let draftMessageId = null, editingDraft = false, draftNeedsSubject = false;
    let savedAttachments = [], pendingFiles = [], removedAttachments = [];
    let savedDraftSnapshot = null;
    let generation = 0;
    const names = new Map();

    async function rpc(name, args) {
        const { data, error } = await db.rpc(name, args);
        if (error) throw new Error(error.message);
        return data;
    }
    function error(failure) {
        console.error('[Comunicazioni Interne]', failure.message);
        $('internal-error').textContent = failure.message;
        $('internal-error').hidden = false;
    }
    function clearError() { $('internal-error').hidden = true; }
    function date(value) { return new Date(value).toLocaleString('it-IT', { dateStyle: 'short', timeStyle: 'short' }); }
    function lock(value) {
        busy = value;
        for (const id of ['send-message','save-draft','internal-body','internal-subject','internal-files','new-thread']) $(id).disabled = value;
        $('thread-list').querySelectorAll('button').forEach(button => { button.disabled = value; });
    }
    function renderThreads() {
        $('thread-list').replaceChildren();
        if (!threads.length) {
            const p = document.createElement('p');
            p.style.padding = '20px';
            p.textContent = 'Nessuna comunicazione interna.';
            $('thread-list').appendChild(p);
        }
        for (const thread of threads) {
            const button = document.createElement('button');
            button.className = 'thread';
            button.setAttribute('role', 'listitem');
            button.setAttribute('aria-current', String(thread.id === selected));
            button.disabled = busy;
            const title = document.createElement('strong');
            title.textContent = thread.subject;
            const meta = document.createElement('small');
            meta.textContent = `${thread.creator} · ${date(thread.updated_at)}`;
            button.append(title, meta);
            if (thread.has_draft) {
                const badge = document.createElement('span');
                badge.className = 'draft-badge';
                badge.textContent = 'Bozza';
                button.appendChild(badge);
            }
            if (thread.unread) {
                const badge = document.createElement('span');
                badge.className = 'unread';
                badge.textContent = `${thread.unread} da leggere`;
                button.appendChild(badge);
            }
            button.onclick = () => openThread(thread.id).catch(error);
            $('thread-list').appendChild(button);
        }
    }
    async function loadThreads() {
        threads = await rpc('list_internal_threads');
        renderThreads();
    }
    async function loadMessages(thread, token) {
        const messages = await rpc('get_internal_messages', { conversation: thread });
        if (selected !== thread || generation !== token) return;
        const list = $('message-list');
        const atBottom = list.scrollTop + list.clientHeight >= list.scrollHeight - 40;
        list.replaceChildren();
        for (const message of messages) {
            const article = document.createElement('article');
            article.className = `message${message.sender_id === user.id ? ' mine' : ''}`;
            const heading = document.createElement('header');
            const sender = document.createElement('strong');
            sender.textContent = message.sender;
            const time = document.createElement('time');
            time.dateTime = message.published_at;
            time.textContent = date(message.published_at);
            heading.append(sender, time);
            const body = document.createElement('p');
            body.textContent = message.body;
            article.append(heading, body);
            for (const file of message.attachments) {
                const button = document.createElement('button');
                button.className = 'file-link';
                button.textContent = `Allegato · ${file.name}`;
                button.onclick = async () => {
                    const tab = window.open('about:blank', '_blank');
                    if (tab) tab.opener = null;
                    try {
                        const { data, error: failure } = await db.storage.from('internal-communications').createSignedUrl(file.path, 300, { download: file.name });
                        if (failure) throw new Error(failure.message);
                        if (!tab) throw new Error('Consenti l apertura delle finestre per scaricare l allegato.');
                        tab.location.replace(data.signedUrl);
                    } catch (failure) { tab?.close(); error(failure); }
                };
                article.appendChild(button);
            }
            list.appendChild(article);
        }
        if (atBottom) list.scrollTop = list.scrollHeight;
        if (messages.length) await rpc('read_internal_thread', {
            conversation: thread, through_time: messages[messages.length - 1].published_at
        });
    }
    function composeSnapshot() {
        return JSON.stringify([$('internal-subject').value, $('internal-body').value,
            savedAttachments.map(file => file.path), pendingFiles.map(file => [file.name,file.size,file.lastModified])]);
    }
    function hasDraft() {
        if (draftMessageId) return composeSnapshot() !== savedDraftSnapshot;
        return $('internal-subject').value.trim() || $('internal-body').value.trim() || $('internal-files').files.length;
    }
    async function openThread(id) {
        if (busy || (selected !== id && hasDraft() && !window.confirm('Lasciare il messaggio non inviato?'))) return;
        const changed = selected !== id;
        selected = id;
        generation++;
        const thread = threads.find(item => item.id === id);
        if (changed) resetCompose();
        editingDraft = Boolean(thread?.has_draft);
        draftNeedsSubject = Boolean(thread?.is_draft);
        $('conversation-heading').querySelector('h2').textContent = thread?.subject || 'Conversazione';
        $('conversation-heading').querySelector('p').textContent = thread ? `Aperta da ${thread.creator}` : '';
        $('internal-compose').hidden = false;
        $('subject-label').hidden = !draftNeedsSubject;
        $('internal-subject').required = draftNeedsSubject;
        $('save-draft').hidden = false;
        renderThreads();
        await loadMessages(id, generation);
        if (editingDraft) await loadDraft(id);
        await loadThreads();
        history.replaceState(null, '', `?thread=${encodeURIComponent(id)}`);
    }
    function resetCompose() {
        attempt = null;
        draftMessageId = null;
        draftNeedsSubject = false;
        savedAttachments = [];
        pendingFiles = [];
        removedAttachments = [];
        savedDraftSnapshot = null;
        names.clear();
        $('internal-compose').reset();
        $('selected-files').replaceChildren();
        $('send-status').textContent = '';
    }
    async function loadDraft(thread) {
        const draft = await rpc('get_internal_draft', { conversation: thread });
        if (!draft) return;
        draftMessageId = draft.id;
        $('internal-subject').value = draft.subject;
        $('internal-body').value = draft.body;
        draftNeedsSubject = Boolean(draft.is_new_thread);
        $('subject-label').hidden = !draftNeedsSubject;
        $('internal-subject').required = draftNeedsSubject;
        savedAttachments = draft.attachments || [];
        renderAttachments();
        savedDraftSnapshot = composeSnapshot();
    }
    function renderAttachments() {
        const list = $('selected-files');
        list.replaceChildren();
        const entries = [
            ...savedAttachments.map((file, index) => ({ file, source: 'saved', index })),
            ...pendingFiles.map((file, index) => ({ file, source: 'pending', index }))
        ];
        for (const { file, source, index } of entries) {
            const item = document.createElement('li');
            const label = document.createElement('span');
            label.textContent = `${file.name}${file.size ? ` · ${(file.size / 1048576).toFixed(1)} MB` : ''}`;
            const remove = document.createElement('button');
            remove.type = 'button';
            remove.className = 'remove-file';
            remove.dataset.source = source;
            remove.dataset.index = String(index);
            remove.textContent = 'Rimuovi';
            item.append(label, remove);
            list.appendChild(item);
        }
    }
    async function uploadPending(threadId, messageId) {
        const attachments = [];
        for (const file of pendingFiles) {
            if (!names.has(file)) names.set(file, `${crypto.randomUUID()}.${file.name.split('.').pop().replace(/[^a-z0-9]/gi,'').slice(0,10) || 'bin'}`);
            const path = `${threadId}/${messageId}/${names.get(file)}`;
            const { error: failure } = await db.storage.from('internal-communications').upload(path, file, { upsert:true, contentType:fileType(file) });
            if (failure) throw new Error(`Caricamento ${file.name}: ${failure.message}`);
            attachments.push({ path, name: file.name });
        }
        return attachments;
    }
    function fileType(file) {
        const extensions = { doc:'application/msword',docx:'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            xls:'application/vnd.ms-excel',xlsx:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' };
        return file.type || extensions[file.name.split('.').pop().toLowerCase()] || '';
    }
    function validateFiles(files, existingCount = 0) {
        if (files.length + existingCount > 5) throw new Error('Puoi allegare al massimo 5 file.');
        for (const file of files) {
            if (!types.has(fileType(file))) throw new Error(`Formato non supportato: ${file.name}`);
            if (!file.size || file.size > 10485760) throw new Error(`Il file ${file.name} deve essere tra 1 byte e 10 MB.`);
            if (file.name.length > 200) throw new Error('Nome allegato troppo lungo (massimo 200 caratteri).');
        }
    }
    async function send(event) {
        event.preventDefault();
        if (busy) return;
        clearError();
        const body = $('internal-body').value.trim(), title = $('internal-subject').value.trim();
        const files = pendingFiles;
        try {
            const currentThread = threads.find(item => item.id === selected);
            const titleRequired = !selected || currentThread?.is_draft;
            if (!body || body.length > 10000 || (titleRequired && (!title || title.length > 180))) throw new Error('Compila oggetto e messaggio.');
            validateFiles(files, savedAttachments.length);
            const fingerprint = JSON.stringify([selected,title,body,files.map(f=>[f.name,f.size,f.lastModified])]);
            if (!draftMessageId) {
                if (attempt && attempt.fingerprint !== fingerprint) attempt = null;
                attempt ||= { id: crypto.randomUUID(), fingerprint };
            }
            const messageId = draftMessageId || attempt.id;
            lock(true);
            $('send-status').textContent = 'Invio in corso...';
            const prepared = await rpc('prepare_internal_message', {
                message_id: messageId, conversation: selected, title, message_body: body
            });
            if (!prepared.published) {
                const attachments = [...savedAttachments, ...await uploadPending(prepared.thread_id, messageId)];
                if (draftMessageId) {
                    await rpc('save_internal_draft', { message_id: messageId, files: attachments });
                    const removed = removedAttachments.map(file => file.path);
                    if (removed.length) {
                        const { error: failure } = await db.storage.from('internal-communications').remove(removed);
                        if (failure) throw new Error(`Bozza aggiornata, ma non e stato possibile rimuovere alcuni allegati: ${failure.message}`);
                    }
                    savedAttachments = attachments;
                    removedAttachments = [];
                }
                await rpc('publish_internal_message', { message_id:messageId, files:attachments });
            }
            resetCompose();
            lock(false);
            await loadThreads();
            await openThread(prepared.thread_id);
            $('send-status').textContent = 'Messaggio inviato.';
        } catch (failure) {
            $('send-status').textContent = 'Invio non completato. Il testo resta disponibile: puoi riprovare.';
            error(failure);
        } finally { lock(false); }
    }
    async function saveDraft() {
        if (busy) return;
        clearError();
        const title = $('internal-subject').value.trim(), body = $('internal-body').value.trim();
        const currentThread = threads.find(item => item.id === selected);
        const titleRequired = !selected || currentThread?.is_draft;
        try {
            if ((titleRequired && (!title || title.length > 180)) || !body || body.length > 10000) throw new Error('Compila oggetto e messaggio prima di salvare la bozza.');
            validateFiles([...savedAttachments, ...pendingFiles]);
            const messageId = draftMessageId || crypto.randomUUID();
            lock(true);
            $('send-status').textContent = 'Salvataggio bozza...';
            const prepared = await rpc('prepare_internal_message', {
                message_id: messageId, conversation: selected, title, message_body: body
            });
            const uploaded = await uploadPending(prepared.thread_id, messageId);
            const attachments = [...savedAttachments, ...uploaded];
            await rpc('save_internal_draft', { message_id: messageId, files: attachments });
            const removed = removedAttachments.map(file => file.path);
            if (removed.length) {
                const { error: failure } = await db.storage.from('internal-communications').remove(removed);
                if (failure) throw new Error(`Bozza salvata, ma non e stato possibile rimuovere alcuni allegati: ${failure.message}`);
            }
            draftMessageId = messageId;
            attempt = null;
            savedAttachments = attachments;
            pendingFiles = [];
            removedAttachments = [];
            names.clear();
            $('internal-files').value = '';
            renderAttachments();
            savedDraftSnapshot = composeSnapshot();
            await loadThreads();
            selected = prepared.thread_id;
            editingDraft = true;
            draftNeedsSubject = titleRequired;
            $('conversation-heading').querySelector('h2').textContent = title || threads.find(item => item.id === prepared.thread_id)?.subject || 'Conversazione';
            $('conversation-heading').querySelector('p').textContent = 'Bozza privata, visibile solo a te.';
            $('subject-label').hidden = !draftNeedsSubject;
            $('internal-subject').required = draftNeedsSubject;
            $('save-draft').hidden = false;
            history.replaceState(null, '', `?thread=${encodeURIComponent(prepared.thread_id)}`);
            renderThreads();
            $('send-status').textContent = 'Bozza salvata. Puoi modificarla e inviarla quando sei pronto.';
        } catch (failure) {
            $('send-status').textContent = 'Salvataggio non completato. Il testo resta disponibile: puoi riprovare.';
            error(failure);
        } finally { lock(false); }
    }
    $('internal-compose').onsubmit = send;
    $('save-draft').onclick = saveDraft;
    $('internal-files').onchange = () => {
        clearError();
        pendingFiles = [...$('internal-files').files];
        try { validateFiles(pendingFiles, savedAttachments.length); } catch (failure) { error(failure); }
        renderAttachments();
    };
    $('selected-files').onclick = event => {
        const button = event.target.closest('button[data-source]');
        if (!button) return;
        const index = Number(button.dataset.index);
        if (button.dataset.source === 'saved') removedAttachments.push(...savedAttachments.splice(index, 1));
        else {
            pendingFiles.splice(index, 1);
            $('internal-files').value = '';
        }
        renderAttachments();
    };
    $('new-thread').onclick = () => {
        if (busy || (hasDraft() && !window.confirm('Lasciare il messaggio non inviato?'))) return;
        selected = null; generation++;
        resetCompose();
        editingDraft = false;
        $('conversation-heading').querySelector('h2').textContent = 'Nuova comunicazione';
        $('conversation-heading').querySelector('p').textContent = 'La comunicazione sara condivisa con Titolare, Segreteria e Tecnico.';
        $('message-list').replaceChildren();
        $('internal-compose').hidden = false; $('subject-label').hidden = false; $('internal-subject').required = true;
        $('save-draft').hidden = false;
        renderThreads(); $('internal-subject').focus();
    };
    $('refresh-threads').onclick = () => refresh().catch(error);
    async function refresh() {
        if (!user || loading || busy) return;
        loading = true;
        try {
            const current = selected, token = generation;
            await loadThreads();
            if (current) await loadMessages(current, token);
        } finally { loading = false; }
    }
    window.addEventListener('beforeunload', event => { if (hasDraft()) { event.preventDefault(); event.returnValue=''; } });
    window.addEventListener('zgFirebaseNotification', event => {
        if (event.detail?.reason === 'internal_thread') refresh().catch(error);
    });
    navigator.serviceWorker?.addEventListener('message', event => {
        if (event.data?.type !== 'ZG_INTERNAL_PUSH' || !user || event.data.data?.employee_id !== user.id) return;
        loadThreads().then(() => openThread(event.data.data.entity_id)).catch(error);
    });
    document.addEventListener('visibilitychange', () => { if (!document.hidden) refresh().catch(error); });
    async function init() {
        const { data, error: failure } = await db.auth.getSession();
        if (failure) throw new Error(failure.message);
        if (!data.session) { location.href='/Admin/index.html'; return; }
        const profile = await db.from('users').select('id,ruolo,stato').eq('auth_id',data.session.user.id).single();
        if (profile.error) throw new Error(profile.error.message);
        if (!allowed.has(profile.data.ruolo.toLowerCase()) || profile.data.stato.toLowerCase()!=='attivo') throw new Error('Accesso riservato a Titolare, Segreteria e Tecnico.');
        user = profile.data;
        $('new-thread').hidden = false;
        await loadThreads();
        const target = new URLSearchParams(location.search).get('thread');
        if (target) await openThread(target);
        setInterval(() => { if (!document.hidden) refresh().catch(error); },15000);
    }
    init().catch(error);
})();
