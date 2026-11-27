package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Rule
import org.junit.Test

class AdminVehiclesExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun completingAssignmentRequiresConfirmation() {
        val data = Json.parseToJsonElement("""{"vehicles":[{"id":"v","nome":"Furgone","targa":"AB123","proprieta":"aziendale","stato":"in_uso"}],
            "users":[{"id":"u","nome":"Anna","cognome":"Rossi"}],
            "assignments":[{"id":"a","vehicle_id":"v","user_id":"u","stato":"attiva","data_inizio":"2026-11-25"}]}""").jsonObject
        var saved = false
        compose.setContent {
            AdminTheme { Surface {
                AdminVehiclesScreen(data, false, null, {}, { _, _ -> }, { _, done -> saved = true; done() }, { _, _ -> }, { _, _ -> }, { _, _, _ -> }, { _, _ -> })
            } }
        }
        compose.onNodeWithText("Completa assegnazione").performScrollTo().performClick()
        compose.onNodeWithText("Annulla").performClick()
        compose.runOnIdle { assert(!saved) }
        compose.onNodeWithText("Completa assegnazione").performClick()
        compose.onNodeWithText("Completa").performClick()
        compose.runOnIdle { assert(saved) }
    }

    @Test fun creatingVehicleRequiresNameAndPlate() {
        val data = Json.parseToJsonElement("""{"vehicles":[],"users":[],"assignments":[]}""").jsonObject
        var saved = false
        compose.setContent {
            AdminTheme { Surface {
                AdminVehiclesScreen(data, false, null, {}, { _, _ -> }, { _, _ -> }, { _, done -> saved = true; done() }, { _, _ -> }, { _, _, _ -> }, { _, _ -> })
            } }
        }
        compose.onNodeWithText("Nuovo mezzo").performClick()
        compose.onNodeWithText("Salva").performClick()
        compose.onNodeWithText("Nome e targa sono obbligatori.").assertExists()
        compose.onNodeWithText("Nome *").performScrollTo().performTextInput("Furgone")
        compose.onNodeWithText("Targa *").performScrollTo().performTextInput("AB123")
        compose.onNodeWithText("Salva").performClick()
        compose.runOnIdle { assert(saved) }
    }

    @Test fun editingAssignmentKeepsOriginalClockSeconds() {
        val record = Json.parseToJsonElement("""{"id":"a","stato":"attiva","data_inizio":"2026-11-25",
            "ora_inizio":"08:30:25","updated_at":"2026-11-25T10:00:00Z"}""").jsonObject
        var saved = ""
        compose.setContent {
            AdminTheme { Surface {
                VehicleAssignmentForm(record, false, null, {}, { fields -> saved = fields.text("ora_inizio") })
            } }
        }
        compose.onNodeWithText("Salva").performClick()
        compose.runOnIdle { assert(saved == "08:30:25") }
    }
}
