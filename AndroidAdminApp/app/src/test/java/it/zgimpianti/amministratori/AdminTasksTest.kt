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
class AdminTasksTest {
    @Test fun resolvesMainTaskAndRejectsBrokenOrCyclicLinks() {
        fun task(id: String, parent: String = "") = buildJsonObject {
            put("id", id)
            if (parent.isNotBlank()) put("parent_task_id", parent)
        }
        val main = task("main")
        val first = task("first", "main")
        val second = task("second", "first")
        val tasks = listOf(main, first, second).associateBy { it.text("id") }
        assertEquals(main, taskRoot(main, tasks))
        assertEquals(main, taskRoot(second, tasks))
        assertNull(taskRoot(task("missing", "unknown"), tasks))
        val cycle = listOf(task("a", "b"), task("b", "a")).associateBy { it.text("id") }
        assertNull(taskRoot(cycle.getValue("a"), cycle))
    }

    @Test fun filtersIncludeUndatedAndStandbyAndFindAssignedPeople() {
        val active = buildJsonObject {
            put("id", "a"); put("titolo", "Impianto"); put("stato", "in_corso")
            put("assigned_ids", JsonArray(listOf(JsonPrimitive("u"))))
        }
        val standby = buildJsonObject { put("id", "b"); put("titolo", "Revisione"); put("visibile", false) }
        val names = mapOf("u" to "Mario Rossi")
        val tasks = listOf(active, standby)
        assertEquals(tasks, filterTasks(tasks, names, "", "", ""))
        assertEquals(listOf(active), filterTasks(tasks, names, "rossi", "in_corso", "visibili"))
        assertEquals(listOf(standby), filterTasks(tasks, names, "", "", "standby"))
        assertTrue(filterTasks(tasks, names, "rossi", "", "standby").isEmpty())
    }

    @Test fun savedTaskRemainsVisibleWhenRefreshFails() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            val old = buildJsonObject { put("id", "t"); put("titolo", "Prima"); put("assigned_ids", JsonArray(listOf(JsonPrimitive("u")))) }
            var edited = false
            val repository = object : AdminRepository by fake {
                override suspend fun calendar(action: String, fields: JsonObject): JsonObject = when (action) {
                    "tasks-load" -> {
                        if (edited) throw IOException("offline")
                        buildJsonObject { put("tasks", JsonArray(listOf(old))); put("users", JsonArray(emptyList())) }
                    }
                    "calendar-task-edit" -> {
                        edited = true
                        buildJsonObject { put("record", buildJsonObject { put("id", "t"); put("titolo", "Dopo") }); put("message", "Lavorazione aggiornata.") }
                    }
                    else -> error("Operazione inattesa")
                }

                @Test fun createdTaskAndRelationsRemainVisibleWhenRefreshFails() = runTest {
                    Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
                    try {
                        val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                            .apply { authenticated = true }
                        var saved = false
                        val repository = object : AdminRepository by fake {
                            override suspend fun calendar(action: String, fields: JsonObject): JsonObject = when (action) {
                                "tasks-load" -> if (saved) throw IOException("offline") else Json.parseToJsonElement("""{"tasks":[],"users":[]}""").jsonObject
                                "tasks-create-options" -> Json.parseToJsonElement("""{"clients":[{"id":"c","ragione_sociale":"Cliente"}],"products":[{"id":"p","nome":"Cavo"}],"quotes":[]}""").jsonObject
                                "tasks-create" -> {
                                    saved = true
                                    Json.parseToJsonElement("""{"record":{"id":"t","titolo":"Intervento"},"message":"Lavorazione creata."}""").jsonObject
                                }
                                else -> error("Operazione inattesa")
                            }
                        }
                        val model = AdminViewModel(repository)
                        model.openTasks()
                        var loaded = false
                        model.loadTaskCreateOptions { loaded = true }
                        assertTrue(loaded)
                        val fields = Json.parseToJsonElement("""{"id":"t","data":{"cliente_id":"c","dipendenti":["u"],
                            "materiali":[{"component_id":"p","quantita":3}]}}""").jsonObject
                        var closed = false
                        model.updateTask("tasks-create", fields) { closed = true }
                        val task = model.state.value.tasksData.wkRows("tasks").single()
                        assertTrue(closed)
                        assertEquals("Cliente", taskClientName(task))
                        assertEquals(listOf("Mario"), taskPeople(task, mapOf("u" to "Mario")))
                        assertEquals("Cavo", (task.wkRows("materials").single()["components"] as JsonObject).text("nome"))
                        assertEquals("Lavorazione creata.", model.state.value.notice)
                        assertNotNull(model.state.value.error)
                    } finally { Dispatchers.resetMain() }
                }
            }
            val model = AdminViewModel(repository)
            model.openTasks()
            assertEquals(AdminPage.TASKS, model.state.value.page)
            var closed = false
            model.updateTask("calendar-task-edit", buildJsonObject { put("id", "t") }) { closed = true }
            val result = model.state.value.tasksData.wkRows("tasks").single()
            assertTrue(closed)
            assertEquals("Dopo", result.text("titolo"))
            assertEquals(old["assigned_ids"], result["assigned_ids"])
            assertEquals("Lavorazione aggiornata.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }
}
