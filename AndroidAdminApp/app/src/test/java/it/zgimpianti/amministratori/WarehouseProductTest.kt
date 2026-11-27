package it.zgimpianti.amministratori

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class WarehouseProductTest {
    private fun product(id: String = "p1", free: Double = 5.0, minimum: Double = 2.0, reserved: Double = 0.0,
        name: String = "Polo - Tg. M", barcode: String = "SHARED", suppliers: JsonArray = buildJsonArray {}): WarehouseProduct =
        WarehouseProduct(buildJsonObject {
            put("id", id); put("nome", name); put("codice", "POLO-M"); put("categoria", "Vestiario")
            put("barcode", barcode); put("barcodes", buildJsonArray { add("ALT") }); put("giacenza_minima", minimum)
            put("um", "pz"); put("suppliers", suppliers); put("prezzo_acquisto", 15.5)
            put("stock", buildJsonObject { put("giacenza_fisica", free + reserved); put("giacenza_libera", free); put("giacenza_impegnata", reserved) })
            put("expected", buildJsonObject { put("component", buildJsonObject { put("id", id) }) })
        })

    @Test fun freeStockDeterminesStatsAndFiltersAndReservedProductsRemainVisible() {
        val rows = listOf(product(), product("p2", 1.0), product("p3", -1.0, reserved = 5.0))
        assertEquals(WarehouseProductStats(3, 1, 1, 1, 1), wpStats(rows))
        assertEquals(listOf(rows[0]), wpFilter(rows, "", "disponibili", "", ""))
        assertEquals(listOf(rows[1]), wpFilter(rows, "", "bassa", "", ""))
        assertEquals(listOf(rows[2]), wpFilter(rows, "", "esauriti", "", ""))
        assertEquals(listOf(rows[2]), wpFilter(rows, "", "impegnati", "", ""))
        assertEquals(4.0, rows[2].physical, 0.0)
    }

    @Test fun primarySecondaryBarcodeAndSupplierArticleCodesAreSearchable() {
        val links = buildJsonArray { add(buildJsonObject { put("fornitore_id", "s1"); put("codice_fornitore", "SUP-CODE") }) }
        val p = product(suppliers = links)
        assertTrue(p.matchesBarcode(" shared "))
        assertTrue(p.matchesBarcode("alt"))
        assertFalse(p.matchesBarcode(""))
        assertEquals(listOf(p), wpFilter(listOf(p), "SUP-code", "", "Vestiario", "s1"))
        assertEquals(listOf(p), wpFilter(listOf(p), " alt ", "", "", ""))
        assertTrue(wpFilter(listOf(p), "missing", "", "", "").isEmpty())
        assertTrue(wpFilter(listOf(p), "", "", "", "s2").isEmpty())
    }

    @Test fun duplicatedVariantBarcodeRequiresUserSelectionNotAnArbitraryFirstProduct() {
        val rows = listOf(product("m", name = "Polo - Tg. M"), product("l", name = "Polo - Tg. L"))
        assertEquals(2, rows.filter { it.matchesBarcode("SHARED") }.size)
        assertEquals("Polo", wpBaseName("Polo - Tg. M"))
        assertEquals("M", wpSize("Polo - Tg. M"))
        assertEquals("", wpSize("Polo"))
    }

    @Test fun supplierGroupingIncludesEverySupplierNotJustThePrimaryOne() {
        val links = buildJsonArray {
            add(buildJsonObject { put("fornitore_id", "s1"); put("principale", true) })
            add(buildJsonObject { put("fornitore_id", "s2"); put("principale", false) })
        }
        val p = product(suppliers = links)
        val groups = wpSupplierGroups(listOf(p))
        assertEquals(setOf("s1", "s2"), groups.keys)
        assertEquals(listOf(p), groups["s1"]); assertEquals(listOf(p), groups["s2"])
    }

    @Test fun integerPhysicalInputRejectsFractionsExponentZeroAndOverflowButDecimalPricesAreAllowed() {
        assertEquals(12, wpInteger("12"))
        assertEquals(-2, wpInteger("-2"))
        assertNull(wpInteger("1.5")); assertNull(wpInteger("1,5")); assertNull(wpInteger("1e2"))
        assertNull(wpInteger("100000000")); assertNull(wpInteger("0", positive = true))
        assertEquals(12.75, wpDecimal("12,75")!!, 0.0)
        assertNull(wpDecimal("NaN")); assertNull(wpDecimal("Infinity"))
        assertEquals("12,75", wpQuantity(12.75)); assertEquals("2", wpQuantity(2.0))
    }

    @Test fun draftSerializationPreservesSecondarySuppliersPricesCodesSerialPhotoAndAliases() {
        val draft = WarehouseProductDraft(name = " Cavo ", price = "12,50", minimum = "1,5", serial = true,
            photo = "https://example.test/a.jpg", aliases = "A\nB;C",
            suppliers = listOf(WarehouseProductSupplierDraft("s1", "8,5", "SUP1", true),
                WarehouseProductSupplierDraft("s2", "7", "SUP2", false)))
        assertNull(draft.error(editing = false))
        val payload = draft.payload()
        assertEquals("Cavo", payload.wpText("nome"))
        assertEquals(12.5, payload.wpNumber("prezzo_acquisto"), 0.0)
        assertEquals(1.5, payload.wpNumber("giacenza_minima"), 0.0)
        assertEquals("true", payload.wpText("ha_seriale"))
        assertEquals(listOf("A", "B", "C"), payload.wpStrings("barcodes"))
        assertEquals("SUP2", payload.wpRows("suppliers")[1].wpText("codice_fornitore"))
        assertEquals("7.0", payload.wpRows("suppliers")[1].wpText("prezzo_acquisto"))
    }

    @Test fun draftsValidateMandatoryFieldsUniqueSuppliersBarcodesAndTaglie() {
        val draft = WarehouseProductDraft(name = "Polo", category = "Vestiario")
        assertNotNull(draft.error(false))
        assertNull(draft.copy(variants = listOf(WarehouseProductVariantDraft("M", "SHARED", "1"))).error(false))
        assertNotNull(draft.copy(variants = listOf(WarehouseProductVariantDraft("M"), WarehouseProductVariantDraft("m"))).error(false))
        assertNotNull(draft.copy(category = "Materiali", barcode = "A", aliases = "a").error(false))
        assertNotNull(draft.copy(category = "Materiali", aliases = "A\na").error(false))
        assertNotNull(draft.copy(category = "Materiali", initialStock = "1.5").error(false))
        assertNull(draft.copy(initialStock = "1.5").error(true))
        assertNotNull(draft.copy(suppliers = listOf(WarehouseProductSupplierDraft("a"), WarehouseProductSupplierDraft("a"))).error(true))
        assertNull(draft.error(false, addingSize = true))
    }

    @Test fun editingDraftRetainsCurrentValuesAndNeverUsesStockAsInitialLoad() {
        val source = product()
        val draft = WarehouseProductDraft.from(source)
        assertEquals(source.name, draft.name); assertEquals("15.5", draft.price)
        assertEquals("ALT", draft.aliases); assertEquals("0", draft.initialStock)
        assertEquals("p1", (source.expected["component"] as JsonObject).wpText("id"))
    }

    @Test fun bulkCartAccumulatesRepeatedScansWithoutMixingVariantsAndPreservesOriginalConflictSnapshot() {
        val m = product("m")
        val l = product("l")
        var cart = wpAddToCart(emptyList(), m)
        cart = wpAddToCart(cart, m)
        cart = wpAddToCart(cart, l)
        assertEquals(2, cart.size); assertEquals(2, cart[0].quantity); assertEquals(1, cart[1].quantity)
        assertEquals(m.expected, cart[0].product.expected)
        val refreshed = product("m", free = 99.0)
        cart = wpAddToCart(cart, refreshed)
        assertEquals(5.0, cart[0].product.free, 0.0)
    }

    @Test fun historyFiltersUseTypeQueryAndInclusiveDateBounds() {
        val row = buildJsonObject { put("data_movimento", "2026-11-10T10:00:00+00:00"); put("tipo_movimento", "carico"); put("causale", "DDT A") }
        assertTrue(wpMovementMatches(row, "carico", "ddt", "2026-11-10", "2026-11-10"))
        assertFalse(wpMovementMatches(row, "scarico", "", "", ""))
        assertFalse(wpMovementMatches(row, "", "", "2026-11-11", ""))
        assertFalse(wpMovementMatches(row, "", "", "", "2026-11-09"))
        val expected = java.time.OffsetDateTime.parse(row.wpText("data_movimento")).atZoneSameInstant(java.time.ZoneId.systemDefault())
            .format(java.time.format.DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm"))
        assertEquals(expected, wpDate(row.wpText("data_movimento")))
    }

    @Test fun chartUsesProductionBalancesAndReconstructsMissingBalancesFromCurrentStock() {
        val rows = listOf(buildJsonObject { put("quantita", 5); put("giacenza_dopo", 5) },
            buildJsonObject { put("quantita", -2); put("giacenza_dopo", 3) })
        assertEquals(listOf(5.0, 3.0), wpChartBalances(rows, 3.0))
        assertEquals(listOf(7.0, 4.0), wpChartBalances(listOf(
            buildJsonObject { put("quantita", 2) }, buildJsonObject { put("quantita", -3) }), 4.0))
    }

    @Test fun labelFormatsAndCopiesPaginateExactlyLikeTheWebModule() {
        assertEquals(1 to 1, wpLabelGrid("singola")); assertEquals(2 to 4, wpLabelGrid("2x4"))
        assertEquals(3 to 5, wpLabelGrid("3x5")); assertEquals(4 to 8, wpLabelGrid("4x8"))
        assertEquals(2, wpLabelPages(9, 1, "2x4")); assertEquals(2, wpLabelPages(8, 2, "2x4"))
        assertEquals(2, wpLabelPages(16, 1, "3x5")); assertEquals(1, wpLabelPages(32, 1, "4x8"))
    }
}
