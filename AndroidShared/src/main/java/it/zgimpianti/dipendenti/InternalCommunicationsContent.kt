package it.zgimpianti.dipendenti

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import it.zgimpianti.dipendenti.data.InternalAttachment
import it.zgimpianti.dipendenti.data.InternalCommunicationsService
import it.zgimpianti.dipendenti.data.InternalMessage
import it.zgimpianti.dipendenti.data.InternalThread
import it.zgimpianti.dipendenti.data.internalUploadId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.OffsetDateTime
import java.time.format.DateTimeFormatter
import java.util.UUID

internal fun canUseInternalCommunications(role: String): Boolean =
    role.lowercase() in setOf("titolare", "segreteria", "tecnico")

private data class InternalLocalFile(val uri: Uri, val name: String, val mime: String)

internal data class InternalCommunicationsColors(
    val primary: Color, val primarySoft: Color, val ink: Color, val muted: Color, val line: Color
)

@Composable
internal fun InternalCommunicationsContent(
    viewerId: String, viewerRole: String, service: InternalCommunicationsService, colors: InternalCommunicationsColors,
    heading: @Composable (String, String) -> Unit,
    feedback: @Composable (String, (() -> Unit)?, Boolean) -> Unit,
    initialThreadId: String? = null,
    onExit: () -> Unit = {}, registerBack: (((() -> Unit)?) -> Unit) = {},
    threadLoader: suspend () -> List<InternalThread> = { service.threads() },
    messageLoader: suspend (String) -> List<InternalMessage> = { service.messages(it) },
    markRead: suspend (String, String) -> Unit = { thread, time -> service.markRead(thread, time) },
    draftLoader: suspend (String) -> it.zgimpianti.dipendenti.data.InternalDraft? = { service.draft(it) }
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var threads by remember { mutableStateOf<List<InternalThread>>(emptyList()) }
    var messages by remember { mutableStateOf<List<InternalMessage>>(emptyList()) }
    var selected by rememberSaveable { mutableStateOf(initialThreadId) }
    var composing by rememberSaveable { mutableStateOf(false) }
    var subject by rememberSaveable { mutableStateOf("") }
    var body by rememberSaveable { mutableStateOf("") }
    var files by rememberSaveable(stateSaver = listSaver<List<InternalLocalFile>, String>(
        save = { list -> list.flatMap { listOf(it.uri.toString(), it.name, it.mime) } },
        restore = { list -> list.chunked(3).map { InternalLocalFile(Uri.parse(it[0]), it[1], it[2]) } }
    )) { mutableStateOf(emptyList()) }
    var draftAttachments by rememberSaveable(stateSaver = listSaver<List<InternalAttachment>, String>(
        save = { list -> list.flatMap { listOf(it.path, it.name) } },
        restore = { list -> list.chunked(2).map { InternalAttachment(it[0], it[1]) } }
    )) { mutableStateOf(emptyList()) }
    var originalDraftAttachments by rememberSaveable(stateSaver = listSaver<List<InternalAttachment>, String>(
        save = { list -> list.flatMap { listOf(it.path, it.name) } },
        restore = { list -> list.chunked(2).map { InternalAttachment(it[0], it[1]) } }
    )) { mutableStateOf(emptyList()) }
    var draftId by rememberSaveable { mutableStateOf<String?>(null) }
    var editingDraft by rememberSaveable { mutableStateOf(false) }
    var draftIsNewThread by rememberSaveable { mutableStateOf(false) }
    var savedDraftSnapshot by rememberSaveable { mutableStateOf<String?>(null) }
    var attemptId by rememberSaveable { mutableStateOf<String?>(null) }
    var fingerprint by rememberSaveable { mutableStateOf("") }
    var loading by remember { mutableStateOf(true) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var status by remember { mutableStateOf<String?>(null) }
    var discard by remember { mutableStateOf<(() -> Unit)?>(null) }
    var revision by remember { mutableStateOf(0) }

    fun resetComposer() {
        subject = ""; body = ""; files = emptyList(); draftAttachments = emptyList()
        originalDraftAttachments = emptyList(); draftId = null; editingDraft = false; draftIsNewThread = false
        savedDraftSnapshot = null; attemptId = null; fingerprint = ""; status = null
    }
    fun composerSnapshot(): String = listOf(subject, body, draftAttachments, files).toString()
    fun hasUnsavedChanges(): Boolean = if (draftId != null) {
        composerSnapshot() != savedDraftSnapshot
    } else subject.isNotBlank() || body.isNotBlank() || files.isNotEmpty()
    fun navigate(action: () -> Unit) {
        if (saving) return
        if (hasUnsavedChanges()) discard = action else action()
    }
    fun back() {
        navigate {
            if (selected != null || composing) { selected = null; composing = false; resetComposer() }
            else onExit()
        }
    }
    BackHandler { back() }
    val backAction by rememberUpdatedState { back() }
    DisposableEffect(Unit) {
        registerBack { backAction() }
        onDispose { registerBack(null) }
    }
    LaunchedEffect(initialThreadId) {
        if (initialThreadId != null && initialThreadId != selected) navigate {
            resetComposer(); selected = initialThreadId; composing = false
        }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        scope.launch {
            try {
                val chosen = withContext(Dispatchers.IO) { uris.map { internalLocalFile(context, it) } }
                require(files.size + draftAttachments.size + chosen.size <= 5) { "Puoi allegare al massimo 5 file." }
                files = (files + chosen).distinctBy { it.uri }
                error = null
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                error = failure.message ?: "Impossibile selezionare gli allegati."
            }
        }
    }
    LaunchedEffect(selected, revision) {
        val thread = selected
        loading = true
        while (true) {
            try {
                threads = threadLoader()
                if (thread != null) {
                    messages = messageLoader(thread)
                    messages.lastOrNull()?.let { markRead(thread, it.publishedAt) }
                } else messages = emptyList()
                loadError = null
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                loadError = failure.message ?: "Impossibile caricare le comunicazioni interne."
            } finally { loading = false }
            delay(15_000)
        }
    }
    fun openThread(thread: InternalThread) {
        navigate {
            selected = thread.id
            resetComposer()
            editingDraft = thread.hasDraft
            if (thread.hasDraft) {
                saving = true
                scope.launch {
                    try {
                        val draft = draftLoader(thread.id)
                            ?: error("Bozza non disponibile.")
                        if (selected == thread.id) {
                            draftId = draft.id
                            subject = draft.subject
                            body = draft.body
                            draftIsNewThread = draft.isNewThread
                            draftAttachments = draft.attachments
                            originalDraftAttachments = draft.attachments
                            savedDraftSnapshot = composerSnapshot()
                        }
                    } catch (failure: Exception) {
                        if (failure is CancellationException) throw failure
                        error = failure.message ?: "Impossibile caricare la bozza."
                    } finally { saving = false }
                }
            }
        }
    }
    fun submitMessage(publish: Boolean) {
        if (saving) return
        saving = true
        error = null
        val target = selected
        val text = body.trim()
        val title = subject.trim()
        val localFiles = files.toList()
        val previousDraftFiles = draftAttachments.toList()
        val isNewThreadDraft = target == null || draftIsNewThread
        val nextFingerprint = listOf(target, text, title, localFiles).toString()
        if (draftId == null && fingerprint != nextFingerprint) {
            attemptId = UUID.randomUUID().toString()
            fingerprint = nextFingerprint
        }
        val id = draftId ?: attemptId ?: UUID.randomUUID().toString().also { attemptId = it }
        scope.launch {
            try {
                status = if (publish) "Invio in corso..." else "Salvataggio bozza..."
                val prepared = service.prepare(id, target, title, text)
                if (!prepared.published) {
                    val warnings = mutableListOf<String>()
                    val uploaded = localFiles.mapIndexed { index, file ->
                        status = "Caricamento allegato ${index + 1} di ${localFiles.size}..."
                        val bytes = withContext(Dispatchers.IO) {
                            context.contentResolver.openInputStream(file.uri)?.use { stream ->
                                val output = java.io.ByteArrayOutputStream()
                                val buffer = ByteArray(8192)
                                while (true) {
                                    val count = stream.read(buffer)
                                    if (count < 0) break
                                    require(output.size() + count <= 10 * 1024 * 1024) { "Allegato oltre 10 MB." }
                                    output.write(buffer, 0, count)
                                }
                                output.toByteArray()
                            } ?: error("Impossibile leggere ${file.name}. Seleziona nuovamente il file.")
                        }
                        val uploadId = internalUploadId(id, file.uri.toString(), file.mime)
                        val result = service.upload(prepared.threadId, id, uploadId,
                            internalMimeTypes.getValue(file.mime), bytes, file.mime)
                        result.warning?.let(warnings::add)
                        InternalAttachment(result.path, file.name)
                    }
                    val attachments = previousDraftFiles + uploaded
                    if (draftId != null || !publish) {
                        service.saveDraft(id, attachments)
                        val removed = originalDraftAttachments.filterNot { old -> attachments.any { it.path == old.path } }
                        service.deleteDraftFiles(removed.map { it.path })
                    }
                    if (publish) {
                        service.publish(id, attachments)
                    } else {
                        draftId = id
                        editingDraft = true
                        draftIsNewThread = isNewThreadDraft
                        draftAttachments = attachments
                        originalDraftAttachments = attachments
                        files = emptyList()
                        selected = prepared.threadId
                        composing = false
                        status = "Bozza salvata. Puoi modificarla e inviarla quando sei pronto."
                        revision++
                        savedDraftSnapshot = composerSnapshot()
                    }
                    if (warnings.isNotEmpty()) error = warnings.joinToString("\n")
                }
                if (publish) {
                    resetComposer()
                    selected = prepared.threadId
                    composing = false
                    revision++
                    status = "Messaggio inviato."
                }
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                error = failure.message ?: "Operazione non riuscita. Riprova."
                status = if (publish) "Invio non completato. Testo e allegati restano disponibili."
                    else "Salvataggio non completato. Il testo resta disponibile: puoi riprovare."
            } finally { saving = false }
        }
    }
    heading("Comunicazioni Interne", "Conversazioni riservate con l'ufficio.")
    if (!canUseInternalCommunications(viewerRole)) {
        feedback("Accesso riservato a Titolare, Segreteria e Tecnico.", null, true)
        return
    }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        TextButton(enabled = !saving, onClick = { revision++ }) { Text("Aggiorna") }
        if (selected == null && !composing) {
            Button(onClick = { composing = true; resetComposer() }) { Text("Nuova comunicazione") }
        }
        if (selected != null || composing) TextButton(enabled = !saving, onClick = {
            navigate { selected = null; composing = false; resetComposer() }
        }) { Text("Conversazioni") }
    }
    error?.let { feedback(it, { revision++ }, true) }
    loadError?.let { feedback(it, { revision++ }, true) }
    if (loading) CircularProgressIndicator()
    if (selected == null && !composing) {
        if (!loading && threads.isEmpty()) feedback("Nessuna comunicazione interna.", null, false)
        threads.forEach { thread ->
            Surface(
                Modifier.fillMaxWidth().padding(vertical = 6.dp).clickable {
                    openThread(thread)
                }, shape = RoundedCornerShape(18.dp), color = Color.White,
                border = BorderStroke(1.dp, if (thread.unread > 0) colors.primary else colors.line)
            ) {
                Column(Modifier.padding(18.dp)) {
                    Text(thread.subject, fontWeight = FontWeight.Bold, color = colors.ink, fontSize = 17.sp)
                    Text(thread.creator, color = colors.muted, fontSize = 12.sp)
                    Text(internalDate(thread.updatedAt), color = colors.muted, fontSize = 11.sp)
                    if (thread.hasDraft) Text("Bozza", color = Color(0xFF9A3412), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    if (thread.unread > 0) Text("${thread.unread} da leggere", color = colors.primary, fontSize = 12.sp)
                }
            }
        }
    } else {
        if (selected != null) {
            Text(threads.find { it.id == selected }?.subject ?: "Conversazione", fontWeight = FontWeight.Bold, fontSize = 20.sp)
            messages.forEach { message ->
                Surface(
                    Modifier.fillMaxWidth().padding(vertical = 6.dp), shape = RoundedCornerShape(16.dp),
                    color = if (message.senderId == viewerId) colors.primarySoft else Color.White
                ) {
                    Column(Modifier.padding(16.dp)) {
                        Text(message.sender, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                        Text(internalDate(message.publishedAt), fontSize = 11.sp, color = colors.muted)
                        Text(message.body, modifier = Modifier.padding(top = 8.dp), fontSize = 15.sp)
                        message.attachments.forEach { file ->
                            TextButton(onClick = {
                                scope.launch {
                                    try {
                                        service.openFile(context, file)
                                    } catch (failure: Exception) {
                                        if (failure is CancellationException) throw failure
                                        error = failure.message ?: "Impossibile aprire l'allegato."
                                    }
                                }
                            }) { Text("Allegato: ${file.name}") }
                        }
                    }
                }
            }
        }
        if (selected == null || (editingDraft && draftIsNewThread)) {
            OutlinedTextField(subject, { if (it.length <= 180) subject = it }, label = { Text("Oggetto") },
                enabled = !saving, modifier = Modifier.fillMaxWidth())
        }
        OutlinedTextField(body, { if (it.length <= 10000) body = it }, label = { Text("Messaggio") },
            minLines = 4, enabled = !saving, modifier = Modifier.fillMaxWidth().padding(top = 12.dp))
        TextButton(enabled = !saving && files.size + draftAttachments.size < 5, onClick = { picker.launch(internalMimeTypes.keys.toTypedArray()) }) {
            Text("Aggiungi foto o documenti")
        }
        Text("Massimo 5 allegati, 10 MB ciascuno.", color = colors.muted, fontSize = 11.sp)
        draftAttachments.forEach { file ->
            Row(Modifier.fillMaxWidth()) {
                Text(file.name, Modifier.weight(1f), fontSize = 12.sp)
                TextButton(enabled = !saving, onClick = { draftAttachments = draftAttachments - file }) { Text("Rimuovi") }
            }
        }
        files.forEach { file ->
            Row(Modifier.fillMaxWidth()) {
                Text(file.name, Modifier.weight(1f), fontSize = 12.sp)
                TextButton(enabled = !saving, onClick = { files = files - file }) { Text("Rimuovi") }
            }
        }
        status?.let { Text(it, fontSize = 12.sp, color = colors.primary) }
        if (composing || selected != null) {
            TextButton(
                enabled = !saving && subject.isNotBlank() && body.isNotBlank(),
                modifier = Modifier.fillMaxWidth(),
                onClick = { submitMessage(publish = false) }
            ) { Text(if (saving && status?.startsWith("Salvataggio") == true) "Salvataggio..." else "Salva bozza") }
        }
        Button(
            enabled = !saving && body.isNotBlank() && (selected != null || subject.isNotBlank()),
            modifier = Modifier.fillMaxWidth().padding(vertical = 12.dp),
            onClick = { submitMessage(publish = true) }
        ) { Text(if (saving && status?.startsWith("Invio") == true) "Invio in corso..." else "Invia all'ufficio") }
    }
    discard?.let { action ->
        AlertDialog(onDismissRequest = { discard = null }, title = { Text("Lasciare il messaggio?") },
            text = { Text("Il testo e gli allegati non inviati verranno rimossi dalla schermata.") },
            confirmButton = { TextButton(onClick = { discard = null; action() }) { Text("Lascia") } },
            dismissButton = { TextButton(onClick = { discard = null }) { Text("Continua a scrivere") } })
    }
}

private val internalMimeTypes = mapOf(
    "image/jpeg" to "jpg", "image/png" to "png", "image/webp" to "webp", "image/gif" to "gif",
    "application/pdf" to "pdf", "text/plain" to "txt", "application/msword" to "doc",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document" to "docx",
    "application/vnd.ms-excel" to "xls", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" to "xlsx"
)

private fun internalLocalFile(context: Context, uri: Uri): InternalLocalFile {
    val resolver = context.contentResolver
    val mime = resolver.getType(uri).orEmpty()
    require(mime in internalMimeTypes) { "Formato non supportato. Seleziona una foto, PDF, documento Word/Excel o testo." }
    var name = "Allegato.${internalMimeTypes.getValue(mime)}"
    resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
        if (cursor.moveToFirst()) {
            name = cursor.getString(0) ?: name
            if (!cursor.isNull(1)) require(cursor.getLong(1) in 1..10485760) { "Ogni allegato deve essere tra 1 byte e 10 MB." }
        }
    }
    require(name.length in 1..200) { "Nome allegato troppo lungo." }
    return InternalLocalFile(uri, name, mime)
}

private fun internalDate(value: String): String = runCatching {
    OffsetDateTime.parse(value).atZoneSameInstant(java.time.ZoneId.of("Europe/Rome"))
        .format(DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm"))
}.getOrDefault(value)
