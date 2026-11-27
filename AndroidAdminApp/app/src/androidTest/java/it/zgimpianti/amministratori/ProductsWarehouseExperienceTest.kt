package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.runtime.*
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class ProductsWarehouseExperienceTest {
    @get:Rule val compose = createComposeRule()
    private val busy = mutableStateOf(false)
    private val calls = mutableListOf<Pair<String, JsonObject>>()
    private val component = buildJsonObject {
        put("id", "00000000-0000-4000-8000-000000000101")
        put("nome", "Sensore sintetico")
        put("descrizione", "Descrizione sintetica")
        put("codice", "SYN-101"); put("barcode", "MAIN-SYN-101")
        put("categoria", "Componentistica"); put("um", "pz")
        put("prezzo_acquisto", 12.5); put("giacenza_minima", 2)
        put("giacenza", 8); put("quantita_disponibile", 8)
        put("ha_seriale", false); put("stato", "attivo")
    }
    private val expected = buildJsonObject {
        put("component", component); put("barcodes", buildJsonArray { add("ALT-SYN-101") })
        put("suppliers", buildJsonArray {})
    }
    private val data = buildJsonObject {
        put("products", buildJsonArray {
            add(JsonObject(component + mapOf(
                "barcodes" to buildJsonArray { add("ALT-SYN-101") },
                "suppliers" to buildJsonArray {},
                "expected" to expected,
                "stock" to buildJsonObject {
                    put("giacenza_fisica", 8); put("giacenza_impegnata", 1); put("giacenza_libera", 7)
                }
            )))
        })
        put("suppliers", buildJsonArray {
            add(buildJsonObject {
                put("id", "00000000-0000-4000-8000-000000000201")
                put("ragione_sociale", "Fornitore sintetico"); put("attivo", true)
            })
        })
    }

    private fun content() {
        compose.setContent {
            AdminTheme {
                Surface {
                    WarehouseProductsScreen(data, busy.value) { action, fields, callback ->
                        calls.add(action to fields)
                        callback(when (action) {
                            "products-history" -> buildJsonObject {
                                put("movements", buildJsonArray {
                                    add(buildJsonObject {
                                        put("id", "synthetic-movement")
                                        put("data_movimento", "2026-11-10T10:00:00Z")
                                        put("tipo_movimento", "carico"); put("quantita", 8)
                                        put("giacenza_prima", 0); put("giacenza_dopo", 8)
                                        put("causale", "DDT sintetico"); put("created_by_name", "Operatore sintetico")
                                    })
                                })
                            }
                            "products-reservations" -> buildJsonObject {
                                put("reservations", buildJsonArray {
                                    add(buildJsonObject {
                                        put("id", "synthetic-reservation")
                                        put("tipo_impegno", "kit"); put("quantita_impegnata", 1)
                                        put("created_at", "2026-11-10T10:00:00Z")
                                        put("note", "Riservato per prova")
                                        put("kits", buildJsonObject { put("codice_kit", "KIT-SYN-101") })
                                    })
                                })
                            }
                            else -> buildJsonObject { put("ok", true) }
                        })
                    }
                }
            }
        }
    }

    private fun scroll(text: String) {
        compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange))
            .onLast().performScrollToNode(hasText(text))
    }

    private fun openProduct() {
        scroll("Sensore sintetico")
        compose.onAllNodesWithText("Sensore sintetico").onLast().performClick()
    }

    @Test fun createValidationRejectsEmptyNameAndFractionalPhysicalStockThenSendsCompleteDraft() {
        content()
        compose.onNodeWithText("Nuovo prodotto").performClick()
        scroll("Crea prodotto")
        compose.onNodeWithText("Crea prodotto").performClick()
        scroll("Inserire il nome del prodotto.")
        compose.onNodeWithText("Inserire il nome del prodotto.").assertExists()
        assertTrue(calls.isEmpty())

        scroll("Nome prodotto *")
        compose.onNodeWithText("Nome prodotto *").performTextInput("Nuovo sensore sintetico")
        scroll("Giacenza iniziale intera")
        compose.onNodeWithText("Giacenza iniziale intera").performTextReplacement("1.5")
        scroll("Crea prodotto")
        compose.onNodeWithText("Crea prodotto").performClick()
        scroll("Giacenza fisica non valida: usare numeri interi.")
        compose.onNodeWithText("Giacenza fisica non valida: usare numeri interi.").assertExists()
        assertTrue(calls.isEmpty())

        scroll("Giacenza iniziale intera")
        compose.onNodeWithText("Giacenza iniziale intera").performTextReplacement("3")
        scroll("Crea prodotto")
        compose.onNodeWithText("Crea prodotto").performClick()
        val saved = calls.single { it.first == "products-save" }.second
        assertEquals(3, saved.getValue("initial_stock").jsonPrimitive.int)
        assertEquals("Nuovo sensore sintetico", saved.getValue("product").jsonObject.wpText("nome"))
        assertFalse(saved.containsKey("id"))
        assertEquals(emptyList<JsonElement>(), saved.getValue("variants").jsonArray.toList())
    }

    @Test fun editValidationPreservesSnapshotAndDoesNotMutatePhysicalStock() {
        content(); openProduct()
        scroll("Modifica")
        compose.onNodeWithText("Modifica").performClick()
        scroll("Nome prodotto *")
        compose.onNodeWithText("Nome prodotto *").performTextClearance()
        scroll("Salva modifiche")
        compose.onNodeWithText("Salva modifiche").performClick()
        scroll("Inserire il nome del prodotto.")
        compose.onNodeWithText("Inserire il nome del prodotto.").assertExists()
        assertTrue(calls.isEmpty())

        scroll("Nome prodotto *")
        compose.onNodeWithText("Nome prodotto *").performTextInput("Sensore modificato")
        scroll("Salva modifiche")
        compose.onNodeWithText("Salva modifiche").performClick()
        val saved = calls.single { it.first == "products-save" }.second
        assertEquals(component.wpText("id"), saved.wpText("id"))
        assertEquals(expected, saved["expected"])
        val product = saved.getValue("product").jsonObject
        assertEquals("Sensore modificato", product.wpText("nome"))
        assertEquals(listOf("ALT-SYN-101"), product.wpStrings("barcodes"))
        assertFalse(product.containsKey("giacenza"))
        assertFalse(product.containsKey("quantita_disponibile"))
    }

    @Test fun historyAndReservationsReadRealPayloadWithoutSendingMutations() {
        content(); openProduct()
        scroll("Storico, filtri e grafico")
        compose.onNodeWithText("Storico, filtri e grafico").performClick()
        assertEquals("products-history", calls.single().first)
        assertEquals(component.wpText("id"), calls.single().second.wpText("id"))
        scroll("Operatore sintetico")
        compose.onNodeWithText("Operatore sintetico").assertExists()
        compose.onNodeWithContentDescription("Chiudi").performClick()
        scroll("Impegni attivi")
        compose.onNodeWithText("Impegni attivi").performClick()
        scroll("Kit KIT-SYN-101")
        compose.onNodeWithText("Kit KIT-SYN-101").assertExists()
        assertEquals(listOf("products-history", "products-reservations"), calls.map { it.first })
        assertEquals(component.wpText("id"), calls.last().second.wpText("id"))
    }

    @Test fun bulkPickingBySearchAndSecondaryBarcodeAccumulatesBeforeAtomicConfirmation() {
        content()
        compose.onNodeWithText("Carico multiplo (0)").performScrollTo().performClick()
        scroll("Cerca e aggiungi prodotto")
        compose.onNodeWithText("Cerca e aggiungi prodotto").performTextInput("Sensore sintetico")
        scroll("Sensore sintetico")
        compose.onAllNodesWithText("Sensore sintetico").onLast().performClick()
        scroll("Barcode manuale")
        compose.onNodeWithText("Barcode manuale").performTextInput("ALT-SYN-101")
        scroll("Aggiungi barcode")
        compose.onNodeWithText("Aggiungi barcode").performClick()
        scroll("Carica tutto")
        compose.onNodeWithText("Carica tutto").performClick()
        assertFalse(calls.any { it.first == "products-bulk-load" })
        compose.onNodeWithText("Conferma carico").performClick()
        val line = calls.single { it.first == "products-bulk-load" }.second
            .getValue("items").jsonArray.single().jsonObject
        assertEquals(component.wpText("id"), line.wpText("id"))
        assertEquals(2, line.getValue("quantity").jsonPrimitive.int)
        assertEquals(expected, line["expected"])
        assertEquals("Carico Multiplo", line.wpText("reason"))
    }

    @Test fun destructiveDeletionRequiresConfirmationAndCarriesConflictSnapshot() {
        content(); openProduct()
        scroll("Elimina prodotto")
        compose.onNodeWithText("Elimina prodotto").performClick()
        compose.onNodeWithText("Eliminare Sensore sintetico?").assertExists()
        assertTrue(calls.isEmpty())
        compose.onNodeWithText("Annulla").performClick()
        assertTrue(calls.isEmpty())
        compose.onNodeWithText("Elimina prodotto").performClick()
        compose.onNodeWithText("Elimina", substring = false).performClick()
        val fields = calls.single { it.first == "products-delete" }.second
        assertEquals(component.wpText("id"), fields.wpText("id"))
        assertEquals(expected, fields["expected"])
    }

    @Test fun busyStateDisablesEntryScannerDraftMutationAndDismissalUntilOperationCompletes() {
        content()
        compose.runOnIdle { busy.value = true }
        compose.onNodeWithText("Nuovo prodotto").assertIsNotEnabled()
        compose.onNodeWithText("Fotocamera / scanner").assertIsNotEnabled()
        compose.runOnIdle { busy.value = false }
        compose.onNodeWithText("Nuovo prodotto").performClick()
        scroll("Crea prodotto")
        compose.runOnIdle { busy.value = true }
        compose.onNodeWithText("Crea prodotto").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Chiudi").assertIsNotEnabled()
        compose.runOnIdle { busy.value = false }
        compose.onNodeWithContentDescription("Chiudi").performClick()
        assertTrue(calls.isEmpty())
    }
}
