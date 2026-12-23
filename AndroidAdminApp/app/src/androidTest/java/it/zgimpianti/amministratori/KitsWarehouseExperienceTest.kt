package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class KitsWarehouseExperienceTest {
    @get:Rule val compose = createComposeRule()
    private val busy = mutableStateOf(false)
    private val calls = mutableListOf<Pair<String, JsonObject>>()
    private var shortage = false
    private val stamp = "2026-11-10T10:00:00.000000+00:00"
    private val data = Json.parseToJsonElement("""
        {"kits":[{"id":"00000000-0000-4000-8000-000000000301","codice_kit":"KIT-SYN-1","nome_kit":"Kit sintetico","stato":"preparazione",
          "destinatario_tipo":"dipendente","dipendente_id":"00000000-0000-4000-8000-000000000401","destinatario_nome":"Elio Tecnico",
          "codice_consegna":"CONS-SYN-1","qr_kit":"KIT-SYN-1","qr_consegna":"CONS-SYN-1","updated_at":"$stamp","created_at":"2026-11-10T09:00:00Z",
          "items":[{"id":"00000000-0000-4000-8000-000000000501","prodotto_id":"00000000-0000-4000-8000-000000000101","prodotto_nome":"Sensore sintetico",
            "prodotto_codice":"SEN-1","prodotto_barcode":"800","quantita":2,"quantita_mancante":0,"seriali":["SN1","SN2"]},
           {"id":"00000000-0000-4000-8000-000000000502","prodotto_id":"00000000-0000-4000-8000-000000000102","prodotto_nome":"Cavo sintetico",
            "prodotto_codice":"CAV-1","prodotto_barcode":"801","quantita":3,"quantita_mancante":0,"seriali":[]}]}],
         "products":[{"id":"00000000-0000-4000-8000-000000000101","nome":"Sensore sintetico","codice":"SEN-1","barcode":"800","alias":[],"ha_seriale":true,
            "categoria":"Antintrusione","quantita_disponibile":5,"libera":3},
          {"id":"00000000-0000-4000-8000-000000000102","nome":"Cavo sintetico","codice":"CAV-1","barcode":"801","alias":["ALT-801"],"ha_seriale":false,
            "categoria":"Elettrico","quantita_disponibile":10,"libera":7}],
         "clients":[{"id":"00000000-0000-4000-8000-000000000601","nome_visualizzato":"Cliente sintetico"}],
         "employees":[{"id":"00000000-0000-4000-8000-000000000401","nome_completo":"Elio Tecnico","email":"elio@example.test"}],
         "suppliers":[{"id":"00000000-0000-4000-8000-000000000701","ragione_sociale":"Fornitore sintetico"}],
         "categories":["Antintrusione","Elettrico"]}
    """).jsonObject

    private fun content(state: String = "preparazione") {
        val screenData = buildJsonObject {
            data.forEach { (key, value) ->
                if (key == "kits") putJsonArray(key) {
                    value.jsonArray.forEach { kit ->
                        add(buildJsonObject {
                            kit.jsonObject.forEach { (field, fieldValue) ->
                                put(field, if (field == "stato") JsonPrimitive(state) else fieldValue)
                            }
                        })
                    }
                } else put(key, value)
            }
        }
        compose.setContent {
            AdminTheme {
                Surface {
                    val calendarKit = remember { mutableStateOf<String?>(null) }
                    val runKit: (String, JsonObject, (JsonObject) -> Unit) -> Unit = { action, fields, callback ->
                        calls.add(action to fields)
                        callback(when (action) {
                            "kits-availability" -> buildJsonObject {
                                putJsonArray("shortages") {
                                    if (shortage) addJsonObject { put("nome", "Cavo sintetico"); put("mancante", 5); put("disponibile", 7) }
                                }
                            }
                            "kits-task-options" -> buildJsonObject {
                                put("cliente_id", fields.text("cliente_id").ifBlank { "00000000-0000-4000-8000-000000000601" })
                                putJsonArray("employees") {
                                    addJsonObject { put("id", "00000000-0000-4000-8000-000000000401"); put("nome_completo", "Elio Tecnico"); put("ruolo", "tecnico") }
                                    addJsonObject { put("id", "00000000-0000-4000-8000-000000000402"); put("nome_completo", "Ina Sospesa"); put("ruolo", "tecnico"); put("stato", "sospeso") }
                                }
                                putJsonArray("quotes") { addJsonObject { put("id", "00000000-0000-4000-8000-000000000801"); put("numero", "PREV-SYN"); put("oggetto", "Allarme"); put("stato", "accettato") } }
                                putJsonArray("parents") {}
                                putJsonArray("linked_tasks") { addJsonObject { put("codice_lavorazione", "LAV-00000001"); put("titolo", "Gia collegata"); put("stato", "da_fare") } }
                            }
                            "kits-internal-orders" -> buildJsonObject { putJsonArray("orders") { addJsonObject { put("id", "00000000-0000-4000-8000-000000000901"); put("numero", "OI-SYN"); put("oggetto", "Materiale") } } }
                            "kits-internal-order" -> Json.parseToJsonElement("""{"order":{"id":"00000000-0000-4000-8000-000000000901","numero":"OI-SYN","oggetto":"Materiale"},
                              "groups":[{"cliente_nome":"Cliente sintetico","lines":[
                                {"id":"00000000-0000-4000-8000-000000000911","prodotto_id":"00000000-0000-4000-8000-000000000102","codice":"CAV-1","descrizione":"Cavo intero","quantita":2},
                                {"id":"00000000-0000-4000-8000-000000000912","prodotto_id":"00000000-0000-4000-8000-000000000102","codice":"CAV-1","descrizione":"Cavo a metri","quantita":1.5,"frazionaria":true}]}]}""".trimIndent()).jsonObject
                            "kits-history" -> Json.parseToJsonElement("""{"audit":[{"created_at":"2026-11-25T15:19:00+00:00","user_name":"Operatore","description":"Rimosso"}],
                                "movements":[{"data_movimento":"2026-11-25T15:17:00+00:00","tipo_movimento":"carico","quantita":1,"descrizione":"Test"}]}""").jsonObject
                            "kits-create-task" -> buildJsonObject { put("ok", true); put("message", "Lavorazione LAV-00000002 creata dal kit.") }
                            "kits-save" -> buildJsonObject { put("ok", true); put("kit_id", "00000000-0000-4000-8000-000000000301"); put("codice_kit", "KIT-SYN-1") }
                            else -> buildJsonObject { put("ok", true); put("lines", 1) }
                        })
                    }
                    if (calendarKit.value == null) {
                        WarehouseKitsScreen(screenData, busy.value, runKit, onScheduleTask = { calendarKit.value = it })
                    } else {
                        AdminCalendarScreen(buildJsonObject {}, busy.value, {}, { _, _, _ -> },
                            kitId = calendarKit.value, kitData = screenData, runKit = runKit,
                            clearKit = { calendarKit.value = null }, kitCreated = { calendarKit.value = null })
                    }
                }
            }
        }
    }
    private fun last(action: String) = calls.last { it.first == action }.second
    private fun openKit() {
        compose.onNodeWithText("KIT-SYN-1").performClick()
        compose.onNodeWithText("Componenti (2)").assertExists()
    }
    private fun clickAction(label: String) = compose.onNodeWithText(label).performScrollTo().performClick()

    @Test fun createValidatesThenSavesWithSelectedEmployee() {
        content()
        compose.onNodeWithText("Nuovo kit").performClick()
        compose.onNodeWithText("Salva").performScrollTo().performClick()
        compose.onNodeWithText("Nome kit obbligatorio.").assertExists()
        assertTrue(calls.isEmpty())
        compose.onNodeWithText("Nome kit *").performTextInput("Kit nuovo")
        compose.onNodeWithText("Elio Tecnico - elio@example.test").performScrollTo().performClick()
        compose.onNodeWithText("Salva").performScrollTo().performClick()
        val saved = last("kits-save")
        assertEquals("Kit nuovo", saved.text("nome_kit"))
        assertEquals("dipendente", saved.text("destinatario_tipo"))
        assertEquals("00000000-0000-4000-8000-000000000401", saved.text("dipendente_id"))
        assertFalse(saved.containsKey("kit_id"))
        assertTrue(saved.text("requestId").length == 36)
    }

    @Test fun editSendsVersionAndKitId() {
        content(); openKit()
        clickAction("Modifica dati")
        compose.onNode(hasSetTextAction() and hasText("Kit sintetico")).performTextReplacement("Kit rinominato")
        compose.onNodeWithText("Salva").performScrollTo().performClick()
        val saved = last("kits-save")
        assertEquals("Kit rinominato", saved.text("nome_kit"))
        assertEquals(stamp, saved.text("expected_updated_at"))
    }

    @Test fun historyShowsTimestampsInDeviceTimeZone() {
        content(); openKit()
        clickAction("Storico")
        val zone = java.time.ZoneId.systemDefault()
        val format = java.time.format.DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm", java.util.Locale.ITALY)
        val auditTime = java.time.Instant.parse("2026-11-25T15:19:00Z").atZone(zone).format(format)
        val movementTime = java.time.Instant.parse("2026-11-25T15:17:00Z").atZone(zone).format(format)
        compose.onNodeWithText("$auditTime - Operatore").assertExists()
        compose.onNodeWithText("$movementTime carico 1 Test").assertExists()
    }

    @Test fun manualScansBuildBatchAndShortageNeedsConfirmation() {
        shortage = true
        content(); openKit()
        clickAction("Aggiungi prodotti")
        repeat(2) {
            compose.onNodeWithText("Codice / barcode").performTextInput("ALT-801")
            compose.onNodeWithText("OK").performClick()
        }
        compose.onNodeWithText("Codice / barcode").performTextInput("NOPE-1")
        compose.onNodeWithText("OK").performClick()
        compose.onNodeWithText("Crea prodotto").assertExists()
        compose.onNodeWithText("Da aggiungere (2 pezzi)").assertExists()
        clickAction("Aggiungi al kit")
        assertEquals("kits-availability", calls.last().first)
        compose.onNodeWithText("Procedi con mancanti").performClick()
        val added = last("kits-add-items")
        assertEquals(true, added["allow_shortage"]?.jsonPrimitive?.boolean)
        val item = added["items"]!!.jsonArray.single().jsonObject
        assertEquals("00000000-0000-4000-8000-000000000102", item.text("prodotto_id"))
        assertEquals(2, item["quantita"]!!.jsonPrimitive.int)
    }

    @Test fun pickingChecklistEnablesReadyWithVerification() {
        content(); openKit()
        clickAction("Picking")
        compose.onNodeWithText("Metti In consegna").performScrollTo().assertIsNotEnabled()
        repeat(2) { compose.onAllNodesWithText("+")[0].performScrollTo().performClick() }
        repeat(3) { compose.onAllNodesWithText("+")[1].performScrollTo().performClick() }
        compose.onNodeWithText("5/5 pezzi verificati").assertExists()
        compose.onNodeWithText("Metti In consegna").performScrollTo().assertIsEnabled().performClick()
        val state = last("kits-set-state")
        assertEquals("pronto", state.text("stato"))
        assertEquals(true, state["picking_verified"]?.jsonPrimitive?.boolean)
    }

    @Test fun deliveryRequiresBothMatchingQrCodes() {
        content("pronto"); openKit()
        clickAction("Consegna (QR)")
        compose.onNodeWithText("Codice kit").performTextInput("kit-syn-1")
        compose.onNodeWithText("Codice consegna").performTextInput("CONS-OTHER")
        compose.onNodeWithText("Verifica non superata: i codici non appartengono allo stesso kit.").assertExists()
        compose.onNodeWithText("Conferma consegna").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithText("CONS-OTHER").performTextReplacement("CONS-SYN-1")
        compose.onNodeWithText("Conferma consegna").performScrollTo().assertIsEnabled().performClick()
        val delivered = last("kits-deliver")
        assertEquals("kit-syn-1", delivered.text("kit_code"))
        assertEquals("CONS-SYN-1", delivered.text("delivery_code"))
    }

    @Test fun deleteRequiresConfirmation() {
        content(); openKit()
        clickAction("Elimina")
        compose.onNodeWithText("Eliminare il kit?").assertExists()
        compose.onNodeWithText("Annulla").performClick()
        assertTrue(calls.none { it.first == "kits-delete" })
        clickAction("Elimina")
        compose.onNodeWithText("Elimina").performClick()
        assertEquals("00000000-0000-4000-8000-000000000301", last("kits-delete").text("kit_id"))
        compose.onNodeWithText("Annulla kit").assertDoesNotExist()
    }

    @Test fun busyDisablesCommands() {
        busy.value = true
        content()
        compose.onNodeWithText("Nuovo kit").assertIsNotEnabled()
        compose.onNodeWithText("Aggiorna").assertIsNotEnabled()
        assertTrue(calls.isEmpty())
    }

    @Test fun createTaskFromKitValidatesAndSendsWizardFields() {
        content(); openKit()
        clickAction("Crea lavorazione")
        compose.onNodeWithText("Giorno lavorazioni (AAAA-MM-GG)").performScrollTo().performTextReplacement("2026-12-20")
        compose.onNodeWithText("Mostra giorno").performScrollTo().performClick()
        compose.onNodeWithText("Nuova lavorazione").performScrollTo().performClick()
        compose.waitUntil(5_000) { calls.any { it.first == "kits-task-options" } }
        compose.onNodeWithText("Cliente *: Cliente sintetico").assertExists()
        compose.onAllNodesWithText("Crea lavorazione").onLast().performScrollTo().performClick()
        compose.onNodeWithText("Seleziona almeno un dipendente.").assertExists()
        assertTrue(calls.none { it.first == "kits-create-task" })
        compose.onNodeWithText("Ina Sospesa (tecnico)").performScrollTo().assertExists()
        compose.onNodeWithText("sospeso, nessuna notifica push", substring = true).assertExists()
        compose.onNodeWithText("Elio Tecnico (tecnico)").performScrollTo().performClick()
        compose.onNodeWithText("Altri dettagli").performScrollTo().performClick()
        compose.onNodeWithText("LAV-00000001 - Gia collegata (da_fare)").assertExists()
        compose.onNodeWithText("PREV-SYN - Allarme (accettato)").performScrollTo().performClick()
        compose.onNodeWithText("Alta").performScrollTo().performClick()
        compose.onAllNodesWithText("Giornata intera").onFirst().performScrollTo().performClick()
        compose.onAllNodesWithText("Crea lavorazione").onLast().performScrollTo().performClick()
        val sent = last("kits-create-task")
        assertEquals("Kit sintetico", sent.text("titolo"))
        assertEquals("alta", sent.text("priorita"))
        assertEquals("2026-12-20", sent.text("data_inizio"))
        assertEquals("00000000-0000-4000-8000-000000000301", sent.text("kit_id"))
        assertFalse(sent.containsKey("parent_task_id"))
        assertEquals("00000000-0000-4000-8000-000000000601", sent.text("cliente_id"))
        assertEquals(listOf("00000000-0000-4000-8000-000000000401"), sent.wkStrings("dipendenti"))
        assertEquals(listOf("00000000-0000-4000-8000-000000000801"), sent.wkStrings("preventivi"))
        assertEquals(stamp, sent.text("expected_updated_at"))
        assertTrue(sent["giornate"]!!.jsonArray.first().jsonObject.flag("giornata_intera"))
    }

    @Test fun internalOrderFractionalLinesBlockAddAllAndSendLineIds() {
        content(); openKit()
        clickAction("Da ordine interno")
        compose.onNodeWithText("OI-SYN - Materiale").performClick()
        compose.onNodeWithText("Cliente sintetico (2 righe)").performClick()
        compose.onNodeWithText("Quantita non intera: correggere l'ordine interno").performScrollTo().assertExists()
        compose.onNodeWithText("Aggiungi tutto").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithText("Codice / barcode").performTextInput("801")
        compose.onNodeWithText("OK").performClick()
        compose.onNodeWithText("Aggiungi solo verificati (1)").performScrollTo().performClick()
        val sent = last("kits-add-items")
        assertEquals("00000000-0000-4000-8000-000000000901", sent.text("order_id"))
        assertEquals("""[{"line_id":"00000000-0000-4000-8000-000000000911","quantita":1}]""", sent["order_lines"].toString())
        assertFalse("items" in sent)
    }
}
