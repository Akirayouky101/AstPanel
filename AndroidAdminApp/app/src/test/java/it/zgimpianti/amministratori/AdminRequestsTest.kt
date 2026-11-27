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

@OptIn(ExperimentalCoroutinesApi::class)
class AdminRequestsTest {
    private val row = buildJsonObject {
        put("id", "r1"); put("user_id", "u1"); put("titolo", "Ferie estive"); put("descrizione", "Agosto")
        put("tipo", "ferie"); put("priorita", "alta"); put("stato", "pendente"); put("updated_at", "2026-01-01T10:00:00Z")
    }
    private val user = buildJsonObject { put("id", "u1"); put("nome", "Anna"); put("cognome", "Rossi"); put("email", "anna@example.test") }

    @Test fun `search and filters handle employee names and legacy statuses`() {
        assertEquals(listOf(row), filterRequests(listOf(row), listOf(user), "rossi", "ferie", "In attesa", "alta"))
        assertTrue(filterRequests(listOf(row), listOf(user), "rossi", "materiali", "", "").isEmpty())
        assertEquals("In attesa", requestState("pending"))
        assertEquals("Approvata", requestState("approved"))
    }

    @Test fun `decision preserves saved result if refresh fails and revocation clears data`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            val calls = mutableListOf<Pair<String, JsonObject>>()
            var failRefresh = false
            val repo = object : AdminRepository by fake {
                override suspend fun requests(action: String, fields: JsonObject): JsonObject {
                    calls += action to fields
                    if (action == "requests-load") {
                        if (failRefresh) throw IOException("offline")
                        return buildJsonObject { put("requests", JsonArray(listOf(row))); put("users", JsonArray(listOf(user))) }
                    }
                    assertEquals("pendente", fields.text("expected_state"))
                    assertEquals("2026-01-01T10:00:00Z", fields.text("expected_updated_at"))
                    return buildJsonObject {
                        put("record", JsonObject(row + ("stato" to JsonPrimitive("approvata"))))
                        put("message", "Richiesta approvata.")
                    }
                }
            }
            val model = AdminViewModel(repo)
            model.openRequests()
            assertEquals(AdminPage.REQUESTS, model.state.value.page)
            failRefresh = true
            var saved = false
            model.decideRequest(row, "approvata", "ok") { saved = true }
            assertTrue(saved)
            assertEquals("approvata", model.state.value.requestsData.wkRows("requests").single().text("stato"))
            assertEquals("Richiesta approvata.", model.state.value.notice)
            assertNotNull(model.state.value.error)
            fake.sessionError = AdminApiException(403, "ADMIN_APP_ACCESS_DENIED", "Revocato")
            model.refreshAccess()
            assertEquals(AccessGate.BLOCKED, model.state.value.gate)
            assertTrue(model.state.value.requestsData.isEmpty())
            assertEquals(listOf("requests-load", "requests-decide", "requests-load"), calls.map { it.first })
        } finally { Dispatchers.resetMain() }
    }
}
