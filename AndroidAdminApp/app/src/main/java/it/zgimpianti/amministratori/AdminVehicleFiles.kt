package it.zgimpianti.amministratori

import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.security.MessageDigest

internal class AdminVehicleFiles(private val repository: AdminRepository) {
    suspend fun read(vehicleId: String, documentId: String): Pair<ByteArray, String> {
        var type: String? = null
        var digest: String? = null
        val bytes = readAttachmentChunks { offset ->
            val response = repository.vehicles("vehicles-read-document", buildJsonObject {
                put("vehicle_id", vehicleId); put("id", documentId); put("offset", offset)
            })
            val received = response.text("mime_type")
            check(received in setOf("application/pdf", "image/jpeg", "image/png", "image/gif", "image/webp") &&
                (type == null || type == received)) { "Formato documento non valido." }
            type = received
            val receivedDigest = response.text("sha256")
            check(receivedDigest.matches(Regex("[0-9a-f]{64}")) && (digest == null || digest == receivedDigest)) {
                "Il documento e cambiato durante il download. Riprova."
            }
            digest = receivedDigest
            response
        }
        val actualDigest = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        check(actualDigest == digest) { "Download del documento non valido. Riprova." }
        return bytes to checkNotNull(type)
    }
}
