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
class AdminHoursTest {
    private val row = buildJsonObject {
        put("id", "r"); put("user_id", "u"); put("data", "2026-11-30")
        put("stato", "pending"); put("tipo", "normale"); put("updated_at", "2026-12-01T10:00:00Z")
    }
    private val user = buildJsonObject { put("id", "u"); put("nome", "Anna"); put("cognome", "Rossi") }

    @Test fun filtersByNameTypeAndStatus() {
        assertEquals(listOf(row), filterHours(listOf(row), listOf(user), "rossi", "normale", "pending"))
        assertTrue(filterHours(listOf(row), listOf(user), "rossi", "ferie", "").isEmpty())
        assertEquals("1h 30m", hoursLabel(1.5))
    }

    @Test fun approvedSummaryUsesDailyBandsInsteadOfSavedAttendanceType() {
        val morning = buildJsonObject {
            put("id", "morning"); put("user_id", "u"); put("data", "2026-11-06")
            put("giorno", "2026-11-06"); put("tipo", "normale"); put("stato", "approved")
            put("ora_ingresso", "08:00"); put("ora_uscita", "16:00")
            put("ingresso_at", "2026-11-06T07:00:00Z"); put("uscita_at", "2026-11-06T15:00:00Z")
            put("data_uscita", "2026-11-06"); put("calcolo_versione", 2); put("ore_giornaliere", 8.0)
        }
        val evening = JsonObject(morning + mapOf(
            "id" to JsonPrimitive("evening"),
            "tipo" to JsonPrimitive("straordinario"),
            "ora_ingresso" to JsonPrimitive("17:00"),
            "ora_uscita" to JsonPrimitive("18:30"),
            "ingresso_at" to JsonPrimitive("2026-11-06T16:00:00Z"),
            "uscita_at" to JsonPrimitive("2026-11-06T17:30:00Z"),
            "ore_giornaliere" to JsonPrimitive("1.5")
        ))

        val summary = adminHoursBreakdown(listOf(morning, evening))
        assertEquals(9.5, summary.total, 0.001)
        assertEquals(8.0, summary.ordinary, 0.001)
        assertEquals(1.5, summary.overtime, 0.001)
    }

    @Test fun liveStatusPrioritizesAbsencesAndFlagsOldShifts() {
        val open = buildJsonObject { put("data", "2020-01-01"); put("ora_ingresso", "08:00"); put("ora_uscita", JsonNull) }
        val stale = buildJsonObject { put("row", open); put("openCount", 2); put("needsReview", true) }
        assertEquals("Turno aperto da verificare", hoursLiveLabel(stale))
        val absent = JsonObject(stale + ("absence" to buildJsonObject { put("tipo", "Ferie"); put("data_fine", "2026-12-01") }))
        assertEquals("Ferie · fino al 2026-12-01 · turno aperto da verificare", hoursLiveLabel(absent))
        assertEquals("Fuori sede", hoursLiveLabel(buildJsonObject { put("row", JsonNull) }))
    }

