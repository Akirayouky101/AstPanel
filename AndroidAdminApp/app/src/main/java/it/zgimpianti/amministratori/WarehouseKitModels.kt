package it.zgimpianti.amministratori

import kotlinx.serialization.json.*

internal val warehouseKitReadActions = setOf("kits-load", "kits-history", "kits-missing", "kits-internal-orders",
    "kits-internal-order", "kits-product-lookup", "kits-availability", "kits-task-options")

internal fun JsonObject.wkRows(key: String) = (get(key) as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()
internal fun JsonObject.wkStrings(key: String) = (get(key) as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.orEmpty()
internal fun JsonObject.wkInt(key: String) = text(key).toDoubleOrNull()?.toInt() ?: 0

internal data class WarehouseKitLine(val id: String, val productId: String, val name: String, val code: String, val barcode: String,
    val quantity: Int, val missing: Int, val serials: List<String>)

internal data class WarehouseKit(val raw: JsonObject, val lines: List<WarehouseKitLine>) {
    val id get() = raw.text("id")
    val code get() = raw.text("codice_kit")
    val name get() = raw.text("nome_kit")
    val state get() = raw.text("stato")
    val recipientType get() = raw.text("destinatario_tipo")
    val recipient get() = raw.text("destinatario_nome").ifBlank { raw.text("destinatario_altro") }
    val updatedAt get() = raw.text("updated_at")
    val qrKit get() = raw.text("qr_kit").ifBlank { code }
    val deliveryCode get() = raw.text("codice_consegna")
    val qrDelivery get() = raw.text("qr_consegna").ifBlank { deliveryCode }
    val totalQuantity get() = lines.sumOf { it.quantity }
    val totalMissing get() = lines.sumOf { it.missing }
    val editable get() = state == "preparazione"
}

internal data class WarehouseKitProduct(val id: String, val name: String, val code: String, val barcode: String,
    val aliases: List<String>, val category: String, val serial: Boolean, val stock: Int, val free: Int, val unit: String)

internal data class WarehouseKitStats(val total: Int, val preparation: Int, val ready: Int, val delivered: Int,
    val canceled: Int, val deleted: Int, val withMissing: Int)

internal data class WarehouseKitBatchLine(val productId: String, val name: String, val code: String, val serial: Boolean,
    val quantity: Int, val serials: List<String>)

internal data class WarehouseKitScanResult<T>(val value: T, val message: String, val error: Boolean)

internal fun warehouseKitStateName(value: String) = when (value) {
    "preparazione" -> "In preparazione"
    "pronto" -> "In consegna"
    "consegnato" -> "Consegnato"
    "annullato" -> "Annullato"
    "eliminato" -> "Eliminato"
    else -> value
}

internal fun warehouseKitRecipientName(value: String) = when (value) {
    "cliente" -> "Cliente"
    "dipendente" -> "Dipendente"
    "altro" -> "Altro"
    else -> value
}

internal fun warehouseKitParse(data: JsonObject): List<WarehouseKit> = data.wkRows("kits").map { kit ->
    WarehouseKit(kit, kit.wkRows("items").map { item ->
        WarehouseKitLine(item.text("id"), item.text("prodotto_id"), item.text("prodotto_nome").ifBlank { "Componente" },
            item.text("prodotto_codice"), item.text("prodotto_barcode"), item.wkInt("quantita"), item.wkInt("quantita_mancante"),
            item.wkStrings("seriali"))
    })
}

internal fun warehouseKitProducts(data: JsonObject): List<WarehouseKitProduct> = data.wkRows("products").map {
    WarehouseKitProduct(it.text("id"), it.text("nome"), it.text("codice"), it.text("barcode"), it.wkStrings("alias"),
        it.text("categoria"), it.flag("ha_seriale"), it.wkInt("quantita_disponibile"), it.wkInt("libera"),
        it.text("um").ifBlank { it.text("unita_misura") }.ifBlank { "pz" })
}

internal fun warehouseKitFilter(kits: List<WarehouseKit>, query: String, state: String, recipientType: String): List<WarehouseKit> {
    val needle = query.trim().lowercase()
    return kits.filter { kit ->
        (if (state == "attivi") kit.state !in setOf("eliminato", "annullato") else state == "tutti" || kit.state == state) &&
            (recipientType.isBlank() || kit.recipientType == recipientType) &&
            (needle.isEmpty() || listOf(kit.code, kit.name, kit.recipient, kit.deliveryCode, kit.raw.text("descrizione"))
                .any { it.lowercase().contains(needle) } || kit.lines.any { it.name.lowercase().contains(needle) ||
                it.code.equals(needle, true) || it.serials.any { serial -> serial.equals(needle, true) } })
    }
}

internal fun warehouseKitStats(kits: List<WarehouseKit>): WarehouseKitStats {
    val live = kits.filter { it.state != "eliminato" }
    return WarehouseKitStats(live.size, kits.count { it.state == "preparazione" }, kits.count { it.state == "pronto" },
        kits.count { it.state == "consegnato" }, kits.count { it.state == "annullato" }, kits.count { it.state == "eliminato" },
        live.count { it.totalMissing > 0 })
}

/** Transizioni consentite dalla RPC: (stato destinazione, etichetta). */
internal fun warehouseKitTransitions(state: String): List<Pair<String, String>> = when (state) {
    "preparazione" -> listOf("pronto" to "Metti In consegna")
    "pronto" -> listOf("preparazione" to "Torna in preparazione")
    else -> emptyList()
}

internal fun warehouseKitFindProduct(products: List<WarehouseKitProduct>, code: String): WarehouseKitProduct? {
    val value = code.trim()
    if (value.isEmpty()) return null
    return products.firstOrNull { it.barcode.equals(value, true) } ?: products.firstOrNull { it.code.equals(value, true) }
        ?: products.firstOrNull { product -> product.aliases.any { it.equals(value, true) } }
}

internal fun warehouseKitParseSerials(value: String): List<String> =
    value.split('\n', ',', ';').map { it.trim() }.filter { it.isNotEmpty() }

internal fun warehouseKitSerialError(serials: List<String>, quantity: Int): String? = when {
    serials.any { it.length > 100 } -> "Ogni seriale deve avere al massimo 100 caratteri."
    serials.map { it.lowercase() }.toSet().size != serials.size -> "Seriali ripetuti."
    serials.size > quantity -> "Seriali superiori alla quantita ($quantity)."
    else -> null
}

internal fun warehouseKitQuantity(value: String): Int? = value.trim().toIntOrNull()?.takeIf { it in 1..100000 }

internal fun warehouseKitFormError(draft: JsonObject): String? = when {
    draft.text("nome_kit").isBlank() -> "Nome kit obbligatorio."
    draft.text("nome_kit").length > 255 -> "Nome kit troppo lungo."
    draft.text("destinatario_tipo") == "cliente" && draft.text("cliente_id").isBlank() -> "Selezionare il cliente."
    draft.text("destinatario_tipo") == "dipendente" && draft.text("dipendente_id").isBlank() -> "Selezionare il dipendente."
    draft.text("destinatario_tipo") == "altro" && draft.text("destinatario_altro").isBlank() -> "Indicare il destinatario."
    draft.text("destinatario_tipo") !in setOf("cliente", "dipendente", "altro") -> "Selezionare il tipo destinatario."
    else -> null
}

/** Scansione multipla: un codice prodotto incrementa la riga; un codice di prodotto con seriale apre la richiesta seriale. */
internal fun warehouseKitBatchAdd(batch: List<WarehouseKitBatchLine>, product: WarehouseKitProduct, serial: String? = null):
    WarehouseKitScanResult<List<WarehouseKitBatchLine>> {
    val clean = serial?.trim().orEmpty()
    val existing = batch.firstOrNull { it.productId == product.id }
    if (clean.isNotEmpty() && batch.any { line -> line.serials.any { it.equals(clean, true) } })
        return WarehouseKitScanResult(batch, "Seriale $clean gia letto.", true)
    val next = if (existing == null) batch + WarehouseKitBatchLine(product.id, product.name, product.code, product.serial, 1,
        listOfNotNull(clean.ifEmpty { null }))
    else batch.map { if (it.productId == product.id) it.copy(quantity = it.quantity + 1,
        serials = if (clean.isEmpty()) it.serials else it.serials + clean) else it }
    return WarehouseKitScanResult(next, "${product.name}: ${(existing?.quantity ?: 0) + 1}", false)
}

/** Picking: le chiavi sono id riga; valore = quantita prelevata. I seriali letti vengono tracciati a parte. */
internal fun warehouseKitPick(kit: WarehouseKit, products: List<WarehouseKitProduct>, picked: Map<String, Int>,
    pickedSerials: Set<String>, code: String): WarehouseKitScanResult<Pair<Map<String, Int>, Set<String>>> {
    val value = code.trim()
    val bySerial = kit.lines.firstOrNull { line -> line.serials.any { it.equals(value, true) } }
    if (bySerial != null) {
        val serial = bySerial.serials.first { it.equals(value, true) }
        if (serial.lowercase() in pickedSerials) return WarehouseKitScanResult(picked to pickedSerials, "Seriale $serial gia verificato.", true)
        val count = picked[bySerial.id] ?: 0
        if (count >= bySerial.quantity) return WarehouseKitScanResult(picked to pickedSerials, "${bySerial.name} gia completo.", true)
        return WarehouseKitScanResult((picked + (bySerial.id to count + 1)) to (pickedSerials + serial.lowercase()),
            "${bySerial.name} seriale $serial: ${count + 1}/${bySerial.quantity}", false)
    }
    val product = warehouseKitFindProduct(products, value)
    val candidates = kit.lines.filter { line -> (product != null && line.productId == product.id) ||
        line.barcode.equals(value, true) || line.code.equals(value, true) }
    if (candidates.isEmpty()) return WarehouseKitScanResult(picked to pickedSerials, "Codice $value non presente nel kit.", true)
    val line = candidates.firstOrNull { (picked[it.id] ?: 0) < it.quantity }
        ?: return WarehouseKitScanResult(picked to pickedSerials, "${candidates.first().name} gia completo.", true)
    if (line.serials.size >= line.quantity && line.serials.isNotEmpty())
        return WarehouseKitScanResult(picked to pickedSerials, "${line.name}: scansionare il seriale.", true)
    val count = (picked[line.id] ?: 0) + 1
    return WarehouseKitScanResult((picked + (line.id to count)) to pickedSerials, "${line.name}: $count/${line.quantity}", false)
}

internal fun warehouseKitPickingComplete(kit: WarehouseKit, picked: Map<String, Int>) =
    kit.lines.isNotEmpty() && kit.lines.all { (picked[it.id] ?: 0) >= it.quantity }

internal fun warehouseKitCodeMatches(expected: List<String>, value: String) =
    value.trim().isNotEmpty() && expected.any { it.isNotBlank() && it.equals(value.trim(), true) }

internal fun warehouseKitQrVerified(kit: WarehouseKit, kitCode: String, deliveryCode: String) =
    warehouseKitCodeMatches(listOf(kit.code, kit.qrKit), kitCode) &&
        warehouseKitCodeMatches(listOf(kit.deliveryCode, kit.qrDelivery), deliveryCode)

internal fun warehouseKitByCode(kits: List<WarehouseKit>, code: String): WarehouseKit? =
    kits.firstOrNull { warehouseKitCodeMatches(listOf(it.code, it.qrKit), code) }
        ?: kits.firstOrNull { warehouseKitCodeMatches(listOf(it.deliveryCode, it.qrDelivery), code) }

/** Quantita intera della riga d'ordine interno; null se frazionaria/non valida (mai arrotondata). */
internal fun warehouseKitOrderLineQuantity(line: JsonObject): Int? {
    if (line.flag("frazionaria")) return null
    val value = line.text("quantita").toBigDecimalOrNull() ?: return null
    return runCatching { value.stripTrailingZeros().intValueExact() }.getOrNull()?.takeIf { it in 1..100000 }
}

internal fun warehouseKitOrderLineLabel(line: JsonObject) =
    line.text("codice").ifBlank { line.text("descrizione") }.ifBlank { "riga" }

/** Righe con prodotto ma quantita non intera: bloccano l'aggiunta (nessun arrotondamento). */
internal fun warehouseKitOrderFractionalError(lines: List<JsonObject>): String? {
    val bad = lines.filter { it.text("prodotto_id").isNotBlank() && warehouseKitOrderLineQuantity(it) == null }
    if (bad.isEmpty()) return null
    return "Quantita non intere nell'ordine interno (" + bad.joinToString { "${warehouseKitOrderLineLabel(it)}: ${it.text("quantita")}" } +
        "). Le giacenze sono a pezzi interi: correggere l'ordine interno, nessuna riga aggiunta."
}

/** Verifica ordine interno: chiave id riga, valore quantita verificata (limitata alla quantita ordinata). */
internal fun warehouseKitVerifyOrderLine(lines: List<JsonObject>, verified: Map<String, Int>, products: List<WarehouseKitProduct>,
    code: String): WarehouseKitScanResult<Map<String, Int>> {
    val product = warehouseKitFindProduct(products, code)
    val matches = lines.filter { line -> line.text("prodotto_id").isNotBlank() &&
        (line.text("prodotto_id") == product?.id || line.text("codice").equals(code.trim(), true)) }
    if (matches.isEmpty()) return WarehouseKitScanResult(verified, "Codice ${code.trim()} non presente nell'ordine.", true)
    val whole = matches.filter { warehouseKitOrderLineQuantity(it) != null }
    if (whole.isEmpty()) return WarehouseKitScanResult(verified, "${warehouseKitOrderLineLabel(matches.first())}: quantita " +
        "${matches.first().text("quantita")} non intera, correggere l'ordine interno.", true)
    val line = whole.firstOrNull { (verified[it.text("id")] ?: 0) < warehouseKitOrderLineQuantity(it)!! }
        ?: return WarehouseKitScanResult(verified, "${whole.first().text("descrizione")} gia verificato.", true)
    val count = (verified[line.text("id")] ?: 0) + 1
    return WarehouseKitScanResult(verified + (line.text("id") to count),
        "${line.text("descrizione")}: $count/${warehouseKitOrderLineQuantity(line)}", false)
}

/** Righe d'ordine da inviare (line_id, quantita); la RPC rilegge e valida le righe sotto lock. */
internal fun warehouseKitOrderLines(lines: List<JsonObject>, verified: Map<String, Int>?): List<Pair<String, Int>> =
    lines.filter { it.text("prodotto_id").isNotBlank() }.mapNotNull { line ->
        val ordered = warehouseKitOrderLineQuantity(line) ?: return@mapNotNull null
        val quantity = if (verified == null) ordered else minOf(verified[line.text("id")] ?: 0, ordered)
        if (quantity > 0) line.text("id") to quantity else null
    }

internal fun warehouseKitOrderItems(lines: List<JsonObject>, verified: Map<String, Int>?): List<Pair<String, Int>> {
    val byId = lines.associateBy { it.text("id") }
    return warehouseKitOrderLines(lines, verified).map { (id, quantity) -> byId.getValue(id).text("prodotto_id") to quantity }
        .groupBy({ it.first }, { it.second }).map { (id, values) -> id to values.sum() }
}

internal fun warehouseKitOrderLinesPayload(lines: List<Pair<String, Int>>) = buildJsonArray {
    lines.forEach { (id, quantity) -> addJsonObject { put("line_id", id); put("quantita", quantity) } }
}

internal fun warehouseKitItemsPayload(items: List<Pair<String, Int>>, serials: Map<String, List<String>> = emptyMap()) = buildJsonArray {
    items.forEach { (id, quantity) -> addJsonObject {
        put("prodotto_id", id); put("quantita", quantity)
        putJsonArray("seriali") { serials[id].orEmpty().forEach { add(it) } }
    } }
}

internal fun warehouseKitHeaderLines(kit: WarehouseKit) = listOf(
    "Kit ${kit.code} - ${kit.name}",
    "Destinatario (${warehouseKitRecipientName(kit.recipientType)}): ${kit.recipient.ifBlank { "-" }}",
    "Stato: ${warehouseKitStateName(kit.state)}",
    "Componenti: ${kit.lines.size} righe, ${kit.totalQuantity} pezzi" + if (kit.totalMissing > 0) " (mancanti ${kit.totalMissing})" else "")

internal fun warehouseKitPickingLines(kit: WarehouseKit) = warehouseKitHeaderLines(kit) + "" + "LISTA DI PRELIEVO" +
    kit.lines.flatMap { line -> listOf("[  ] ${line.quantity} x ${line.name}  ${line.code}  ${line.barcode}".trim() +
        if (line.missing > 0) "  MANCANTI ${line.missing}" else "") + line.serials.map { "      S/N $it" } } +
    listOf("", "Preparato da: ____________________   Data: ____________")

internal fun warehouseKitDeliveryLines(kit: WarehouseKit) = warehouseKitHeaderLines(kit) +
    listOf("Codice consegna: ${kit.deliveryCode}", "", "DOCUMENTO DI CONSEGNA") +
    kit.lines.flatMap { line -> listOf("${line.quantity} x ${line.name}  ${line.code}".trim()) + line.serials.map { "      S/N $it" } } +
    (if (kit.state == "consegnato") listOf("", "Consegnato il ${kit.raw.text("consegnato_a").take(16).replace('T', ' ')} da ${
        kit.raw.text("consegnato_da_nome_completo").ifBlank { kit.raw.text("consegnato_da_nome") }}") else emptyList()) +
    listOf("", "Consegnato da: ____________________", "Ricevuto da: ______________________", "Firma: ____________________________")

/* ---------- Lavorazione da kit (parita con task-wizard.js) ---------- */

internal val warehouseKitTaskPriorities = listOf("bassa" to "Bassa", "media" to "Media", "alta" to "Alta")

internal data class WarehouseKitTaskDay(val date: String, val start: String = "", val end: String = "", val fullDay: Boolean = false)

internal fun warehouseKitParseDate(value: String): java.time.LocalDate? =
    runCatching { java.time.LocalDate.parse(value.trim()) }.getOrNull()

/** Giornate dell'intervallo; come il web i weekend sono esclusi di default. Massimo 367 giorni. */
internal fun warehouseKitTaskDays(start: String, end: String, includeWeekends: Boolean = false,
    previous: List<WarehouseKitTaskDay> = emptyList()): List<WarehouseKitTaskDay> {
    val from = warehouseKitParseDate(start) ?: return emptyList()
    val to = warehouseKitParseDate(end) ?: return emptyList()
    if (to.isBefore(from) || java.time.temporal.ChronoUnit.DAYS.between(from, to) > 366) return emptyList()
    val kept = previous.associateBy { it.date }
    return generateSequence(from) { it.plusDays(1) }.takeWhile { !it.isAfter(to) }
        .filter { includeWeekends || it.dayOfWeek != java.time.DayOfWeek.SATURDAY && it.dayOfWeek != java.time.DayOfWeek.SUNDAY }
        .map { kept[it.toString()] ?: WarehouseKitTaskDay(it.toString()) }.toList()
}

private val warehouseKitTimePattern = Regex("^([01]\\d|2[0-3]):[0-5]\\d$")
private fun warehouseKitMinutes(value: String) = value.substring(0, 2).toInt() * 60 + value.substring(3, 5).toInt()

internal fun warehouseKitDayError(day: WarehouseKitTaskDay): String? {
    if (day.fullDay || day.start.isBlank() && day.end.isBlank()) return null
    return if (!warehouseKitTimePattern.matches(day.start) || !warehouseKitTimePattern.matches(day.end) ||
        warehouseKitMinutes(day.end) <= warehouseKitMinutes(day.start)) "Orari non validi per il ${day.date}." else null
}

/** Ore stimate: (fine - inizio - pausa) / 60; giornata intera 08:00-17:00 con 60 minuti di pausa. */
internal fun warehouseKitTaskHours(days: List<WarehouseKitTaskDay>): Double = Math.round(days.sumOf { day ->
    when {
        day.fullDay -> 8.0
        warehouseKitDayError(day) != null || day.start.isBlank() -> 0.0
        else -> (warehouseKitMinutes(day.end) - warehouseKitMinutes(day.start)) / 60.0
    }
} * 100) / 100.0

internal fun warehouseKitTaskError(title: String, clientId: String, start: String, end: String, days: List<WarehouseKitTaskDay>,
    employees: Set<String>): String? {
    val from = warehouseKitParseDate(start)
    val to = warehouseKitParseDate(end)
    return when {
        title.isBlank() -> "Inserisci il titolo della lavorazione."
        title.trim().length > 255 -> "Titolo troppo lungo."
        clientId.isBlank() -> "Seleziona un cliente."
        from == null || to == null -> "Inserisci data di inizio e scadenza (AAAA-MM-GG)."
        from != null && to != null && to.isBefore(from) -> "La scadenza deve seguire la data di inizio."
        days.isEmpty() -> "La lavorazione deve avere almeno una giornata."
        days.any { warehouseKitDayError(it) != null } -> days.firstNotNullOf { warehouseKitDayError(it) }
        employees.isEmpty() -> "Seleziona almeno un dipendente."
        employees.size > 50 -> "Massimo 50 dipendenti."
        else -> null
    }
}

internal fun warehouseKitTaskPayload(title: String, description: String, category: String, clientId: String, priority: String,
    start: String, end: String, days: List<WarehouseKitTaskDay>, employees: List<String>, quotes: List<String>, parentId: String,
    visitKind: String = "initial") = buildJsonObject {
    put("titolo", title.trim()); put("descrizione", description.trim()); put("categoria", category.trim())
    put("cliente_id", clientId); put("priorita", priority); put("data_inizio", start.trim()); put("scadenza", end.trim())
    putJsonArray("giornate") { days.forEach { day -> addJsonObject {
        put("data", day.date); put("giornata_intera", day.fullDay)
        put("ora_inizio", if (day.fullDay) "08:00" else day.start.trim()); put("ora_fine", if (day.fullDay) "17:00" else day.end.trim())
    } } }
    putJsonArray("dipendenti") { employees.forEach { add(it) } }
    putJsonArray("preventivi") { quotes.forEach { add(it) } }
    put("visit_kind", visitKind)
    if (parentId.isNotBlank()) put("parent_task_id", parentId)
}
