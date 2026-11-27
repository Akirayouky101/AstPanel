package it.zgimpianti.amministratori

import kotlinx.serialization.json.*
import java.io.ByteArrayOutputStream
import java.util.Base64

internal const val internalChunkBytes = 2 * 1024 * 1024
internal const val internalFileLimit = 10 * 1024 * 1024

internal data class InternalUploadedFile(val path: String, val warning: String?)

internal class AdminInternalFiles(private val repository: AdminRepository) {
    suspend fun upload(thread: String, message: String, upload: String, mime: String, bytes: ByteArray): InternalUploadedFile {
        require(bytes.isNotEmpty() && bytes.size <= internalFileLimit) { "Ogni allegato deve essere tra 1 byte e 10 MB." }
        val common = buildJsonObject {
            put("thread_id", thread); put("message_id", message); put("upload_id", upload); put("content_type", mime)
        }
        val chunks = (bytes.size + internalChunkBytes - 1) / internalChunkBytes
        repeat(chunks) { index ->
            val start = index * internalChunkBytes
            val data = Base64.getEncoder().encodeToString(bytes.copyOfRange(start, minOf(start + internalChunkBytes, bytes.size)))
            val response = repository.internalCommunications("internal-file-chunk", JsonObject(common + mapOf(
                "index" to JsonPrimitive(index), "data" to JsonPrimitive(data))))
            check((response["index"] as? JsonPrimitive)?.intOrNull == index) { "Risposta di caricamento non valida." }
        }
        val response = repository.internalCommunications("internal-file-finish", JsonObject(common + ("chunks" to JsonPrimitive(chunks))))
        val path = response.text("path")
        check(path.isNotBlank()) { "Risposta di caricamento non valida." }
        return InternalUploadedFile(path, response.text("warning").takeIf { it.isNotBlank() })
    }

    suspend fun read(path: String): ByteArray {
        return readAttachmentChunks { offset ->
            repository.internalCommunications("internal-file-read", buildJsonObject {
                put("path", path); put("offset", offset)
            })
        }
    }
}

internal suspend fun readAttachmentChunks(fetch: suspend (Int) -> JsonObject): ByteArray {
    val output = ByteArrayOutputStream()
    var total: Int? = null
    do {
        val response = fetch(output.size())
        val size = (response["size"] as? JsonPrimitive)?.intOrNull
        val offset = (response["offset"] as? JsonPrimitive)?.intOrNull
        check(size != null && size in 1..internalFileLimit && (total == null || total == size) && offset == output.size()) {
            "Risposta di download non valida."
        }
        total = size
        val chunk = try {
            Base64.getDecoder().decode(response.text("data"))
        } catch (_: IllegalArgumentException) {
            throw IllegalStateException("Risposta di download non valida.")
        }
        check(chunk.isNotEmpty() && chunk.size <= internalChunkBytes && chunk.size <= size - output.size()) {
            "Risposta di download non valida."
        }
        output.write(chunk)
    } while (output.size() < total)
    return output.toByteArray()
}
