package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class AdminReportsExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun newReportSelectsClientAndSubmitsDetails() {
        val data = Json.parseToJsonElement("""{"reports":[],"clients":[{"id":"c1","ragione_sociale":"Alfa",
          "indirizzo":"Via Roma","citta":"Roma"}]}""").jsonObject
        var saved: JsonObject? = null
        compose.setContent {
            AdminTheme { Surface {
                AdminReportsScreen(data, false, null, {}, { record, _, onSaved ->
                    saved = record
                    onSaved(JsonObject(record + mapOf("id" to JsonPrimitive("r1"), "numero" to JsonPrimitive(1))))
                }, { _, _ -> }, { _, _ -> })
            } }
        }
        compose.onNodeWithText("Nuova relazione").performClick()
        compose.onNodeWithText("Seleziona cliente").performClick()
        compose.onNodeWithText("Alfa").performClick()
        compose.onNodeWithText("Oggetto *").performScrollTo().performTextInput("Impianto")
        compose.onNodeWithText("Salva").performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals("c1", saved?.text("cliente_id"))
            assertEquals("Alfa", saved?.text("cliente_nome"))
            assertEquals("Impianto", saved?.text("oggetto"))
        }
    }
}
