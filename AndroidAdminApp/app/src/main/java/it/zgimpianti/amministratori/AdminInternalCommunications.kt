package it.zgimpianti.amministratori

import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import it.zgimpianti.dipendenti.data.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import java.io.File
import java.io.IOException
import java.util.UUID

internal class AdminInternalCommunications(private val repository: AdminRepository) : InternalCommunicationsService {
    private val files = AdminInternalFiles(repository)

    private suspend fun call(action: String, fields: JsonObject = buildJsonObject {}): JsonElement =
        repository.internalCommunications(action, fields)["result"] ?: error("Risposta del server non valida.")

    private fun JsonObject.attachments(): List<InternalAttachment> =
        (this["attachments"] as? JsonArray ?: error("Allegati non validi.")).map { value ->
            val file = value as? JsonObject ?: error("Allegato non valido.")
            InternalAttachment(file.text("path"), file.text("name")).also {
                check(it.path.isNotBlank() && it.name.isNotBlank()) { "Allegato non valido." }
            }
        }

    override suspend fun threads(): List<InternalThread> =
        (call("internal-threads") as? JsonArray ?: error("Elenco conversazioni non valido.")).map { value ->
            val row = value as? JsonObject ?: error("Conversazione non valida.")
            InternalThread(row.text("id"), row.text("subject"), row.text("creator"), row.text("updated_at"),
                (row["unread"] as? JsonPrimitive)?.intOrNull ?: error("Conteggio non valido."),
                row.flag("is_draft"), row.flag("has_draft"))
        }

    override suspend fun messages(threadId: String): List<InternalMessage> =
        (call("internal-messages", buildJsonObject { put("conversation", threadId) }) as? JsonArray
            ?: error("Elenco messaggi non valido.")).map { value ->
            val row = value as? JsonObject ?: error("Messaggio non valido.")
            InternalMessage(row.text("id"), row.text("sender_id"), row.text("sender"), row.text("body"),
                row.text("published_at"), row.attachments())
        }

    override suspend fun draft(threadId: String): InternalDraft? {
        val result = call("internal-draft", buildJsonObject { put("conversation", threadId) })
        if (result == JsonNull) return null
        val row = result as? JsonObject ?: error("Bozza non valida.")
        return InternalDraft(row.text("id"), row.text("subject"), row.text("body"), row.attachments(), row.flag("is_new_thread"))
    }

    override suspend fun markRead(threadId: String, through: String) {
        call("internal-read", buildJsonObject { put("conversation", threadId); put("through_time", through) })
    }

    override suspend fun prepare(id: String, threadId: String?, subject: String, body: String): PreparedInternalMessage {
        val result = call("internal-prepare", buildJsonObject {
            put("message_id", id); put("conversation", threadId); put("title", subject); put("message_body", body)
        }) as? JsonObject ?: error("Risposta del server non valida.")
        val thread = result.text("thread_id")
        val published = (result["published"] as? JsonPrimitive)?.booleanOrNull
        check(thread.isNotBlank() && published != null) { "Risposta del server non valida." }
        return PreparedInternalMessage(thread, published)
    }

    override suspend fun upload(threadId: String, messageId: String, uploadId: String, extension: String,
                                bytes: ByteArray, contentType: String): InternalUpload {
        val uploaded = files.upload(threadId, messageId, uploadId, contentType, bytes)
        return InternalUpload(uploaded.path, uploaded.warning)
    }

    private fun fields(id: String, attachments: List<InternalAttachment>) = buildJsonObject {
        put("message_id", id)
        put("files", JsonArray(attachments.map { file -> buildJsonObject { put("path", file.path); put("name", file.name) } }))
    }

    override suspend fun publish(id: String, files: List<InternalAttachment>): String {
        val thread = (call("internal-publish", fields(id, files)) as? JsonPrimitive)?.contentOrNull
        check(!thread.isNullOrBlank()) { "Risposta del server non valida." }
        return thread
    }

    override suspend fun saveDraft(id: String, files: List<InternalAttachment>) {
        call("internal-save-draft", fields(id, files))
    }

    override suspend fun deleteDraftFiles(paths: List<String>) {
        if (paths.isNotEmpty()) repository.internalCommunications("internal-file-delete", buildJsonObject {
            put("paths", JsonArray(paths.map(::JsonPrimitive)))
        })
    }

    override suspend fun openFile(context: Context, file: InternalAttachment) {
        val bytes = files.read(file.path)
        val extension = file.path.substringAfterLast('.', "").lowercase()
        val type = when (extension) {
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            "pdf" -> "application/pdf"
            "txt" -> "text/plain"
            "doc" -> "application/msword"
            "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            "xls" -> "application/vnd.ms-excel"
            "xlsx" -> "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            else -> "application/octet-stream"
        }
        openCachedAttachment(context, bytes, extension, type)
    }
}

internal suspend fun openCachedAttachment(context: Context, bytes: ByteArray, extension: String, type: String) {
    val path = withContext(Dispatchers.IO) {
        val directory = File(context.cacheDir, "internal-attachments")
        if (!directory.exists() && !directory.mkdirs()) throw IOException("Impossibile creare la cache allegati.")
        val target = File(directory, "${UUID.randomUUID()}.${extension.filter { it.isLetterOrDigit() }.take(10).ifBlank { "bin" }}")
        target.outputStream().use { it.write(bytes) }
        target
    }
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", path)
    context.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, type).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
}
