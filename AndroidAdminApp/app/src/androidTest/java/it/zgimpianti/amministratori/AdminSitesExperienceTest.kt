package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Rule
import org.junit.Test

class AdminSitesExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun searchAndOpenSiteDetails() {
        val data = Json.parseToJsonElement("""{"sites":[
          {"id":"a","titolo":"Impianto nord","stato":"in_corso","priorita":"alta",
           "clients":{"ragione_sociale":"Alfa","citta":"Roma"},"descrizione":"Descrizione impianto",
           "assignments":[],"components":[],"children":[]},
          {"id":"b","titolo":"Impianto sud","stato":"completato","priorita":"bassa",
           "clients":{"ragione_sociale":"Beta","citta":"Milano"},
           "assignments":[],"components":[],"children":[]}
        ]}""").jsonObject
        compose.setContent { AdminTheme { Surface { AdminSitesScreen(data, false, {}) } } }
        compose.onNodeWithText("Cerca cantiere o cliente").performTextInput("Roma")
        compose.onNodeWithText("Impianto nord").performScrollTo().performClick()
        compose.onNodeWithText("Descrizione: Descrizione impianto").assertExists()
        compose.onNodeWithText("Chiudi").performClick()
        compose.onNodeWithText("Impianto sud").assertDoesNotExist()
    }
}
