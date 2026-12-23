package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.*
import org.junit.Rule
import org.junit.Test

class AdminTaskCreateExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun requiresTitleAndRetriesTheSameRequest() {
        val data = Json.parseToJsonElement("""{"clients":[{"id":"c","ragione_sociale":"Cliente"}],
            "users":[{"id":"u","nome":"Mario","cognome":"Rossi","ruolo":"dipendente","stato":"attivo"}],
            "products":[]}""").jsonObject
        val calls = mutableListOf<JsonObject>()
        compose.setContent {
            var pending by remember { mutableStateOf("") }
            AdminTheme { Surface {
                TaskCreateDialog(data, false, null, pending, { pending = it }, {}) { _, fields, _ -> calls.add(fields) }
            } }
        }
        compose.onNodeWithText("Crea lavorazione").performScrollTo().performClick()
        compose.onNodeWithText("Inserisci il titolo della lavorazione.").assertExists()
        compose.onNodeWithText("Titolo *").performScrollTo().performTextInput("Intervento")
        compose.onNodeWithText("Cerca cliente").performScrollTo().performTextInput("Cliente")
        compose.onNode(hasText("Cliente") and hasClickAction() and !hasSetTextAction()).performScrollTo().performClick()
        compose.onNodeWithText("Mario Rossi (attivo)").performScrollTo().performClick()
        compose.onNodeWithText("Crea lavorazione").performScrollTo().performClick()
        compose.onNodeWithText("Riprova salvataggio").performClick()
        compose.runOnIdle {
            assert(calls.size == 2)
            assert(calls[0] == calls[1])
        }
    }
}
