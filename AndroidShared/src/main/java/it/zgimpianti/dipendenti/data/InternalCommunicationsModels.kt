package it.zgimpianti.dipendenti.data

import android.content.Context
import java.util.UUID

internal fun internalUploadId(messageId: String, uri: String, mime: String): String =
    UUID.nameUUIDFromBytes("$messageId\u0000$uri\u0000$mime".toByteArray(Charsets.UTF_8)).toString()

internal data class InternalThread(
    val id: String, val subject: String, val creator: String, val updatedAt: String,
    val unread: Int, val isDraft: Boolean = false, val hasDraft: Boolean = false
)
internal data class InternalAttachment(val path: String, val name: String)
internal data class InternalDraft(
    val id: String, val subject: String, val body: String, val attachments: List<InternalAttachment>,
    val isNewThread: Boolean
)
internal data class InternalMessage(
    val id: String, val senderId: String, val sender: String, val body: String,
    val publishedAt: String, val attachments: List<InternalAttachment>
)
internal data class PreparedInternalMessage(val threadId: String, val published: Boolean)
internal data class InternalUpload(val path: String, val warning: String? = null)

internal interface InternalCommunicationsService {
    suspend fun threads(): List<InternalThread>
    suspend fun draft(threadId: String): InternalDraft?
    suspend fun messages(threadId: String): List<InternalMessage>
    suspend fun markRead(threadId: String, through: String)
    suspend fun prepare(id: String, threadId: String?, subject: String, body: String): PreparedInternalMessage
    suspend fun upload(threadId: String, messageId: String, uploadId: String, extension: String, bytes: ByteArray, contentType: String): InternalUpload
    suspend fun publish(id: String, files: List<InternalAttachment>): String
    suspend fun saveDraft(id: String, files: List<InternalAttachment>)
    suspend fun deleteDraftFiles(paths: List<String>)
    suspend fun openFile(context: Context, file: InternalAttachment)
}