    @Test fun failedLiveRefreshRemovesStalePresenceAndReportsError() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            var fail = false
            val repository = object : AdminRepository by fake {
                override suspend fun hours(action: String, fields: JsonObject): JsonObject = when (action) {
                    "hours-load" -> buildJsonObject {
                        put("records", JsonArray(emptyList())); put("pending", JsonArray(emptyList()))
                        put("daily", JsonArray(emptyList())); put("users", JsonArray(listOf(user)))
                    }
                    "hours-live" -> {
                        if (fail) throw IOException("offline")
                        buildJsonObject {
                            put("updated_at", "2026-12-01T10:00:00Z")
                            put("employees", JsonArray(listOf(buildJsonObject { put("user", user) })))
                        }
                    }
                    else -> error("Operazione inattesa")
                }
            }
            val model = AdminViewModel(repository)
            model.openHours("2026-12-01", "2026-12-31")
            model.refreshHoursLive()
            assertNotNull(model.state.value.hoursLive)
            fail = true
            model.refreshHoursLive()
            assertNull(model.state.value.hoursLive)
            assertNotNull(model.state.value.error)
            fail = false
            model.refreshHoursLive()
            assertNotNull(model.state.value.hoursLive)
            assertNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun exportPreservesUnknownHoursAndEscapesSpreadsheetFormulas() {
        val employee = JsonObject(user + ("ruolo" to JsonPrimitive("tecnico")))
        val night = buildJsonObject {
            put("id", "r"); put("user_id", "u"); put("data", "2026-11-30")
            put("stato", "approved"); put("tipo", "straordinario"); put("ore", 2.5)
            put("ore_ordinarie_giorno", 1.5); put("ore_straordinarie_giorno", 1.0)
            put("ore_festive_giorno", 0.0); put("ore_notturne_giorno", 2.0)
            put("ore_notturne_festive", 0.0); put("stato_calcolo_fasce", "Calcolato"); put("note", "=1+1")
        }
        val open = JsonObject(night + mapOf(
            "id" to JsonPrimitive("s"),
            "ore" to JsonNull,
            "ore_ordinarie_giorno" to JsonNull,
            "ore_straordinarie_giorno" to JsonNull,
            "ore_festive_giorno" to JsonNull,
            "ore_notturne_giorno" to JsonNull,
            "ore_notturne_festive" to JsonNull,
            "stato_calcolo_fasce" to JsonPrimitive("Da verificare"),
            "note" to JsonPrimitive("\tformula")
        ))
        val csv = hoursCsv(listOf(night, open), listOf(employee), "rossi", "", "")
        assertTrue(csv.contains("\"2.50\",\"1.50\",\"1.00\",\"0.00\",\"2.00\",\"0.00\",\"Calcolato\""))
        assertTrue(csv.contains("\"\",\"\",\"\",\"\",\"\",\"\",\"Da verificare\""))
        assertTrue(csv.contains("\"'=1+1\""))
        assertTrue(csv.contains("\"'\tformula\""))
        assertEquals(1, hoursCsv(listOf(night), listOf(employee), "", "ferie", "").trim().lines().size)
    }

