package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class AdminRequestsExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun approvalRequiresConfirmationAndPreservesNote() {
        val data = Json.parseToJsonElement("""{"requests":[{"id":"r1","user_id":"u1","titolo":"Ferie",
            "tipo":"ferie","stato":"pendente","priorita":"alta","updated_at":"2026-01-01T10:00:00Z"}],
            "users":[{"id":"u1","nome":"Anna","cognome":"Rossi"}]}""").jsonObject
        var result: Triple<JsonObject, String, String>? = null
        compose.setContent {
            AdminTheme { Surface {
                AdminRequestsScreen(data, false, {}, { record, decision, note, saved ->
                    result = Triple(record, decision, note)
                    saved()
                })
            } }
        }
        compose.onNodeWithText("Ferie").performScrollTo().performClick()
        compose.onNodeWithText("Approva").performClick()
        compose.onNodeWithText("Approvare la richiesta?").assertExists()
        compose.onNodeWithText("Note (facoltative)").performTextInput("Confermato")
        compose.onNodeWithText("Approva").performClick()
        compose.runOnIdle {
            assertEquals("r1", result?.first?.text("id"))
            assertEquals("approvata", result?.second)
            assertEquals("Confermato", result?.third)
        }
    }
}
