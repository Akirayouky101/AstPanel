package it.zgimpianti.amministratori

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.security.MessageDigest
import java.util.Base64

@OptIn(ExperimentalCoroutinesApi::class)
class AdminVehiclesTest {
    @Test fun filtersFleetByPlateOwnershipAndStatus() {
        val vehicle = buildJsonObject { put("nome", "Furgone"); put("targa", "AB123"); put("proprieta", "aziendale"); put("stato", "in_uso") }
        assertEquals(listOf(vehicle), filterVehicles(listOf(vehicle), "ab123", "aziendale", "in_uso"))
        assertTrue(filterVehicles(listOf(vehicle), "", "noleggio", "").isEmpty())
    }

    @Test fun completedAssignmentRemainsUpdatedWhenRefreshFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo")).apply { authenticated = true }
            val assignment = buildJsonObject { put("id", "a"); put("stato", "attiva"); put("updated_at", "2026-11-25T10:00:00Z") }
            var completed = false
            val repository = object : AdminRepository by fake {
                override suspend fun vehicles(action: String, fields: JsonObject): JsonObject {
                    if (action == "vehicles-load") {
                        if (completed) throw IOException("offline")
                        return buildJsonObject { put("vehicles", JsonArray(emptyList())); put("users", JsonArray(emptyList())); put("assignments", JsonArray(listOf(assignment))) }
                    }
                    assertEquals("vehicles-complete-assignment", action)
                    assertEquals("2026-11-25T10:00:00Z", fields.text("expected_updated_at"))
                    completed = true
                    return buildJsonObject {
                        put("record", JsonObject(assignment + ("stato" to JsonPrimitive("completata"))))
                        put("message", "Assegnazione completata.")
                    }
                }
            }
            val model = AdminViewModel(repository)
            model.openVehicles()
            var saved = false
            model.completeVehicleAssignment(assignment) { saved = true }
            assertTrue(saved)
            assertEquals("completata", model.state.value.vehiclesData.wkRows("assignments").single().text("stato"))
            assertEquals("Assegnazione completata.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun savedVehicleRemainsVisibleWhenRefreshFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo")).apply { authenticated = true }
            val old = buildJsonObject { put("id", "v"); put("nome", "Prima"); put("stato", "in_uso") }
            var saved = false
            val repository = object : AdminRepository by fake {
                override suspend fun vehicles(action: String, fields: JsonObject): JsonObject {
                    if (action == "vehicles-load") {
                        if (saved) throw IOException("offline")
                        return buildJsonObject { put("vehicles", JsonArray(listOf(old))); put("users", JsonArray(emptyList())); put("assignments", JsonArray(emptyList())) }
                    }
                    assertEquals("vehicles-save", action)
                    saved = true
                    return buildJsonObject {
                        put("record", JsonObject(old + ("nome" to JsonPrimitive("Dopo"))))
                        put("message", "Mezzo aggiornato.")
                    }
                }
            }
            val model = AdminViewModel(repository)
            model.openVehicles()
            var callback = false
            model.saveVehicle(buildJsonObject { put("id", "v") }) { callback = true }
            assertTrue(callback)
            assertEquals("Dopo", model.state.value.vehiclesData.wkRows("vehicles").single().text("nome"))
            assertEquals("Mezzo aggiornato.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun savedMaintenanceIsRetainedWhenDetailRefreshFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
            val record = buildJsonObject { put("id", "m"); put("vehicle_id", "v"); put("descrizione", "Tagliando") }
            val repository = object : AdminRepository by fake {
                override suspend fun vehicles(action: String, fields: JsonObject): JsonObject = when (action) {
                    "vehicles-add-maintenance" -> buildJsonObject { put("record", record); put("message", "Manutenzione registrata.") }
                    "vehicles-detail" -> throw IOException("offline")
                    else -> error("Operazione inattesa")
                }
            }
            val model = AdminViewModel(repository)
            var saved: JsonObject? = null
            var refreshed = false
            model.addVehicleMaintenance(record, { saved = it }, { refreshed = true })
            assertEquals(record, saved)
            assertFalse(refreshed)
            assertEquals("Manutenzione registrata.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun vehicleDocumentChecksMimeAcrossChunks() = runTest {
        val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
        var changedMime = false
        var changedDigest = false
        val content = ByteArray(internalChunkBytes + 1) { 42 }
        val digest = MessageDigest.getInstance("SHA-256").digest(content).joinToString("") { "%02x".format(it) }
        val repository = object : AdminRepository by fake {
            override suspend fun vehicles(action: String, fields: JsonObject): JsonObject {
                assertEquals("vehicles-read-document", action)
                assertEquals("v", fields.text("vehicle_id"))
                assertEquals("d", fields.text("id"))
                val offset = fields.text("offset").toInt()
                return buildJsonObject {
                    put("size", content.size)
                    put("offset", offset)
                    put("mime_type", if (changedMime && offset > 0) "image/png" else "application/pdf")
                    put("sha256", if (changedDigest && offset > 0) "0".repeat(64) else digest)
                    put("data", Base64.getEncoder().encodeToString(content.copyOfRange(offset, minOf(offset + internalChunkBytes, content.size))))
                }
            }
        }
        val files = AdminVehicleFiles(repository)
        val (bytes, type) = files.read("v", "d")
        assertArrayEquals(content, bytes)
        assertEquals("application/pdf", type)
        changedMime = true
        try {
            files.read("v", "d")
            fail("Cambio MIME accettato")
        } catch (_: IllegalStateException) {
        }
        changedMime = false
        changedDigest = true
        try {
            files.read("v", "d")
            fail("Cambio contenuto accettato")
        } catch (_: IllegalStateException) {
        }
    }
}