    @Test fun exportUsesFreshAuthorizedDataAndSurfacesFailure() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            var fail = false
            val repository = object : AdminRepository by fake {
                override suspend fun hours(action: String, fields: JsonObject): JsonObject = when (action) {
                    "hours-load" -> buildJsonObject {
                        put("records", JsonArray(emptyList())); put("pending", JsonArray(emptyList()))
                        put("daily", JsonArray(emptyList())); put("users", JsonArray(listOf(user)))
                    }
                    "hours-export" -> {
                        assertEquals("2026-12-01", fields.text("start"))
                        assertEquals("2026-12-31", fields.text("end"))
                        if (fail) throw IOException("offline")
                        buildJsonObject {
                            put("rows", JsonArray(listOf(JsonObject(row + mapOf(
                                "ore" to JsonNull,
                                "ore_ordinarie_giorno" to JsonNull,
                                "ore_straordinarie_giorno" to JsonNull,
                                "ore_festive_giorno" to JsonNull,
                                "ore_notturne_giorno" to JsonNull,
                                "ore_notturne_festive" to JsonNull,
                                "stato_calcolo_fasce" to JsonPrimitive("Da verificare")
                            )))))
                            put("users", JsonArray(listOf(user)))
                        }
                    }
                    else -> error("Operazione inattesa")
                }
            }
            val model = AdminViewModel(repository)
            model.openHours("2026-12-01", "2026-12-31")
            var csv = ""
            model.exportHours("2026-12-01", "2026-12-31", "rossi", "", "") { csv = it }
            assertTrue(csv.contains("Anna Rossi"))
            model.exportHours("2026-12-01", "2026-12-31", "rossi", "", "pending", "Completa l'invio nell'app scelta.") { csv = it }
            assertEquals("Completa l'invio nell'app scelta.", model.state.value.notice)
            assertTrue(csv.contains("Anna Rossi"))
            fail = true
            var wrote = false
            model.exportHours("2026-12-01", "2026-12-31", "", "", "") { wrote = true }
            assertFalse(wrote)
            assertNotNull(model.state.value.error)
            assertNull(model.state.value.notice)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun decisionPreservesResultWhenRefreshFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            var failRefresh = false
            val repository = object : AdminRepository by fake {
                override suspend fun hours(action: String, fields: JsonObject): JsonObject {
                    if (action == "hours-load") {
                        if (failRefresh) throw IOException("offline")
                        return buildJsonObject {
                            put("records", JsonArray(listOf(row))); put("pending", JsonArray(listOf(row)))
                            put("daily", JsonArray(listOf(row))); put("users", JsonArray(listOf(user)))
                        }
                    }
                    assertEquals("2026-12-01T10:00:00Z", fields.text("expected_updated_at"))
                    return buildJsonObject {
                        put("record", JsonObject(row + ("stato" to JsonPrimitive("approved"))))
                        put("message", "Timbratura approvata.")
                    }
                }
            }
            val model = AdminViewModel(repository)
            model.openHours("2026-12-01", "2026-12-31")
            failRefresh = true
            var saved = false
            model.decideHours(row, "approved", "") { saved = true }
            assertTrue(saved)
            assertTrue(model.state.value.hoursData.wkRows("pending").isEmpty())
            assertEquals("approved", model.state.value.hoursData.wkRows("records").single().text("stato"))
            assertEquals("approved", model.state.value.hoursData.wkRows("daily").single().text("stato"))
            assertEquals("Timbratura approvata.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun deletionRemovesAllLocalRowsWhenRefreshFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            var deleted = false
            val repository = object : AdminRepository by fake {
                override suspend fun hours(action: String, fields: JsonObject): JsonObject {
                    if (action == "hours-load") {
                        if (deleted) throw IOException("offline")
                        return buildJsonObject {
                            put("records", JsonArray(listOf(row))); put("pending", JsonArray(listOf(row)))
                            put("daily", JsonArray(listOf(row, row))); put("users", JsonArray(listOf(user)))
                        }
                    }
                    assertEquals("hours-delete", action)
                    assertEquals("2026-12-01T10:00:00Z", fields.text("expected_updated_at"))
                    deleted = true
                    return buildJsonObject { put("id", "r"); put("message", "Timbratura eliminata.") }
                }
            }
            val model = AdminViewModel(repository)
            model.openHours("2026-12-01", "2026-12-31")
            var callback = false
            model.deleteHours(row) { callback = true }
            assertTrue(callback)
            listOf("records", "pending", "daily").forEach { assertTrue(model.state.value.hoursData.wkRows(it).isEmpty()) }
            assertEquals("Timbratura eliminata.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun editRetainsSavedRecordAndHidesStaleTotalsWhenRefreshFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            var edited = false
            val repository = object : AdminRepository by fake {
                override suspend fun hours(action: String, fields: JsonObject): JsonObject = when (action) {
                    "hours-load" -> {
                        if (edited) throw IOException("offline")
                        buildJsonObject {
                            put("records", JsonArray(listOf(row))); put("pending", JsonArray(listOf(row)))
                            put("daily", JsonArray(listOf(row))); put("users", JsonArray(listOf(user)))
                        }
                    }
                    "hours-edit" -> {
                        edited = true
                        buildJsonObject { put("record", JsonObject(row + ("note" to JsonPrimitive("Corretto")))); put("message", "Timbratura modificata.") }
                    }
                    else -> error("Operazione inattesa")
                }
            }
            val model = AdminViewModel(repository)
            model.openHours("2026-11-01", "2026-11-30")
            var callback = false
            model.editHours(buildJsonObject { put("id", "r") }) { callback = true }
            assertTrue(callback)
            assertEquals("Corretto", model.state.value.hoursData.wkRows("records").single().text("note"))
            assertTrue(model.state.value.hoursDataStale)
            assertNotNull(model.state.value.error)
            assertEquals("Timbratura modificata.", model.state.value.notice)
        } finally { Dispatchers.resetMain() }
    }
}
