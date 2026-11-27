package it.zgimpianti.amministratori

import kotlinx.serialization.json.*
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

internal fun JsonObject.wpText(key: String): String = (get(key) as? JsonPrimitive)?.contentOrNull.orEmpty()
internal fun JsonObject.wpNumber(key: String): Double = wpText(key).toDoubleOrNull() ?: 0.0
internal fun JsonObject.wpRows(key: String): List<JsonObject> = (get(key) as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()
internal fun JsonObject.wpStrings(key: String): List<String> = (get(key) as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.orEmpty()
internal fun wpQuantity(value: Double): String = java.math.BigDecimal.valueOf(value).stripTrailingZeros().toPlainString().replace('.', ',')
internal fun wpDate(value: String): String = runCatching {
    OffsetDateTime.parse(value).atZoneSameInstant(ZoneId.systemDefault()).format(DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm", Locale.ITALY))
}.getOrDefault(value)
internal fun wpDecimal(value: String): Double? = value.trim().replace(',', '.').toDoubleOrNull()?.takeIf { it.isFinite() }
internal fun wpInteger(value: String, positive: Boolean = false): Int? =
    value.trim().toIntOrNull()?.takeIf { kotlin.math.abs(it.toLong()) <= 99999999 && (!positive || it > 0) }

internal data class WarehouseProduct(val raw: JsonObject) {
    val id get() = raw.wpText("id")
    val name get() = raw.wpText("nome")
    val code get() = raw.wpText("codice")
    val barcode get() = raw.wpText("barcode")
    val aliases get() = raw.wpStrings("barcodes")
    val category get() = raw.wpText("categoria")
    val supplierLinks get() = raw.wpRows("suppliers").ifEmpty {
        raw.wpText("fornitore_id").takeIf { it.isNotBlank() }?.let { supplier -> listOf(buildJsonObject {
            put("fornitore_id", supplier); put("prezzo_acquisto", raw.wpNumber("prezzo_acquisto"))
            put("codice_fornitore", raw.wpText("codice_fornitore")); put("principale", true)
        }) }.orEmpty()
    }
    val expected get() = raw["expected"] as? JsonObject ?: JsonObject(emptyMap())
    val stock get() = raw["stock"] as? JsonObject ?: JsonObject(emptyMap())
    val physical get() = stock.wpNumber("giacenza_fisica")
    val reserved get() = stock.wpNumber("giacenza_impegnata")
    val free get() = stock.wpNumber("giacenza_libera")
    val minimum get() = raw.wpNumber("giacenza_minima")
    val unit get() = raw.wpText("um").ifBlank { raw.wpText("unita_misura").ifBlank { "pz" } }
    val status get() = when { free <= 0 -> "esauriti"; free <= minimum -> "bassa"; else -> "disponibili" }
    fun matchesBarcode(value: String) = (listOf(barcode) + aliases).any { it.isNotBlank() && it.equals(value.trim(), true) }
}

internal data class WarehouseProductStats(val total: Int, val available: Int, val low: Int, val exhausted: Int, val reserved: Int)
internal fun wpStats(products: List<WarehouseProduct>) = WarehouseProductStats(products.size,
    products.count { it.status == "disponibili" }, products.count { it.status == "bassa" },
    products.count { it.status == "esauriti" }, products.count { it.reserved > 0 })

internal fun wpFilter(products: List<WarehouseProduct>, query: String, status: String, category: String, supplier: String): List<WarehouseProduct> {
    val q = query.trim()
    return products.filter { product ->
        (q.isEmpty() || (listOf(product.name, product.code, product.barcode, product.raw.wpText("descrizione")) +
            product.aliases + product.supplierLinks.map { it.wpText("codice_fornitore") }).any { it.contains(q, true) }) &&
            (status.isEmpty() || if (status == "impegnati") product.reserved > 0 else product.status == status) &&
            (category.isEmpty() || product.category == category) &&
            (supplier.isEmpty() || product.supplierLinks.any { it.wpText("fornitore_id") == supplier } ||
                product.raw.wpText("fornitore_id") == supplier)
    }
}

internal fun wpSupplierGroups(products: List<WarehouseProduct>): Map<String, List<WarehouseProduct>> =
    products.flatMap { product ->
        val ids = product.supplierLinks.map { it.wpText("fornitore_id") }.ifEmpty { listOf(product.raw.wpText("fornitore_id")) }
        ids.distinct().map { it to product }
    }.groupBy({ it.first }, { it.second })

internal data class WarehouseProductSupplierDraft(val id: String, val price: String = "0", val code: String = "", val primary: Boolean = false)
internal fun wpBaseName(name: String) = name.replace(Regex("\\s*-\\s*Tg\\.\\s*.+$", RegexOption.IGNORE_CASE), "")
internal fun wpSize(name: String) = Regex("-\\s*Tg\\.\\s*(.+)$", RegexOption.IGNORE_CASE).find(name)?.groupValues?.get(1)?.trim().orEmpty()
internal data class WarehouseProductVariantDraft(val size: String = "", val barcode: String = "", val stock: String = "0")
internal data class WarehouseProductDraft(
    val name: String = "", val description: String = "", val category: String = "Componentistica", val code: String = "",
    val barcode: String = "", val aliases: String = "", val unit: String = "pz", val price: String = "0",
    val minimum: String = "0", val initialStock: String = "0", val photo: String = "", val serial: Boolean = false,
    val suppliers: List<WarehouseProductSupplierDraft> = emptyList(),
    val variants: List<WarehouseProductVariantDraft> = emptyList()
) {
    fun error(editing: Boolean, addingSize: Boolean = false): String? = when {
        name.isBlank() -> "Inserire il nome del prodotto."
        unit.isBlank() || category.isBlank() -> "Categoria e unità di misura obbligatorie."
        wpDecimal(price)?.let { it >= 0 && it <= 99999999 } != true -> "Prezzo acquisto non valido."
        wpDecimal(minimum)?.let { it >= 0 && it <= 99999999 } != true -> "Scorta minima non valida."
        !editing && wpInteger(initialStock) == null -> "Giacenza fisica non valida: usare numeri interi."
        suppliers.any { wpDecimal(it.price)?.let { price -> price >= 0 && price <= 99999999 } != true } -> "Prezzo fornitore non valido."
        suppliers.map { it.id }.distinct().size != suppliers.size -> "Fornitori duplicati."
        suppliers.isNotEmpty() && suppliers.count { it.primary } != 1 -> "Scegliere un fornitore principale."
        !editing && !addingSize && category == "Vestiario" && variants.isEmpty() -> "Inserire almeno una taglia."
        variants.any { it.size.isBlank() || wpInteger(it.stock) == null } -> "Ogni taglia richiede nome e giacenza intera."
        variants.map { it.size.trim().uppercase() }.distinct().size != variants.size -> "Taglie duplicate."
        aliasList().any { it.equals(barcode.trim(), true) } -> "Il barcode principale è già tra i secondari."
        aliasList().map { it.lowercase() }.distinct().size != aliasList().size -> "Barcode secondari duplicati."
        else -> null
    }
    fun aliasList() = aliases.split('\n', ';', ',').map { it.trim() }.filter { it.isNotEmpty() }
    fun payload() = buildJsonObject {
        put("nome", name.trim()); put("descrizione", description.trim()); put("categoria", category.trim())
        put("codice", code.trim()); put("barcode", barcode.trim()); put("um", unit.trim())
        put("prezzo_acquisto", wpDecimal(price) ?: 0.0); put("giacenza_minima", wpDecimal(minimum) ?: 0.0)
        put("foto_url", photo); put("ha_seriale", serial)
        put("barcodes", JsonArray(aliasList().map(::JsonPrimitive)))
        put("suppliers", JsonArray(suppliers.map { supplier -> buildJsonObject {
            put("fornitore_id", supplier.id); put("prezzo_acquisto", wpDecimal(supplier.price) ?: 0.0)
            put("codice_fornitore", supplier.code.trim()); put("principale", supplier.primary)
        } }))
    }
    fun variantPayload() = JsonArray(variants.map { variant -> buildJsonObject {
        put("taglia", variant.size.trim()); put("barcode", variant.barcode.trim()); put("giacenza", wpInteger(variant.stock) ?: 0)
    } })
    companion object {
        fun from(product: WarehouseProduct): WarehouseProductDraft = with(product.raw) {
            WarehouseProductDraft(product.name, wpText("descrizione"), product.category, product.code, product.barcode,
                product.aliases.joinToString("\n"), product.unit, wpText("prezzo_acquisto").ifBlank { "0" },
                wpText("giacenza_minima").ifBlank { "0" }, "0", wpText("foto_url"), wpText("ha_seriale") == "true",
                product.supplierLinks.map { WarehouseProductSupplierDraft(it.wpText("fornitore_id"),
                    it.wpText("prezzo_acquisto"), it.wpText("codice_fornitore"), it.wpText("principale") == "true") })
        }
    }
}

internal data class WarehouseProductCartLine(val product: WarehouseProduct, val quantity: Int)
internal fun wpAddToCart(cart: List<WarehouseProductCartLine>, product: WarehouseProduct): List<WarehouseProductCartLine> {
    val old = cart.find { it.product.id == product.id }
    return if (old == null) cart + WarehouseProductCartLine(product, 1)
    else cart.map { if (it.product.id == product.id) it.copy(quantity = (it.quantity + 1).coerceAtMost(99999999)) else it }
}

internal fun wpMovementMatches(row: JsonObject, type: String, query: String, from: String, until: String): Boolean {
    val date = row.wpText("data_movimento").take(10)
    return (type.isEmpty() || row.wpText("tipo_movimento") == type) &&
        (query.isBlank() || row.toString().contains(query.trim(), true)) &&
        (from.isBlank() || date >= from) && (until.isBlank() || date <= until)
}

internal fun wpChartBalances(rows: List<JsonObject>, current: Double): List<Double> {
    var balance = current - rows.sumOf { it.wpNumber("quantita") }
    return rows.map { row ->
        balance = (row["giacenza_dopo"] as? JsonPrimitive)?.doubleOrNull ?: (balance + row.wpNumber("quantita"))
        balance
    }
}
