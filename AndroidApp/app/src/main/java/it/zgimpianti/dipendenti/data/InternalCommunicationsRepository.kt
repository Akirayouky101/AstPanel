package it.zgimpianti.dipendenti.data

import android.content.Context
import android.content.Intent
import android.net.Uri
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.storage.storage
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlin.time.Duration.Companion.minutes

internal object InternalCommunicationsRepository : InternalCommunicationsService {
    private val client get() = SupabaseRepository.client

    override suspend fun threads(): List<InternalThread> = client.postgrest.rpc("list_internal_threads")
        .decodeAs<JsonArray>().map { value ->
            val row = value.jsonObject
            InternalThread(row.text("id"), row.text("subject"), row.text("creator"), row.text("updated_at"),
                row["unread"]?.jsonPrimitive?.intOrNull ?: 0,
                row["is_draft"]?.jsonPrimitive?.contentOrNull == "true",
                row["has_draft"]?.jsonPrimitive?.contentOrNull == "true")
        }

    override suspend fun draft(threadId: String): InternalDraft? {
        val value = client.postgrest.rpc("get_internal_draft", buildJsonObject {
            put("conversation", threadId)
        }).decodeAs<JsonElement>()
        if (value == JsonNull) return null
        val row = value.jsonObject
        return InternalDraft(row.text("id"), row.text("subject"), row.text("body"),
            row["attachments"]?.jsonArray.orEmpty().map { file ->
                InternalAttachment(file.jsonObject.text("path"), file.jsonObject.text("name"))
            }, row["is_new_thread"]?.jsonPrimitive?.contentOrNull == "true")
    }

    override suspend fun messages(threadId: String): List<InternalMessage> = client.postgrest.rpc("get_internal_messages",
        buildJsonObject { put("conversation", threadId) }).decodeAs<JsonArray>().map { value ->
        val row = value.jsonObject
        InternalMessage(row.text("id"), row.text("sender_id"), row.text("sender"), row.text("body"), row.text("published_at"),
            row.getValue("attachments").jsonArray.map { file ->
                InternalAttachment(file.jsonObject.text("path"), file.jsonObject.text("name"))
            })
    }

    override suspend fun markRead(threadId: String, through: String) {
        client.postgrest.rpc("read_internal_thread", buildJsonObject {
            put("conversation", threadId); put("through_time", through)
        })
    }

    override suspend fun prepare(id: String, threadId: String?, subject: String, body: String): PreparedInternalMessage {
        val row = client.postgrest.rpc("prepare_internal_message", buildJsonObject {
            put("message_id", id); put("conversation", threadId); put("title", subject); put("message_body", body)
        }).decodeAs<JsonObject>()
        return PreparedInternalMessage(row.text("thread_id"), row["published"] == JsonPrimitive(true))
    }

    override suspend fun upload(threadId: String, messageId: String, uploadId: String, extension: String, bytes: ByteArray, contentType: String): InternalUpload {
        val path = "$threadId/$messageId/allegato-$uploadId.$extension"
        require(bytes.isNotEmpty() && bytes.size <= 10 * 1024 * 1024) { "Ogni allegato deve essere tra 1 byte e 10 MB." }
        client.storage.from("internal-communications").upload(path, bytes) {
            upsert = true
            this.contentType = io.ktor.http.ContentType.parse(contentType)
        }
        return InternalUpload(path)
    }

    override suspend fun publish(id: String, files: List<InternalAttachment>): String =
        client.postgrest.rpc("publish_internal_message", buildJsonObject {
            put("message_id", id)
            put("files", JsonArray(files.map { file -> buildJsonObject { put("path", file.path); put("name", file.name) } }))
        }).decodeAs<String>()

    override suspend fun saveDraft(id: String, files: List<InternalAttachment>) {
        client.postgrest.rpc("save_internal_draft", buildJsonObject {
            put("message_id", id)
            put("files", JsonArray(files.map { file -> buildJsonObject { put("path", file.path); put("name", file.name) } }))
        })
    }

    override suspend fun deleteDraftFiles(paths: List<String>) {
        if (paths.isNotEmpty()) client.storage.from("internal-communications").delete(paths)
    }

    override suspend fun openFile(context: Context, file: InternalAttachment) {
        val url = client.storage.from("internal-communications").createSignedUrl(file.path, 5.minutes)
        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
    }

    private fun JsonObject.text(name: String): String = get(name)?.jsonPrimitive?.contentOrNull.orEmpty()
}
