package it.zgimpianti.amministratori

import it.zgimpianti.dipendenti.data.internalUploadId
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.util.Base64

class AdminInternalFilesTest {
    @Test fun retryKeepsUploadIdentityWithoutSharingItAcrossFilesOrMessages() {
        val first = internalUploadId("message-1", "content://file/1", "application/pdf")
        assertEquals(first, internalUploadId("message-1", "content://file/1", "application/pdf"))
        assertNotEquals(first, internalUploadId("message-1", "content://file/2", "application/pdf"))
        assertNotEquals(first, internalUploadId("message-2", "content://file/1", "application/pdf"))
    }

    @Test fun uploadAndReadSplitLargeFilesAndKeepCleanupWarning() = runTest {
        val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
        val pieces = mutableListOf<ByteArray>()
        val content = ByteArray(internalChunkBytes + 13) { (it % 251).toByte() }
        val repository = object : AdminRepository by fake {
            override suspend fun internalCommunications(action: String, fields: JsonObject): JsonObject = when (action) {
                "internal-file-chunk" -> {
                    pieces.add(Base64.getDecoder().decode(fields.text("data")))
                    buildJsonObject { put("index", fields.getValue("index")) }
                }
                "internal-file-finish" -> {
                    assertEquals(2, fields.text("chunks").toInt())
                    buildJsonObject { put("path", "file"); put("warning", "Pulizia non riuscita") }
                }
                "internal-file-read" -> {
                    val offset = fields.text("offset").toInt()
                    buildJsonObject {
                        put("size", content.size); put("offset", offset)
                        put("data", Base64.getEncoder().encodeToString(content.copyOfRange(offset, minOf(offset + internalChunkBytes, content.size))))
                    }
                }
                else -> error("Operazione inattesa")
            }
        }
        val files = AdminInternalFiles(repository)
        val result = files.upload("t", "m", "u", "application/pdf", content)
        assertEquals("file", result.path)
        assertEquals("Pulizia non riuscita", result.warning)
        assertEquals(internalChunkBytes, pieces.first().size)
        assertEquals(13, pieces.last().size)
        assertArrayEquals(content, files.read(result.path))
    }

    @Test fun downloadRejectsEmptyOrIncorrectResponse() = runTest {
        val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
        val repository = object : AdminRepository by fake {
            override suspend fun internalCommunications(action: String, fields: JsonObject) =
                buildJsonObject { put("size", 3); put("offset", 0); put("data", "") }
        }
        try {
            AdminInternalFiles(repository).read("file")
            fail("Risposta vuota accettata")
        } catch (_: IllegalStateException) {
        }
    }
}
