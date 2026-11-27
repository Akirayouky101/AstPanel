package it.zgimpianti.amministratori

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

@OptIn(ExperimentalCoroutinesApi::class)
class AdminPushTest {
    private val user = "00000000-0000-4000-8000-000000000001"
    private val request = "00000000-0000-4000-8000-000000000002"
    private val event = "00000000-0000-4000-8000-000000000003"
    private val now = Instant.parse("2026-01-01T10:00:00Z")
    private val data = mapOf("type" to "admin_request", "employee_id" to user, "entity_id" to request,
        "event_id" to event, "expires_at" to "2026-01-01T10:01:00Z")

    @Test fun `notifications require correct type valid ids and unexpired event`() {
        assertEquals(AdminPushTarget(user, request, event, "admin_request"), adminPushTarget(data, now))
        assertEquals(AdminPushTarget(user, request, event, "admin_internal"), adminPushTarget(data + ("type" to "admin_internal"), now))
        assertNull(adminPushTarget(data + ("type" to "task"), now))
        assertNull(adminPushTarget(data + ("employee_id" to "bad"), now))
        assertNull(adminPushTarget(data - "expires_at", now))
        assertNull(adminPushTarget(data, now.plusSeconds(60)))
    }

    @Test fun `logout shows warning when server token revocation was not confirmed`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser(user, "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            val model = AdminViewModel(fake) { "Revoca non confermata." }
            model.signOut()
            assertEquals(AccessGate.LOGIN, model.state.value.gate)
            assertEquals("Revoca non confermata.", model.state.value.notice)
            assertFalse(fake.authenticated)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun `internal notification opens thread only after successful access check`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser(user, "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            var allowed = false
            val repository = object : AdminRepository by fake {
                override suspend fun internalCommunications(action: String, fields: JsonObject): JsonObject {
                    check(action == "internal-threads")
                    if (!allowed) throw AdminApiException(403, "ACCESS_DENIED", "Accesso negato.")
                    return buildJsonObject { put("result", JsonArray(emptyList())) }
                }
            }
            val model = AdminViewModel(repository)
            model.openInternalCommunications(request)
            assertEquals(AdminPage.HOME, model.state.value.page)
            allowed = true
            model.openInternalCommunications(request)
            assertEquals(AdminPage.INTERNAL_COMMUNICATIONS, model.state.value.page)
            assertEquals(request, model.state.value.internalOpenId)
        } finally { Dispatchers.resetMain() }
    }
}
