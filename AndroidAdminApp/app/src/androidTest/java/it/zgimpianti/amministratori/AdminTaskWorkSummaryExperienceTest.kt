package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Rule
import org.junit.Test

class AdminTaskWorkSummaryExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun summaryShowsPeopleReturnsAndUnverifiedWarning() {
        val summary = TaskWorkSummary("root", true, listOf(
            TaskWorkSession("s", "return", "Riparazione", "u", "Anna", "2026-12-10T22:30:00Z",
                "2026-12-10T23:30:00Z", listOf(TaskWorkPause("2026-12-10T22:40:00Z", "2026-12-10T22:50:00Z"))),
            TaskWorkSession("s2", "root", "Impianto", "u2", "Mario", "2026-12-10T09:00:00Z",
                null, emptyList())))
        compose.setContent {
            AdminTheme { Surface { Column(Modifier.verticalScroll(rememberScrollState())) {
                TaskWorkSummaryContent("root", { summary })
            } } }
        }
        compose.onNodeWithText("Attendibilità non verificata", substring = true).assertExists()
        compose.onNodeWithText("Anna · Totale", substring = true).assertExists()
        compose.onNodeWithText("10/12/2026 · Totale netto parziale 0h 20m 0s").assertExists()
        compose.onNodeWithText("11/12/2026 · Totale netto 0h 30m 0s").assertExists()
        compose.onNodeWithText("Mario · Totale parziale 0h 0m 0s", substring = true).assertExists()
        compose.onNodeWithText("Mario · Impianto: sessione aperta", substring = true).assertExists()
        compose.onAllNodesWithText("Rientro · Riparazione", substring = true).assertCountEquals(0)
        compose.onNodeWithText("Anna · Totale", substring = true).performScrollTo().performClick()
        compose.onAllNodesWithText("Rientro · Riparazione", substring = true).assertCountEquals(4)
        compose.onNodeWithText("Rientro · Riparazione · Lavoro: 23:50:00 +01:00 – 00:00:00 +01:00 · 0h 10m 0s").assertExists()
        compose.onNodeWithText("Rientro · Riparazione · Lavoro: 00:00:00 +01:00 – 00:30:00 +01:00 · 0h 30m 0s").assertExists()
        compose.onNodeWithText("Pausa:", substring = true).assertExists()
        compose.onNodeWithText("Anna · Totale", substring = true).performScrollTo().performClick()
        compose.onAllNodesWithText("Rientro · Riparazione", substring = true).assertCountEquals(0)
    }

    @Test fun calendarAndTaskDetailEditorCannotChangeProgressOrStatus() {
        val task = Json.parseToJsonElement("""{"id":"t","titolo":"Intervento","stato":"in_corso",
            "progresso":99,"priorita":"media","updated_at":"2026-11-25T10:00:00Z"}""").jsonObject
        var saved: JsonObject? = null
        compose.setContent {
            AdminTheme { Surface { CalendarTaskEditDialog(task, false, null, {}, { saved = it }) } }
        }
        compose.onNodeWithText("Titolo").performTextReplacement("Modificato")
        compose.onNodeWithText("Salva").performClick()
        compose.runOnIdle {
            assert(saved?.get("titolo")?.toString() == "\"Modificato\"")
            assert(saved?.get("progresso") == null)
            assert(saved?.get("stato") == null)
        }
    }

    @Test fun unavailableRpcDoesNotChangeCompletionAction() {
        val data = Json.parseToJsonElement("""{"users":[],"tasks":[{"id":"t","titolo":"Intervento",
            "stato":"in_corso","priorita":"media","updated_at":"2026-11-25T10:00:00Z"}]}""").jsonObject
        var saved: JsonObject? = null
        compose.setContent {
            AdminTheme { Surface { AdminTasksScreen(data, false, null, {}, { _, fields, done -> saved = fields; done() },
                loadWorkSummary = { error("RPC assente") }) } }
        }
        compose.onNodeWithText("Intervento").performClick()
        compose.onNodeWithText("Cambia stato").performScrollTo().performClick()
        compose.onNodeWithText("Nuovo stato: in_corso").performClick()
        compose.onNodeWithText("completato").performClick()
        compose.onNodeWithText("Riepilogo ore effettive non disponibile", substring = true).performScrollTo().assertExists()
        compose.onNodeWithText("Conferma").performClick()
        compose.runOnIdle { assert(saved?.get("state")?.toString() == "\"completato\"") }
    }
}
