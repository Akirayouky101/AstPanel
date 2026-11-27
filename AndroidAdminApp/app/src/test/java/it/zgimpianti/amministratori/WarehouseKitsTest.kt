package it.zgimpianti.amministratori

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class WarehouseKitsTest {
    private val data = Json.parseToJsonElement("""
        {"kits":[
          {"id":"k1","codice_kit":"KIT-1","nome_kit":"Allarme","stato":"preparazione","destinatario_tipo":"cliente","destinatario_nome":"Rossi Srl",
           "codice_consegna":"CONS-1","qr_kit":"KIT-1","qr_consegna":"CONS-1","updated_at":"2026-01-01T10:00:00+00:00",
           "items":[{"id":"i1","prodotto_id":"p1","prodotto_nome":"Sensore","prodotto_codice":"SEN","prodotto_barcode":"800","quantita":2,"quantita_mancante":1,"seriali":["SN1","SN2"]},
                    {"id":"i2","prodotto_id":"p2","prodotto_nome":"Cavo","prodotto_codice":"CAV","prodotto_barcode":"801","quantita":"3","quantita_mancante":0,"seriali":[]}]},
          {"id":"k2","codice_kit":"KIT-2","nome_kit":"Furgone","stato":"eliminato","destinatario_tipo":"dipendente","destinatario_nome":"Elio","codice_consegna":"CONS-2","items":[]},
          {"id":"k3","codice_kit":"KIT-3","nome_kit":"Ufficio","stato":"consegnato","destinatario_tipo":"altro","destinatario_altro":"Magazzino B","codice_consegna":"CONS-3","items":[]}],
         "products":[{"id":"p1","nome":"Sensore","codice":"SEN","barcode":"800","alias":["ALT-800"],"ha_seriale":true,"quantita_disponibile":5,"libera":3},
                     {"id":"p2","nome":"Cavo","codice":"CAV","barcode":"801","alias":[],"quantita_disponibile":"10","libera":"7"}]}
    """).jsonObject
    private val kits = warehouseKitParse(data)
    private val products = warehouseKitProducts(data)

    @Test fun parsesKitsStatsAndFilters() {
        val kit = kits.first()
        assertEquals(5, kit.totalQuantity)
        assertEquals(1, kit.totalMissing)
        assertEquals(10, products[1].stock); assertEquals(7, products[1].free)
        val stats = warehouseKitStats(kits)
        assertEquals(2, stats.total); assertEquals(1, stats.deleted); assertEquals(1, stats.withMissing)
        assertEquals(listOf("k1", "k3"), warehouseKitFilter(kits, "", "attivi", "").map { it.id })
        assertEquals(listOf("k2"), warehouseKitFilter(kits, "", "eliminato", "").map { it.id })
        assertEquals(listOf("k1"), warehouseKitFilter(kits, "sn2", "tutti", "").map { it.id })
        assertEquals(listOf("k3"), warehouseKitFilter(kits, "magazzino", "tutti", "altro").map { it.id })
        assertEquals("Magazzino B", kits[2].recipient)
    }

    @Test fun transitionsMatchBackend() {
        assertEquals(listOf("pronto"), warehouseKitTransitions("preparazione").map { it.first })
        assertEquals(listOf("preparazione"), warehouseKitTransitions("pronto").map { it.first })
        assertTrue(warehouseKitTransitions("consegnato").isEmpty())
        assertTrue(warehouseKitTransitions("eliminato").isEmpty())
    }

    @Test fun findsProductsByBarcodeCodeAndAlias() {
        assertEquals("p1", warehouseKitFindProduct(products, " alt-800 ")?.id)
        assertEquals("p2", warehouseKitFindProduct(products, "cav")?.id)
        assertNull(warehouseKitFindProduct(products, "nope"))
    }

    @Test fun batchScanningAccumulatesAndRejectsDuplicateSerials() {
        var batch = warehouseKitBatchAdd(emptyList(), products[1]).value
        batch = warehouseKitBatchAdd(batch, products[1]).value
        assertEquals(2, batch.single().quantity)
        batch = warehouseKitBatchAdd(batch, products[0], "S1").value
        val duplicate = warehouseKitBatchAdd(batch, products[0], "s1")
        assertTrue(duplicate.error)
        assertEquals(listOf("S1"), batch.first { it.productId == "p1" }.serials)
    }

    @Test fun serialAndQuantityValidation() {
        assertEquals(listOf("A", "B", "C"), warehouseKitParseSerials(" A\nB, C;"))
        assertNotNull(warehouseKitSerialError(listOf("A", "a"), 3))
        assertNotNull(warehouseKitSerialError(listOf("A", "B"), 1))
        assertNull(warehouseKitSerialError(listOf("A"), 1))
        assertNull(warehouseKitQuantity("1.5")); assertNull(warehouseKitQuantity("0")); assertEquals(4, warehouseKitQuantity(" 4 "))
        val draft = buildJsonObject { put("nome_kit", "X"); put("destinatario_tipo", "cliente") }
        assertNotNull(warehouseKitFormError(draft))
        assertNull(warehouseKitFormError(draft.withText("cliente_id", "c1")))
    }

    @Test fun pickingUsesSerialsAndCompletesOnlyWhenAllLinesPicked() {
        val kit = kits.first()
        var state = mapOf<String, Int>() to setOf<String>()
        val needSerial = warehouseKitPick(kit, products, state.first, state.second, "800")
        assertTrue(needSerial.error)
        for (code in listOf("SN1", "sn2", "801", "CAV", "ALT-NONE")) {
            val result = warehouseKitPick(kit, products, state.first, state.second, code)
            if (code == "ALT-NONE") assertTrue(result.error) else assertFalse(result.message, result.error)
            state = result.value
        }
        assertTrue(warehouseKitPick(kit, products, state.first, state.second, "SN1").error)
        assertFalse(warehouseKitPickingComplete(kit, state.first))
        state = warehouseKitPick(kit, products, state.first, state.second, "801").value
        assertTrue(warehouseKitPickingComplete(kit, state.first))
        assertTrue(warehouseKitPick(kit, products, state.first, state.second, "801").error)
    }

    @Test fun qrVerificationRequiresBothCodesOfSameKit() {
        val kit = kits.first()
        assertTrue(warehouseKitQrVerified(kit, "kit-1", " CONS-1 "))
        assertFalse(warehouseKitQrVerified(kit, "KIT-1", "CONS-2"))
        assertFalse(warehouseKitQrVerified(kit, "", "CONS-1"))
        assertEquals("k3", warehouseKitByCode(kits, "CONS-3")?.id)
    }

    @Test fun internalOrderVerificationAndPayload() {
        val lines = Json.parseToJsonElement("""[{"id":"l1","prodotto_id":"p2","codice":"CAV","descrizione":"Cavo","quantita":2},
            {"id":"l2","prodotto_id":"","codice":"X","descrizione":"Ignoto","quantita":1},
            {"id":"l3","prodotto_id":"p2","codice":"CAV","descrizione":"Cavo bis","quantita":1}]""").jsonArray.map { it.jsonObject }
        var verified = mapOf<String, Int>()
        repeat(3) { verified = warehouseKitVerifyOrderLine(lines, verified, products, "801").value }
        assertTrue(warehouseKitVerifyOrderLine(lines, verified, products, "801").error)
        assertEquals(listOf("p2" to 3), warehouseKitOrderItems(lines, verified))
        assertEquals(listOf("p2" to 3), warehouseKitOrderItems(lines, null))
        val payload = warehouseKitItemsPayload(listOf("p1" to 2), mapOf("p1" to listOf("S")))
        assertEquals("""[{"prodotto_id":"p1","quantita":2,"seriali":["S"]}]""", payload.toString())
    }

    @Test fun printLinesContainChecklistSerialsAndSignature() {
        val picking = warehouseKitPickingLines(kits.first())
        assertTrue(picking.any { it.startsWith("[  ] 2 x Sensore") && it.contains("MANCANTI 1") })
        assertTrue(picking.contains("      S/N SN1"))
        assertTrue(warehouseKitDeliveryLines(kits.first()).any { it.startsWith("Ricevuto da") })
        assertTrue("kits-load" in warehouseKitReadActions && "kits-deliver" !in warehouseKitReadActions)
    }

    @Test fun fractionalInternalOrderLinesAreNeverRounded() {
        val lines = Json.parseToJsonElement("""[{"id":"l1","prodotto_id":"p2","codice":"CAV","descrizione":"Cavo","quantita":2.0},
            {"id":"l2","prodotto_id":"p2","codice":"CAV","descrizione":"Cavo a metri","quantita":1.5,"frazionaria":true},
            {"id":"l3","prodotto_id":"p1","codice":"SEN","descrizione":"Sensore","quantita":"2.50"}]""").jsonArray.map { it.jsonObject }
        assertEquals(2, warehouseKitOrderLineQuantity(lines[0]))
        assertNull(warehouseKitOrderLineQuantity(lines[1]))
        assertNull(warehouseKitOrderLineQuantity(lines[2]))
        val message = warehouseKitOrderFractionalError(lines)!!
        assertTrue(message.contains("CAV: 1.5") && message.contains("SEN: 2.50") && message.contains("nessuna riga aggiunta"))
        assertNull(warehouseKitOrderFractionalError(lines.take(1)))
        assertEquals(listOf("l1" to 2), warehouseKitOrderLines(lines, null))
        assertEquals(listOf("p2" to 2), warehouseKitOrderItems(lines, null))
        val scan = warehouseKitVerifyOrderLine(lines.drop(2), emptyMap(), products, "800")
        assertTrue(scan.error && scan.message.contains("non intera"))
        assertEquals("""[{"line_id":"l1","quantita":2}]""", warehouseKitOrderLinesPayload(listOf("l1" to 2)).toString())
    }

    @Test fun taskScheduleMatchesWebWizard() {
        val days = warehouseKitTaskDays("2026-03-06", "2026-03-09")
        assertEquals(listOf("2026-03-06", "2026-03-09"), days.map { it.date })
        assertEquals(4, warehouseKitTaskDays("2026-03-06", "2026-03-09", includeWeekends = true).size)
        assertTrue(warehouseKitTaskDays("2026-03-09", "2026-03-06").isEmpty())
        val kept = warehouseKitTaskDays("2026-03-05", "2026-03-09", previous = listOf(WarehouseKitTaskDay("2026-03-06", fullDay = true)))
        assertTrue(kept.first { it.date == "2026-03-06" }.fullDay)
        val schedule = listOf(WarehouseKitTaskDay("2026-03-06", fullDay = true), WarehouseKitTaskDay("2026-03-09", "09:00", "12:30"),
            WarehouseKitTaskDay("2026-03-10"))
        assertEquals(11.5, warehouseKitTaskHours(schedule), 0.0001)
        assertNotNull(warehouseKitDayError(WarehouseKitTaskDay("2026-03-09", "12:00", "09:00")))
        assertNotNull(warehouseKitDayError(WarehouseKitTaskDay("2026-03-09", "9", "")))
        assertNull(warehouseKitDayError(WarehouseKitTaskDay("2026-03-09")))
        assertEquals("Inserisci il titolo della lavorazione.", warehouseKitTaskError(" ", "c", "2026-03-06", "2026-03-09", schedule, setOf("u")))
        assertEquals("Seleziona un cliente.", warehouseKitTaskError("T", "", "2026-03-06", "2026-03-09", schedule, setOf("u")))
        assertEquals("La scadenza deve seguire la data di inizio.", warehouseKitTaskError("T", "c", "2026-03-09", "2026-03-06", schedule, setOf("u")))
        assertEquals("Seleziona almeno un dipendente.", warehouseKitTaskError("T", "c", "2026-03-06", "2026-03-10", schedule, emptySet()))
        assertNull(warehouseKitTaskError("T", "c", "2026-03-06", "2026-03-10", schedule, setOf("u")))
        val payload = warehouseKitTaskPayload(" T ", "", "Impianti", "c", "alta", "2026-03-06", "2026-03-10", schedule, listOf("u1", "u2"), listOf("q"), "")
        assertEquals("T", payload.text("titolo"))
        assertFalse("parent_task_id" in payload)
        assertEquals("""{"data":"2026-03-06","giornata_intera":true,"ora_inizio":"08:00","ora_fine":"17:00"}""", payload["giornate"]!!.jsonArray[0].toString())
        assertEquals(listOf("u1", "u2"), payload.wkStrings("dipendenti"))
        assertTrue("kits-task-options" in warehouseKitReadActions && "kits-create-task" !in warehouseKitReadActions)
    }
}
