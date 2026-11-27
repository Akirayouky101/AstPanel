package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Rule
import org.junit.Test

class AdminCalendarExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun blocksAreSearchableAndDeletionRequiresConfirmation() {
        val data = Json.parseToJsonElement("""{"users":[{"id":"u","nome":"Mario","cognome":"Rossi"}],
            "blocks":[{"id":"b","motivo":"Ferie","data_inizio":"2026-12-01",
            "data_fine":"2026-12-02","user_ids":["u"]}]}""").jsonObject
        var action = ""
        compose.setContent {
            AdminTheme { Surface {
                AdminCalendarScreen(data, false, {}, { name: String, _: JsonObject, done: () -> Unit ->
                    action = name
                    done()
                })
            } }
        }
        compose.onNodeWithText("Cerca per motivo, persona o data").performTextInput("Mario")
        compose.onNodeWithTag("calendar-list").performScrollToNode(hasText("Ferie"))
        compose.onNodeWithText("Ferie").assertExists()
        compose.onNodeWithText("Elimina").performScrollTo().performClick()
        compose.onNodeWithText("Eliminare il blocco?").assertExists()
        compose.onAllNodesWithText("Elimina").onLast().performClick()
        compose.runOnIdle { assert(action == "calendar-block-delete") }
    }

    @Test fun datedWorkShowsItsScheduledTimeAndDetails() {
        val data = Json.parseToJsonElement("""{"users":[{"id":"u","nome":"Mario","cognome":"Rossi"}],
            "blocks":[],"tasks":[{"id":"t","titolo":"Installazione","data_inizio":"2026-12-01",
            "scadenza":"2026-12-03","giornate_json":"[{\"data\":\"2026-12-02\",\"ora_inizio\":\"09:00\",\"ora_fine\":\"12:00\"}]",
            "assigned_ids":["u"],"stato":"da_fare","priorita":"alta","updated_at":"2026-11-25T10:00:00Z"}]}""").jsonObject
        var saved: JsonObject? = null
        compose.setContent {
            AdminTheme { Surface { AdminCalendarScreen(data, false, {}, { _, fields, done -> saved = fields; done() }) } }
        }
        compose.onNodeWithText("Giorno lavorazioni (AAAA-MM-GG)").performScrollTo().performTextReplacement("2026-12-02")
        compose.onNodeWithText("Mostra giorno").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Seleziona 2026-12-01").performScrollTo().performClick()
        compose.onNodeWithText("Lavorazioni · 2026-12-01").assertExists()
        compose.onNodeWithContentDescription("Seleziona 2026-12-02").performScrollTo().performClick()
        compose.onNodeWithTag("calendar-list").performScrollToNode(hasText("Installazione"))
        compose.onNodeWithText("Installazione").performClick()
        compose.onNodeWithText("2026-12-02 · 09:00 - 12:00").assertExists()
        compose.onNodeWithText("Stato: da_fare · Priorita: alta").assertExists()
        compose.onNodeWithText("Modifica dettagli").performClick()
        compose.onNodeWithText("Titolo").performTextReplacement("Intervento")
        compose.onNodeWithText("Salva").performClick()
        compose.runOnIdle {
            assert(saved?.get("titolo")?.toString() == "\"Intervento\"")
            assert(saved?.get("expected_updated_at")?.toString() == "\"2026-11-25T10:00:00Z\"")
        }
    }
}
