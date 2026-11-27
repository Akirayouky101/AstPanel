package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.semantics.SemanticsProperties
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class AdminWarehouseOrdersExperienceTest {
    @get:Rule val compose = createComposeRule()
    private val supplier = buildJsonObject {
        put("id", "supplier"); put("ragione_sociale", "Fornitore sintetico"); put("attivo", true)
        put("referente_email", "supplier@example.test")
    }
    private val record = buildJsonObject {
        put("id", "order"); put("numero", "OF-TEST"); put("fornitore_id", "supplier")
        put("fornitore_nome", "Fornitore sintetico"); put("oggetto", "Ordine sintetico")
        put("data_ordine", "2026-11-10"); put("stato", "ordinato"); put("totale_ordine", 8)
        put("updated_at", "2026-11-10T10:00:00Z")
    }
    private val item = buildJsonObject {
        put("id", "item"); put("prodotto_id", "product"); put("codice", "SYN-01"); put("descrizione", "Cavo sintetico")
        put("quantita_ordinata", 4); put("quantita_ricevuta", 0); put("um", "pz"); put("prezzo_acquisto", 2)
    }
    private val data = buildJsonObject {
        put("orders", JsonArray(listOf(record))); put("suppliers", JsonArray(listOf(supplier)))
        put("products", JsonArray(listOf(buildJsonObject {
            put("id", "product"); put("nome", "Cavo sintetico"); put("codice", "SYN-01")
            put("barcode", "BAR-SYN-01"); put("fornitore_id", "supplier"); put("prezzo_acquisto", 2); put("stato", "attivo")
        })))
        put("offers", JsonArray(emptyList())); put("barcodes", JsonArray(emptyList()))
    }
    private val calls = mutableListOf<Pair<String, JsonObject>>()
    private val checking = mutableStateOf(false)
    private fun content(busy: Boolean = false) {
        compose.setContent {
            AdminTheme { Surface {
                CompositionLocalProvider(LocalWarehouseChecking provides checking.value) {
                WarehouseAccessShield(checking.value) {
                WarehouseOrdersScreen(data, busy) { action, fields, callback ->
                    calls.add(action to fields)
                    callback(if (action == "orders-detail") buildJsonObject {
                        put("record", record); put("items", JsonArray(listOf(item))); put("emails", JsonArray(emptyList()))
                    } else buildJsonObject { put("message", "Salvato") })
                }
                }
                }
            } }
        }
    }
    private fun openOrder() {
        scroll("OF-TEST - Fornitore sintetico")
        compose.onNodeWithText("OF-TEST - Fornitore sintetico").performClick()
    }
    private fun scroll(text: String) {
        compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange))
            .onLast().performScrollToNode(hasText(text))
    }

    @Test fun listSearchAndStateFilterOperateOnRealOrderPayload() {
        content()
        scroll("OF-TEST - Fornitore sintetico")
        compose.onNodeWithText("OF-TEST - Fornitore sintetico").assertExists()
        scroll("Cerca numero, fornitore o oggetto")
        compose.onNodeWithText("Cerca numero, fornitore o oggetto").performTextInput("inesistente")
        compose.onNodeWithText("Nessun ordine trovato.").assertExists()
        compose.onNodeWithText("Cerca numero, fornitore o oggetto").performTextClearance()
        compose.onNodeWithText("Ricevuto", useUnmergedTree = true).performScrollTo().performClick()
        compose.onNodeWithText("Nessun ordine trovato.").assertExists()
    }
    @Test fun receiptBarcodeIncrementsCumulativeQuantityAndSendsGuardedMutation() {
        content(); openOrder(); scroll("Ricevi merce")
        compose.onNodeWithText("Ricevi merce").performClick()
        compose.onNodeWithText("Barcode, QR o codice articolo").performTextInput("BAR-SYN-01")
        compose.onNodeWithText("Acquisisci codice").performClick()
        scroll("Totale ricevuto")
        compose.onNodeWithText("Totale ricevuto").assertTextContains("1")
        scroll("Conferma ricezione")
        compose.onNodeWithText("Conferma ricezione").performClick()
        val payload = calls.last { it.first == "orders-receive" }.second
        assertEquals("2026-11-10T10:00:00Z", payload.text("expectedUpdatedAt"))
        assertEquals(1, payload.getValue("items").jsonArray.single().jsonObject.getValue("quantity").jsonPrimitive.int)
    }
    @Test fun deletionRequiresConfirmationAndExplicitStockChoice() {
        content(); openOrder(); scroll("Elimina ordine")
        compose.onNodeWithText("Elimina ordine").performClick()
        assertFalse(calls.any { it.first == "orders-delete" })
        compose.onNode(isToggleable()).performClick()
        compose.onNodeWithText("Elimina definitivamente").performClick()
        assertFalse(calls.last { it.first == "orders-delete" }.second.getValue("reverseStock").jsonPrimitive.boolean)
    }
    @Test fun newOrderValidationDoesNotSendEmptyMutation() {
        content()
        compose.onNodeWithText("Nuovo ordine").performClick()
        scroll("Salva ordine")
        compose.onNodeWithText("Salva ordine").performClick()
        scroll("Selezionare un fornitore.")
        compose.onNodeWithText("Selezionare un fornitore.").assertExists()
        assertFalse(calls.any { it.first == "orders-save" })
    }
    @Test fun resumedAccessCheckHidesSensitiveDialogWithoutLosingDraft() {
        content()
        compose.onNodeWithText("Nuovo ordine").performClick()
        compose.onNodeWithText("Oggetto").performTextInput("Bozza da conservare")
        compose.runOnIdle { checking.value = true }
        compose.onNodeWithText("Bozza da conservare").assertDoesNotExist()
        compose.runOnIdle { checking.value = false }
        compose.onNodeWithText("Oggetto").assertTextContains("Bozza da conservare")
    }
}
