package it.zgimpianti.amministratori

import org.junit.Assert.*
import org.junit.Test
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.time.YearMonth
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain

@OptIn(ExperimentalCoroutinesApi::class)
class AdminCalendarTest {
    @Test fun closedTasksAreNotEligibleForReturns() {
        listOf("completato", "completata", "annullato", "annullata").forEach { state ->
            assertFalse(taskIsOpen(buildJsonObject { put("stato", state) }))
        }
        assertTrue(taskIsOpen(buildJsonObject { put("stato", "in_corso") }))
    }

    @Test fun createdReturnRemainsInCalendarWhenReloadFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            var created = false
            val repository = object : AdminRepository by fake {
                override suspend fun calendar(action: String, fields: JsonObject): JsonObject = when (action) {
                    "calendar-load" -> if (created) throw IOException("offline") else
                        Json.parseToJsonElement("""{"blocks":[],"users":[],"tasks":[]}""").jsonObject
                    "tasks-load" -> Json.parseToJsonElement("""{"tasks":[],"users":[]}""").jsonObject
                    "tasks-create-options" -> Json.parseToJsonElement("""{"clients":[{"id":"c","ragione_sociale":"Cliente"}],"products":[],"quotes":[]}""").jsonObject
                    "tasks-create" -> {
                        created = true
                        Json.parseToJsonElement("""{"record":{"id":"r","titolo":"Rientro","parent_task_id":"p","data_inizio":"2026-12-20","scadenza":"2026-12-20"},"message":"Salvato."}""").jsonObject
                    }
                    else -> error("Operazione inattesa")
                }
            }
            val model = AdminViewModel(repository)
            model.openCalendar()
            model.prepareCalendarTaskCreation {}
            var closed = false
            model.createCalendarTask("tasks-create", Json.parseToJsonElement("""{"id":"r","data":{"cliente_id":"c","dipendenti":["u"]}}""").jsonObject) { closed = true }
            assertTrue(closed)
            val saved = model.state.value.calendarData.wkRows("tasks").single()
            assertEquals("p", saved.text("parent_task_id"))
            assertEquals("Cliente", taskClientName(saved))
            assertEquals("Salvato.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun monthGridStartsOnMondayAndIncludesLeapDays() {
        val february = calendarMonthCells(YearMonth.of(2028, 2))
        assertEquals(35, february.size)
        assertNull(february.first())
        assertEquals(LocalDate.of(2028, 2, 1), february[1])
        assertEquals(LocalDate.of(2028, 2, 29), february[29])
        assertNull(february.last())
        val monday = calendarMonthCells(YearMonth.of(2021, 2))
        assertEquals(28, monday.size)
        assertEquals(LocalDate.of(2021, 2, 1), monday.first())
        assertEquals(LocalDate.of(2021, 2, 28), monday.last())
    }

    @Test fun validatesDatesAndTimeIntervals() {
        assertTrue(calendarDatesValid("2028-02-29", "2028-03-01"))
        assertFalse(calendarDatesValid("2027-02-29", "2027-03-01"))
        assertFalse(calendarDatesValid("2028-03-02", "2028-03-01"))
        assertTrue(calendarTimesValid("08:00", "12:30"))
        assertFalse(calendarTimesValid("12:30", "12:30"))
        assertFalse(calendarTimesValid("25:00", "26:00"))
    }

    @Test fun explicitSchedulesAndWeekendsFollowCalendarRules() {
        val multi = buildJsonObject { put("id", "m"); put("titolo", "Multi"); put("data_inizio", "2026-11-27"); put("scadenza", "2026-11-30") }
        val weekend = buildJsonObject { put("id", "w"); put("titolo", "Weekend"); put("data_inizio", "2026-11-28"); put("scadenza", "2026-11-29") }
        val explicit = buildJsonObject {
            put("id", "e"); put("titolo", "Esplicita"); put("data_inizio", "2026-11-27"); put("scadenza", "2026-11-30")
            put("giornate_json", """[{"data":"2026-11-28","ora_inizio":"10:00","ora_fine":"11:00"}]""")
        }
        val saturday = calendarTaskDay(listOf(multi, weekend, explicit), LocalDate.parse("2026-11-28"))
        assertEquals(setOf("w", "e"), saturday.events.map { it.task.text("id") }.toSet())
        assertEquals("10:00", saturday.events.first { it.task.text("id") == "e" }.start)
        val monday = calendarTaskDay(listOf(multi, weekend, explicit), LocalDate.parse("2026-11-30"))
        assertEquals(listOf("m"), monday.events.map { it.task.text("id") })
        val broken = JsonObject(multi + ("giornate_json" to JsonPrimitive("not-json")))
        assertEquals(listOf(broken), calendarTaskDay(listOf(broken), LocalDate.parse("2026-11-30")).invalid)
    }

