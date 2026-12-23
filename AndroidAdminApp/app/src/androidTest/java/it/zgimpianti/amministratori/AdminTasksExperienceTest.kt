package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Rule
import org.junit.Test

class AdminTasksExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun createShowsQuotesEvenWithoutAssignableUsers() {
        val data = Json.parseToJsonElement("""{"users":[],"clients":[{"id":"c","ragione_sociale":"Cliente"}],
            "quotes":[{"id":"q","cliente_id":"c","numero":"P-1","oggetto":"Intervento","stato":"bozza"}],
            "tasks":[],"products":[]}""").jsonObject
        compose.setContent {
            AdminTheme { Surface { TaskCreateDialog(data, false, null, "", {}, {}, { _, _, _ -> }) } }
        }
        compose.onNodeWithText("Cerca cliente").performTextInput("Cliente")
        compose.onNode(hasText("Cliente") and hasClickAction() and !hasSetTextAction()).performScrollTo().performClick()
        compose.onNodeWithText("Altri dettagli").performScrollTo().performClick()
        compose.onNodeWithText("Preventivi del cliente").performScrollTo().assertExists()
        compose.onNodeWithText("P-1 · Intervento (bozza)").performScrollTo().assertExists()
    }

    @Test fun abandoningPendingCreationRequiresConfirmation() {
        var pending = """{"id":"test"}"""
        compose.setContent {
            AdminTheme { Surface { TaskCreateDialog(JsonObject(emptyMap()), false, null, pending,
                { pending = it }, {}, { _, _, _ -> }) } }
        }
        compose.onNodeWithText("Abbandona richiesta").performClick()
        compose.onNodeWithText("Abbandonare la richiesta?").assertExists()
        compose.onNodeWithText("Abbandona", substring = false).performClick()
        compose.runOnIdle { assert(pending.isEmpty()) }
    }

    @Test fun findsAnUndatedTaskAndEditsItsDetails() {
        val data = Json.parseToJsonElement("""{"users":[{"id":"u","nome":"Mario","cognome":"Rossi"}],
            "tasks":[{"id":"t","titolo":"Installazione","stato":"da_fare","priorita":"alta",
            "assigned_ids":["u"],"updated_at":"2026-11-25T10:00:00Z",
            "materials":[{"id":"m","quantita":2,"components":{"nome":"Cavo","unita_misura":"m"}}]}]}""").jsonObject
        var saved: JsonObject? = null
        compose.setContent {
            AdminTheme { Surface { AdminTasksScreen(data, false, null, {}, { _, fields, done -> saved = fields; done() }) } }
        }
        compose.onNodeWithText("Cerca lavorazione, cliente o persona").performTextInput("Rossi")
        compose.onNodeWithTag("tasks-list").performScrollToNode(hasText("Installazione"))
        compose.onNodeWithText("Installazione").performClick()
        compose.onNodeWithText("Assegnatari: Mario Rossi").assertExists()
        compose.onNodeWithText("Cavo · 2 m").performScrollTo().assertExists()
        compose.onNodeWithText("Modifica dettagli").performClick()
        compose.onNodeWithText("Titolo").performTextReplacement("Intervento")
        compose.onNodeWithText("Salva").performClick()
        compose.runOnIdle { assert(saved?.get("titolo")?.toString() == "\"Intervento\"") }
    }

    @Test fun movingTaskToStandbyRequiresConfirmation() {
        val data = Json.parseToJsonElement("""{"users":[],"tasks":[{"id":"t","titolo":"Intervento",
            "stato":"da_fare","priorita":"media","visibile":true,"updated_at":"2026-11-25T10:00:00Z"}]}""").jsonObject
        var action = ""
        var saved: JsonObject? = null
        compose.setContent {
            AdminTheme { Surface { AdminTasksScreen(data, false, null, {}, { name, fields, done -> action = name; saved = fields; done() }) } }
        }
        compose.onNodeWithTag("tasks-list").performScrollToNode(hasText("Intervento"))
        compose.onNodeWithText("Intervento").performClick()
        compose.onNodeWithText("Metti in standby").performScrollTo().performClick()
        compose.onNodeWithText("Annulla").performClick()
        compose.runOnIdle { assert(action.isEmpty()) }
        compose.onNodeWithText("Metti in standby").performScrollTo().performClick()
        compose.onNodeWithText("Conferma").performClick()
        compose.runOnIdle {
            assert(action == "tasks-visibility")
            assert(saved?.get("expected_visibility")?.toString() == "true")
            assert(saved?.get("visible")?.toString() == "false")
        }

        @Test fun completionWarnsAboutStockAndRequiresConfirmation() {
            val data = Json.parseToJsonElement("""{"users":[],"tasks":[{"id":"t","titolo":"Intervento",
                "stato":"in_corso","priorita":"media","visibile":true,"updated_at":"2026-11-25T10:00:00Z"}]}""").jsonObject
            var saved: JsonObject? = null
            compose.setContent {
                AdminTheme { Surface { AdminTasksScreen(data, false, null, {}, { _, fields, done -> saved = fields; done() }) } }
            }
            compose.onNodeWithTag("tasks-list").performScrollToNode(hasText("Intervento"))
            compose.onNodeWithText("Intervento").performClick()
            compose.onNodeWithText("Cambia stato").performScrollTo().performClick()
            compose.onNodeWithText("Nuovo stato: in_corso").performClick()
            compose.onNodeWithText("completato").performClick()
            compose.onNodeWithText("Il completamento puo scaricare", substring = true).assertExists()
            compose.onNodeWithText("Annulla").performClick()
            compose.runOnIdle { assert(saved == null) }
            compose.onNodeWithText("Cambia stato").performScrollTo().performClick()
            compose.onNodeWithText("Nuovo stato: in_corso").performClick()
            compose.onNodeWithText("completato").performClick()
            compose.onNodeWithText("Conferma").performClick()
            compose.runOnIdle { assert(saved?.get("state")?.toString() == "\"completato\"") }
        }

        @Test fun simpleDatesValidateBeforeSaving() {
            val data = Json.parseToJsonElement("""{"users":[],"tasks":[{"id":"t","titolo":"Intervento",
                "stato":"da_fare","priorita":"media","updated_at":"2026-11-25T10:00:00Z"}]}""").jsonObject
            var saved: JsonObject? = null
            compose.setContent {
                AdminTheme { Surface { AdminTasksScreen(data, false, null, {}, { _, fields, done -> saved = fields; done() }) } }
            }
            compose.onNodeWithTag("tasks-list").performScrollToNode(hasText("Intervento"))
            compose.onNodeWithText("Intervento").performClick()
            compose.onNodeWithText("Modifica date").performScrollTo().performClick()
            compose.onNodeWithText("Inizio (AAAA-MM-GG, facoltativo)").performTextInput("2026-12-01")
            compose.onNodeWithText("Salva").performClick()
            compose.onNodeWithText("Inserire anche la scadenza.").assertExists()
            compose.onNodeWithText("Scadenza (AAAA-MM-GG)").performTextInput("2026-12-03")
            compose.onNodeWithText("Salva").performClick()
            compose.runOnIdle { assert(saved?.get("scadenza")?.toString() == "\"2026-12-03\"") }
        }
    }
}
