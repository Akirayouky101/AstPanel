package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class AdminReturnExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun schedulesReturnFromLinkedTaskWithoutCopyingMaterialsAndRetriesSameRequest() {
        val data = Json.parseToJsonElement("""{
          "users":[{"id":"u","nome":"Mario","cognome":"Rossi","ruolo":"dipendente","stato":"attivo"}],
          "tasks":[
            {"id":"main","titolo":"Impianto","stato":"in_corso","client_id":"c",
             "clients":{"ragione_sociale":"Cliente"},"assigned_ids":["u"],
             "materials":[{"quantita":3,"components":{"nome":"Cavo","unita_misura":"m"}}]},
            {"id":"child","titolo":"Intervento precedente","stato":"da_fare","parent_task_id":"main",
             "client_id":"c","assigned_ids":["u"],"materials":[]}
          ]}""").jsonObject
        var pending by mutableStateOf("")
        val requests = mutableListOf<JsonObject>()
        compose.setContent {
            AdminTheme { Surface {
                AdminTasksScreen(data, false, null, {}, { action, fields, _ ->
                    assertEquals("tasks-create", action)
                    requests.add(fields)
                }, pendingCreate = pending, setPendingCreate = { pending = it })
            } }
        }
        compose.onNodeWithTag("tasks-list").performScrollToNode(hasText("Intervento precedente"))
        compose.onNodeWithText("Intervento precedente").performClick()
        compose.onNodeWithText("Programma rientro").performScrollTo().performClick()
        compose.onNodeWithText("Data (AAAA-MM-GG) *").performTextReplacement("2026-12-20")
        compose.onNodeWithText("Nota facoltativa").performScrollTo().performTextInput("Controllo")
        compose.onAllNodesWithText("Programma rientro").onLast().performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals(1, requests.size)
            val payload = requests.single()["data"]!!.jsonObject
            assertEquals("main", payload["parent_task_id"]!!.jsonPrimitive.content)
            assertEquals("c", payload["cliente_id"]!!.jsonPrimitive.content)
            assertEquals("2026-12-20", payload["data_inizio"]!!.jsonPrimitive.content)
            assertEquals(listOf("u"), payload["dipendenti"]!!.jsonArray.map { it.jsonPrimitive.content })
            assertTrue(payload["materiali"]!!.jsonArray.isEmpty())
            assertTrue(payload["preventivi"]!!.jsonArray.isEmpty())
        }
        compose.onNodeWithText("Riprova salvataggio").performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals(2, requests.size)
            assertEquals(requests[0], requests[1])
        }
    }

    @Test fun calendarPrepopulatesCreationAndReturnWithoutManualMaterials() {
            val data = Json.parseToJsonElement("""{
              "users":[{"id":"u","nome":"Mario","cognome":"Rossi","ruolo":"dipendente","stato":"attivo"}],
              "clients":[{"id":"c","ragione_sociale":"Cliente"}],"products":[],"quotes":[],"blocks":[],
              "tasks":[{"id":"main","titolo":"Impianto","stato":"in_corso","client_id":"c",
                "clients":{"ragione_sociale":"Cliente"},"assigned_ids":["u"],"materials":[]}]
            }""").jsonObject
            var pending by mutableStateOf("")
            val requests = mutableListOf<JsonObject>()
            compose.setContent {
                AdminTheme { Surface {
                    AdminCalendarScreen(data, false, {}, { _, _, _ -> }, taskData = data,
                        loadTaskOptions = { it() }, pendingCreate = pending, setPendingCreate = { pending = it },
                        createTask = { _, fields, done -> requests.add(fields); pending = ""; done() })
                } }
            }
            compose.onNodeWithText("Giorno lavorazioni (AAAA-MM-GG)").performScrollTo().performTextReplacement("2026-12-20")
            compose.onNodeWithText("Mostra giorno").performScrollTo().performClick()
            compose.onNodeWithText("Nuova lavorazione").performScrollTo().performClick()
            compose.onNodeWithText("Data inizio AAAA-MM-GG").assertTextContains("2026-12-20")
            compose.onNodeWithText("Titolo *").performTextInput("Nuovo impianto")
            compose.onNodeWithText("Cerca cliente").performTextInput("Cliente")
            compose.onNode(hasText("Cliente") and hasClickAction() and !hasSetTextAction()).performClick()
            compose.onNodeWithText("Mario Rossi (attivo)").performScrollTo().performClick()
            compose.onNodeWithText("Cerca materiale").assertDoesNotExist()
            compose.onNodeWithText("Crea lavorazione").performScrollTo().performClick()
            compose.runOnIdle {
                val payload = requests.single()["data"]!!.jsonObject
                assertEquals("2026-12-20", payload["data_inizio"]!!.jsonPrimitive.content)
                assertTrue(payload["materiali"]!!.jsonArray.isEmpty())
                assertNull(payload["parent_task_id"])
            }
            compose.onNodeWithText("Rientro su lavorazione aperta").performScrollTo().performClick()
            compose.onNodeWithText("Impianto · Cliente").performClick()
            compose.onNodeWithText("Data (AAAA-MM-GG) *").assertTextContains("2026-12-20")
            compose.onAllNodesWithText("Programma rientro").onLast().performScrollTo().performClick()
            compose.runOnIdle {
                val payload = requests.last()["data"]!!.jsonObject
                assertEquals("main", payload["parent_task_id"]!!.jsonPrimitive.content)
                assertEquals("2026-12-20", payload["data_inizio"]!!.jsonPrimitive.content)
                assertTrue(payload["materiali"]!!.jsonArray.isEmpty())
        }
    }
}