    @Test fun successfulBlockDeletionIsRetainedWhenReloadFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            val block = buildJsonObject { put("id", "b"); put("motivo", "Ferie") }
            var deleted = false
            val repository = object : AdminRepository by fake {
                override suspend fun calendar(action: String, fields: JsonObject): JsonObject = when (action) {
                    "calendar-load" -> {
                        if (deleted) throw IOException("offline")
                        buildJsonObject { put("blocks", JsonArray(listOf(block))); put("users", JsonArray(emptyList())); put("tasks", JsonArray(emptyList())) }
                    }
                    "calendar-block-delete" -> {
                        deleted = true
                        buildJsonObject { put("id", "b"); put("message", "Blocco eliminato.") }
                    }
                    else -> error("Operazione inattesa")
                }
            }
            val model = AdminViewModel(repository)
            model.openCalendar()
            var closed = false
            model.runCalendar("calendar-block-delete", buildJsonObject { put("id", "b") }) { closed = true }
            assertTrue(closed)
            assertTrue(model.state.value.calendarData.wkRows("blocks").isEmpty())
            assertEquals("Blocco eliminato.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun successfulBlockCreationIsRetainedWhenReloadFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            val block = buildJsonObject { put("id", "new"); put("motivo", "Chiusura") }
            var created = false
            val repository = object : AdminRepository by fake {
                override suspend fun calendar(action: String, fields: JsonObject): JsonObject = when (action) {
                    "calendar-load" -> {
                        if (created) throw IOException("offline")
                        buildJsonObject { put("blocks", JsonArray(emptyList())); put("users", JsonArray(emptyList())); put("tasks", JsonArray(emptyList())) }
                    }
                    "calendar-block-create" -> {
                        created = true
                        buildJsonObject { put("record", block); put("message", "Blocco calendario salvato.") }
                    }
                    else -> error("Operazione inattesa")
                }
            }
            val model = AdminViewModel(repository)
            model.openCalendar()
            var closed = false
            model.runCalendar("calendar-block-create", buildJsonObject {}) { closed = true }
            assertTrue(closed)
            assertEquals(listOf(block), model.state.value.calendarData.wkRows("blocks"))
            assertEquals("Blocco calendario salvato.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun taskEditKeepsAssignedPeopleAndUpdatedDetailsWhenReloadFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            val task = buildJsonObject { put("id", "t"); put("titolo", "Prima"); put("assigned_ids", JsonArray(listOf(JsonPrimitive("u")))) }
            var edited = false
            val repository = object : AdminRepository by fake {
                override suspend fun calendar(action: String, fields: JsonObject): JsonObject = when (action) {
                    "calendar-load" -> {
                        if (edited) throw IOException("offline")
                        buildJsonObject { put("blocks", JsonArray(emptyList())); put("users", JsonArray(emptyList())); put("tasks", JsonArray(listOf(task))) }
                    }
                    "calendar-task-edit" -> {
                        edited = true
                        buildJsonObject { put("record", buildJsonObject { put("id", "t"); put("titolo", "Dopo") }); put("message", "Lavorazione aggiornata.") }
                    }
                    else -> error("Operazione inattesa")
                }
            }
            val model = AdminViewModel(repository)
            model.openCalendar()
            var closed = false
            model.runCalendar("calendar-task-edit", buildJsonObject { put("id", "t") }) { closed = true }
            assertTrue(closed)
            val saved = model.state.value.calendarData.wkRows("tasks").single()
            assertEquals("Dopo", saved.text("titolo"))
            assertEquals(task["assigned_ids"], saved["assigned_ids"])
            assertEquals("Lavorazione aggiornata.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }
}
