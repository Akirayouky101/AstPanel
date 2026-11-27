package it.zgimpianti.amministratori

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.time.format.DateTimeParseException
import java.util.UUID

internal val warehouseOrderStates = listOf("da_ordinare", "ordinato", "in_arrivo", "parzialmente_ricevuto", "ricevuto", "annullato")
internal fun orderStateName(value: String) = when (value) {
    "da_ordinare" -> "Da ordinare"
    "ordinato" -> "Ordinato"
    "in_arrivo" -> "In arrivo"
    "parzialmente_ricevuto" -> "Parzialmente ricevuto"
    "ricevuto" -> "Ricevuto"
    "annullato" -> "Annullato"
    else -> value
}
private fun JsonObject.woRows(key: String) = (get(key) as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()
private fun JsonObject.woNumber(key: String) = text(key).toDoubleOrNull() ?: 0.0
private fun JsonObject.woFlag(key: String) = (get(key) as? JsonPrimitive)?.booleanOrNull == true
private fun JsonObject.woStrings(key: String) = (get(key) as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.orEmpty()
private fun woMoney(value: Double) = String.format(java.util.Locale.ITALY, "%.2f EUR", value)
private fun woObject(vararg fields: Pair<String, String>) = buildJsonObject { fields.forEach { (key, value) -> put(key, value) } }
internal fun warehouseOrderValidation(record: JsonObject, rows: List<JsonObject>): String? {
    if (record.text("fornitore_id").isBlank()) return "Selezionare un fornitore."
    if (record.text("oggetto").isBlank()) return "Oggetto obbligatorio."
    for (field in listOf("data_ordine", "data_consegna_prevista")) {
        val value = record.text(field)
        if (value.isBlank() && field == "data_consegna_prevista") continue
        try { LocalDate.parse(value) } catch (_: DateTimeParseException) { return "Data non valida: usare AAAA-MM-GG." }
    }
    if (rows.isEmpty()) return "Aggiungere almeno un articolo."
    if (record.woRows("destinazioni").any { it.text("nome").isBlank() }) return "Inserire il nome di ogni destinazione."
    if (rows.any { it.text("descrizione").isBlank() || it.woNumber("quantita_ordinata") <= 0 ||
            it.woNumber("quantita_ordinata") > 99999999 || it.woNumber("quantita_ordinata") % 1.0 != 0.0 ||
            it.text("prezzo_acquisto").toDoubleOrNull()?.let { p -> p.isFinite() && p >= 0 && p <= 99999999.99 &&
                kotlin.math.abs(p * 100 - kotlin.math.round(p * 100)) < 0.00001 } != true }) {
        return "Ogni articolo richiede descrizione, quantita intera positiva e prezzo non negativo (massimo due decimali)."
    }
    var totalCents = 0L
    for (row in rows) {
        totalCents += kotlin.math.round(row.woNumber("quantita_ordinata") * row.woNumber("prezzo_acquisto") * 100).toLong()
        if (totalCents > 9999999999L) return "Il totale supera il limite contabile di 99.999.999,99 EUR."
    }
    return null
}

@Composable
internal fun WarehouseOrdersScreen(data: JsonObject, busy: Boolean,
    run: (String, JsonObject, (JsonObject) -> Unit) -> Unit) {
    val context = LocalContext.current
    val orders = data.woRows("orders")
    val suppliers = data.woRows("suppliers")
    val products = data.woRows("products")
    val offers = data.woRows("offers")
    var search by remember { mutableStateOf("") }
    var filter by remember { mutableStateOf("") }
    var supplierFilter by remember { mutableStateOf("") }
    var mode by remember { mutableStateOf("") }
    var detail by remember { mutableStateOf(buildJsonObject {}) }
    var draft by remember { mutableStateOf(buildJsonObject {}) }
    var rows by remember { mutableStateOf(listOf<JsonObject>()) }
    var error by remember { mutableStateOf<String?>(null) }
    var picker by remember { mutableStateOf(false) }
    var productSearch by remember { mutableStateOf("") }
    var receipt by remember { mutableStateOf(mapOf<String, String>()) }
    var serials by remember { mutableStateOf(mapOf<String, String>()) }
    var receiptFilter by remember { mutableStateOf("Tutti") }
    var scan by remember { mutableStateOf("") }
    var recipient by remember { mutableStateOf("") }
    var cc by remember { mutableStateOf("") }
    var requestId by remember { mutableStateOf(UUID.randomUUID().toString()) }
    var saveOperationId by remember { mutableStateOf(UUID.randomUUID().toString()) }
    var reverse by remember { mutableStateOf(true) }
    var substituteId by remember { mutableStateOf("") }
    val record = detail["record"] as? JsonObject ?: buildJsonObject {}
    val detailRows = detail.woRows("items")
    fun load(id: String, next: String = "detail") {
        error = null
        run("orders-detail", woObject("id" to id)) { result ->
            detail = result
            mode = next
        }
    }
    fun mutation(action: String, fields: JsonObject, next: String = "") {
        error = null
        val payload = buildJsonObject {
            put("id", record.text("id")); put("expectedUpdatedAt", record.text("updated_at"))
            put("operationId", UUID.randomUUID().toString())
            fields.forEach { (key, value) -> put(key, value) }
        }
        run(action, payload) { mode = next }
    }
    fun edit(existing: Boolean) {
        saveOperationId = UUID.randomUUID().toString()
        draft = if (existing) record else woObject("oggetto" to "", "fornitore_id" to "", "stato" to "da_ordinare",
            "data_ordine" to LocalDate.now().toString())
        rows = if (existing) detailRows else emptyList()
        error = null
        mode = "edit"
    }
    fun beginReceipt() {
        receipt = detailRows.associate { it.text("id") to it.text("quantita_ricevuta").ifBlank { "0" } }
        serials = detailRows.associate { it.text("id") to it.woStrings("seriali").joinToString("\n") }
        receiptFilter = "Tutti"
        error = null
        scan = ""
        mode = "receive"
    }
    fun acceptScan(value: String) {
        val normalized = value.trim()
        val qr = try { Json.parseToJsonElement(normalized) as? JsonObject } catch (_: kotlinx.serialization.SerializationException) { null }
        val candidates = products.filter { product ->
            product.text("id") == qr?.text("id") || product.text("barcode").equals(normalized, true) ||
                product.text("codice").equals(normalized, true) ||
                data.woRows("barcodes").any { it.text("component_id") == product.text("id") && it.text("barcode").equals(normalized, true) }
        }.map { it.text("id") }
        val matches = detailRows.filter { row ->
            (row.text("prodotto_id") in candidates || row.text("codice").equals(normalized, true)) &&
                (receipt[row.text("id")]?.toDoubleOrNull() ?: 0.0) < row.woNumber("quantita_ordinata")
        }
        if (matches.size != 1) {
            error = if (matches.isEmpty()) "Codice non presente tra gli articoli da ricevere." else "Codice condiviso da piu righe: selezionare la riga manualmente."
            return
        }
        val row = matches.single()
        receipt = receipt + (row.text("id") to ((receipt[row.text("id")]?.toDoubleOrNull() ?: 0.0).toInt() + 1).toString())
        error = null
        scan = ""
    }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        item { AdminHeading("Ordini fornitori", "Acquisti, ricezioni, seriali e invii email") }
        item {
            Text("${orders.size} ordini - ${woMoney(orders.sumOf { it.woNumber("totale_ordine") })}", fontWeight = FontWeight.Bold)
            Text("Da ordinare: ${orders.count { it.text("stato") == "da_ordinare" }} - In arrivo: ${orders.count { it.text("stato") in listOf("ordinato", "in_arrivo", "parzialmente_ricevuto") }} - Ricevuti: ${orders.count { it.text("stato") == "ricevuto" }}")
        }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { edit(false) }, enabled = !busy) { Text("Nuovo ordine") }
                OutlinedButton(onClick = { run("orders-load", buildJsonObject {}) {} }, enabled = !busy) { Text("Aggiorna") }
            }
        }
        item { OutlinedTextField(search, { search = it }, label = { Text("Cerca numero, fornitore o oggetto") }, modifier = Modifier.fillMaxWidth()) }
        item { WarehouseScanner({ search = it.trim() }, { error = it }, enabled = !busy) }
        item { if (mode.isBlank()) error?.let { AdminFeedback(it) } }
        item {
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                FilterChip(filter.isEmpty(), { filter = "" }, label = { Text("Tutti") })
                warehouseOrderStates.forEach { state -> FilterChip(filter == state, { filter = state }, label = { Text(orderStateName(state)) }) }
            }
        }
        item {
            OrderChoice("Fornitore", supplierFilter, listOf("" to "Tutti") + suppliers.map { it.text("id") to it.text("ragione_sociale") }, !busy) { supplierFilter = it }
        }
        val visible = orders.filter { order ->
            (filter.isEmpty() || order.text("stato") == filter) && (supplierFilter.isEmpty() || order.text("fornitore_id") == supplierFilter) &&
                listOf("numero", "codice_ordine", "barcode_ordine", "fornitore_nome", "oggetto").any { order.text(it).contains(search, true) }
        }
        if (visible.isEmpty()) item { Text("Nessun ordine trovato.") }
        items(visible, key = { it.text("id") }) { order ->
            Surface(onClick = { load(order.text("id")) }, enabled = !busy,
                border = BorderStroke(1.dp, AdminColors.Line), shape = MaterialTheme.shapes.medium) {
                Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("${order.text("numero")} - ${order.text("fornitore_nome")}", fontWeight = FontWeight.Bold)
                    Text(order.text("oggetto"))
                    Text("${orderStateName(order.text("stato"))} - ${order.text("data_ordine")}")
                    Text("Consegna: ${order.text("data_consegna_prevista").ifBlank { "-" }} - ${woMoney(order.woNumber("totale_ordine"))}")
                }
            }
        }
    }

    if (mode.isNotBlank()) AdminFormDialog(
        when (mode) { "edit" -> if (draft.text("id").isBlank()) "Nuovo ordine" else "Modifica ordine"
            "receive" -> "Ricevi merce"; "email" -> "Invia ordine"; "delete" -> "Elimina ordine"; "substitute" -> "Sostituisci prodotto"; else -> "Riepilogo ordine" },
        record.text("numero"), busy, { mode = ""; error = null }) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            error?.let { AdminFeedback(it) }
            when (mode) {
                "detail" -> {
                    Text(record.text("fornitore_nome"), fontWeight = FontWeight.Bold)
                    Text(record.text("oggetto"))
                    Text("${orderStateName(record.text("stato"))} - ${woMoney(record.woNumber("totale_ordine"))}")
                    Text("Data: ${record.text("data_ordine")} - Consegna prevista: ${record.text("data_consegna_prevista")}")
                    if (record.text("codice_ordine").isNotBlank()) Text("${record.text("codice_ordine")} - Seriale ${record.text("seriale_ordine")}")
                    if (record.text("barcode_ordine").isNotBlank()) WarehouseCodeImage(record.text("barcode_ordine"))
                    if (record.text("note_interne").isNotBlank()) Text("Note: ${record.text("note_interne")}")
                    record.woRows("destinazioni").forEach { Text("Destinazione: ${it.text("nome")} - ${it.text("indirizzo")}") }
                    detailRows.forEach { row ->
                        HorizontalDivider()
                        Text("${row.text("codice")} - ${row.text("descrizione")}", fontWeight = FontWeight.SemiBold)
                        Text("Ordinati: ${row.text("quantita_ordinata")} ${row.text("um")} - Ricevuti: ${row.text("quantita_ricevuta")}")
                        Text("${woMoney(row.woNumber("prezzo_acquisto"))} / ${row.text("um")} - Totale ${woMoney(row.woNumber("importo"))}")
                        val destination = record.woRows("destinazioni").find { it.text("id") == row.text("destinazione_id") }
                        destination?.let { Text("Destinazione: ${it.text("nome")}") }
                        if (row.woStrings("seriali").isNotEmpty()) Text("Seriali: ${row.woStrings("seriali").joinToString(", ")}")
                        if (row.woNumber("quantita_ricevuta") == 0.0 && record.text("stato") !in listOf("ricevuto", "annullato")) {
                            TextButton(onClick = { substituteId = row.text("id"); productSearch = ""; mode = "substitute" }, enabled = !busy) { Text("Sostituisci prodotto") }
                        }
                    }
                    Button(onClick = { edit(true) }, enabled = !busy) { Text("Modifica ordine") }
                    if (record.text("stato") in listOf("ordinato", "in_arrivo", "parzialmente_ricevuto")) {
                        Button(onClick = ::beginReceipt, enabled = !busy) { Text("Ricevi merce") }
                    }
                    OutlinedButton(onClick = {
                        val supplier = suppliers.find { it.text("id") == record.text("fornitore_id") }
                        recipient = supplier?.text("referente_email")?.ifBlank { supplier.text("email") }.orEmpty()
                        cc = supplier?.text("email_ufficio").orEmpty()
                        requestId = UUID.randomUUID().toString()
                        mode = "email"
                    }, enabled = !busy && record.text("stato") != "annullato") { Text("Invia email") }
                    OutlinedButton(onClick = {
                        try {
                            warehousePrint(context, "Ordine ${record.text("numero")}",
                                listOf("Fornitore: ${record.text("fornitore_nome")}", record.text("oggetto"),
                                    "Data: ${record.text("data_ordine")} - Consegna: ${record.text("data_consegna_prevista")}") +
                                    record.woRows("destinazioni").map { "Destinazione ${it.text("nome")}: ${it.text("indirizzo")}" } +
                                    detailRows.flatMap { row -> listOf("Destinazione: ${record.woRows("destinazioni").find { it.text("id") == row.text("destinazione_id") }?.text("nome") ?: "Non assegnato"}",
                                        "${row.text("codice")} - ${row.text("descrizione")}",
                                        "${row.text("quantita_ordinata")} ${row.text("um")} - Ricevuti ${row.text("quantita_ricevuta")} - ${woMoney(row.woNumber("importo"))}",
                                        "Seriali: ${row.woStrings("seriali").joinToString(", ")}") } +
                                    listOf("Totale: ${woMoney(record.woNumber("totale_ordine"))}", "Note: ${record.text("note_interne")}"),
                                record.text("barcode_ordine").takeIf { it.isNotBlank() }?.let { listOf(it to false) }.orEmpty())
                        } catch (failure: java.io.IOException) { error = failure.message }
                    }, enabled = !busy) { Text("Stampa / salva PDF") }
                    OutlinedButton(onClick = { reverse = true; mode = "delete" }, enabled = !busy) { Text("Elimina ordine") }
                    HorizontalDivider()
                    Text("Registro invii email", fontWeight = FontWeight.Bold)
                    if (detail.woRows("emails").isEmpty()) Text("Nessun invio registrato.")
                    detail.woRows("emails").forEach { email ->
                        Text("${email.text("inviato_il")} - ${email.text("inviato_da_nome")}")
                        Text(email.woStrings("destinatari").joinToString(", "))
                        if (email.text("cc").isNotBlank()) Text("CC: ${email.text("cc")}")
                    }
                    detail.woRows("deliveryRequests").filter { it.text("status") == "pending" }.forEach {
                        AdminFeedback("Invio del ${it.text("created_at")} non confermato. Verificare con il destinatario prima di ripetere l'invio.")
                    }
                }
                "edit" -> {
                    OrderChoice("Fornitore", draft.text("fornitore_id"), suppliers.filter { it.woFlag("attivo") }
                        .map { it.text("id") to it.text("ragione_sociale") }, !busy) { id ->
                        if (rows.isNotEmpty() && draft.text("fornitore_id") != id) error = "Rimuovere prima gli articoli per cambiare fornitore."
                        else {
                            val supplier = suppliers.find { it.text("id") == id }
                            draft = draft.withText("fornitore_id", id)
                            val days = supplier?.text("giorni_consegna")?.toLongOrNull() ?: 0
                            val date = try { LocalDate.parse(draft.text("data_ordine")) } catch (_: DateTimeParseException) { null }
                            if (date != null) draft = draft.withText("data_consegna_prevista", date.plusDays(days).toString())
                        }
                    }
                    listOf("oggetto" to "Oggetto", "data_ordine" to "Data ordine (AAAA-MM-GG)",
                        "data_consegna_prevista" to "Consegna prevista (AAAA-MM-GG)", "note_interne" to "Note interne").forEach { (field, label) ->
                        OutlinedTextField(draft.text(field), { draft = draft.withText(field, it) }, label = { Text(label) }, enabled = !busy, modifier = Modifier.fillMaxWidth())
                    }
                    OrderChoice("Stato", draft.text("stato"), warehouseOrderStates.map { it to orderStateName(it) }, !busy) { draft = draft.withText("stato", it) }
                    Text("Destinazioni di consegna", fontWeight = FontWeight.Bold)
                    draft.woRows("destinazioni").forEachIndexed { index, destination ->
                        listOf("nome" to "Nome destinazione", "indirizzo" to "Indirizzo destinazione").forEach { (field, label) ->
                            OutlinedTextField(destination.text(field), { value ->
                                draft = JsonObject(draft + ("destinazioni" to JsonArray(draft.woRows("destinazioni").mapIndexed { n, current ->
                                    if (n == index) current.withText(field, value) else current
                                })))
                            }, label = { Text(label) }, enabled = !busy, modifier = Modifier.fillMaxWidth())
                        }
                        TextButton(onClick = {
                            draft = JsonObject(draft + ("destinazioni" to JsonArray(draft.woRows("destinazioni").filterIndexed { n, _ -> n != index })))
                            rows = rows.map { if (it.text("destinazione_id") == destination.text("id")) it.withText("destinazione_id", "") else it }
                        }, enabled = !busy) { Text("Rimuovi destinazione") }
                    }
                    OutlinedButton(onClick = {
                        draft = JsonObject(draft + ("destinazioni" to JsonArray(draft.woRows("destinazioni") +
                            woObject("id" to UUID.randomUUID().toString(), "nome" to "", "indirizzo" to ""))))
                    }, enabled = !busy) { Text("Aggiungi destinazione") }
                    rows.forEachIndexed { index, row ->
                        HorizontalDivider()
                        Text("${row.text("codice")} - ${row.text("descrizione")}", fontWeight = FontWeight.Bold)
                        listOf("descrizione" to "Descrizione", "quantita_ordinata" to "Quantita ordinata", "prezzo_acquisto" to "Prezzo acquisto", "um" to "Unita di misura").forEach { (field, label) ->
                            OutlinedTextField(row.text(field), { value ->
                                rows = rows.mapIndexed { n, current -> if (n == index) current.withText(field, value.replace(',', '.')) else current }
                            }, label = { Text(label) }, enabled = !busy, modifier = Modifier.fillMaxWidth())
                        }
                        if (draft.woRows("destinazioni").isNotEmpty()) OrderChoice("Destinazione", row.text("destinazione_id"),
                            listOf("" to "Non assegnato") + draft.woRows("destinazioni").map { it.text("id") to it.text("nome") }, !busy) { value ->
                            rows = rows.mapIndexed { n, current -> if (n == index) current.withText("destinazione_id", value) else current }
                        }
                        Text("Gia ricevuti: ${row.text("quantita_ricevuta").ifBlank { "0" }}")
                        TextButton(onClick = { rows = rows.filterIndexed { n, _ -> n != index } },
                            enabled = !busy && row.woNumber("quantita_ricevuta") == 0.0) { Text("Rimuovi articolo") }
                    }
                    OutlinedButton(onClick = { productSearch = ""; picker = true }, enabled = !busy && draft.text("fornitore_id").isNotBlank()) { Text("Aggiungi prodotto") }
                    Text("Totale: ${woMoney(rows.sumOf { it.woNumber("quantita_ordinata") * it.woNumber("prezzo_acquisto") })}")
                    Button(onClick = {
                        error = warehouseOrderValidation(draft, rows)
                        if (error == null) run("orders-save", buildJsonObject {
                            if (draft.text("id").isNotBlank()) {
                                put("id", draft.text("id")); put("expectedUpdatedAt", draft.text("updated_at"))
                            }
                            put("operationId", saveOperationId); put("record", draft)
                            put("items", JsonArray(rows.map { row -> buildJsonObject {
                                row.forEach { (key, value) -> put(key, value) }
                                put("quantita_ordinata", row.woNumber("quantita_ordinata").toInt())
                                put("prezzo_acquisto", row.woNumber("prezzo_acquisto"))
                            } }))
                        }) { mode = "" }
                    }, enabled = !busy) { Text("Salva ordine") }
                }
                "receive" -> {
                    Text("Quantita cumulative: il magazzino riceve solo le nuove unita. Le righe gia ricevute non possono essere diminuite.")
                    WarehouseScanner(::acceptScan, { error = it }, enabled = !busy)
                    OutlinedTextField(scan, { scan = it }, label = { Text("Barcode, QR o codice articolo") }, enabled = !busy, modifier = Modifier.fillMaxWidth())
                    OutlinedButton(onClick = { acceptScan(scan) }, enabled = !busy && scan.isNotBlank()) { Text("Acquisisci codice") }
                    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                        listOf("Tutti", "Da ricevere", "Parziali", "Ricevuti").forEach { value -> FilterChip(receiptFilter == value, { receiptFilter = value }, label = { Text(value) }) }
                    }
                    detailRows.filter { row ->
                        val qty = receipt[row.text("id")]?.toDoubleOrNull() ?: 0.0
                        when (receiptFilter) { "Da ricevere" -> qty == 0.0; "Parziali" -> qty > 0 && qty < row.woNumber("quantita_ordinata")
                            "Ricevuti" -> qty >= row.woNumber("quantita_ordinata"); else -> true }
                    }.forEach { row ->
                        val id = row.text("id")
                        HorizontalDivider()
                        Text("${row.text("codice")} - ${row.text("descrizione")}", fontWeight = FontWeight.Bold)
                        Text("Ordinati ${row.text("quantita_ordinata")} - Gia ricevuti ${row.text("quantita_ricevuta")}")
                        if (row.text("prodotto_id").isBlank()) Text("Articolo non collegato al catalogo: la ricezione non modifica la giacenza fisica.", color = AdminColors.Warning)
                        OutlinedTextField(receipt[id].orEmpty(), { receipt = receipt + (id to it) }, label = { Text("Totale ricevuto") }, enabled = !busy, modifier = Modifier.fillMaxWidth())
                        val product = products.find { it.text("id") == row.text("prodotto_id") }
                        if (product?.woFlag("ha_seriale") == true || row.woStrings("seriali").isNotEmpty()) {
                            OutlinedTextField(serials[id].orEmpty(), { serials = serials + (id to it) }, label = { Text("Seriali (uno per riga)") }, enabled = !busy, modifier = Modifier.fillMaxWidth())
                            WarehouseScanner({ value ->
                                val current = serials[id].orEmpty().lines().map { it.trim() }.filter { it.isNotBlank() }
                                if (value.trim() in current) error = "Seriale gia acquisito."
                                else serials = serials + (id to (current + value.trim()).joinToString("\n"))
                            }, { error = it }, enabled = !busy)
                        }
                        TextButton(onClick = { receipt = receipt + (id to row.woNumber("quantita_ordinata").toInt().toString()) }, enabled = !busy) { Text("Ricevi tutto") }
                    }
                    Button(onClick = {
                        val invalid = detailRows.any { row ->
                            val qty = receipt[row.text("id")]?.toIntOrNull()
                            qty == null || qty.toDouble() < row.woNumber("quantita_ricevuta") || qty.toDouble() > row.woNumber("quantita_ordinata")
                        }
                        if (invalid) error = "Quantita cumulative intere, non inferiori al ricevuto e non superiori all'ordinato."
                        else mutation("orders-receive", buildJsonObject {
                            put("items", JsonArray(detailRows.map { row -> buildJsonObject {
                                put("id", row.text("id")); put("quantity", receipt.getValue(row.text("id")).toInt())
                                put("serials", JsonArray(serials[row.text("id")].orEmpty().lines().map { it.trim() }.filter { it.isNotEmpty() }.map(::JsonPrimitive)))
                            } }))
                        })
                    }, enabled = !busy) { Text("Conferma ricezione") }
                }
                "email" -> {
                    Text("L'ordine verra inviato al fornitore con prodotti e destinazioni, senza i prezzi di acquisto.")
                    OutlinedTextField(recipient, { recipient = it }, label = { Text("Destinatari (separati da virgola)") }, enabled = !busy, modifier = Modifier.fillMaxWidth())
                    OutlinedTextField(cc, { cc = it }, label = { Text("CC (separati da virgola)") }, enabled = !busy, modifier = Modifier.fillMaxWidth())
                    Text("In caso di errore o interruzione verifica l'effettiva ricezione prima di richiedere un nuovo invio.")
                    Button(onClick = {
                        run("orders-email", buildJsonObject {
                            put("id", record.text("id")); put("requestId", requestId); put("expectedUpdatedAt", record.text("updated_at"))
                            put("recipients", JsonArray(recipient.split(',', ';').map { it.trim() }.filter { it.isNotBlank() }.map(::JsonPrimitive)))
                            put("cc", JsonArray(cc.split(',', ';').map { it.trim() }.filter { it.isNotBlank() }.map(::JsonPrimitive)))
                        }) { mode = "" }
                    }, enabled = !busy) { Text("Conferma invio email") }
                }
                "delete" -> {
                    Text("Eliminare definitivamente ${record.text("numero")}? Le richieste e gli ordini interni collegati torneranno aperti.")
                    Text("Lo storno sottrae le quantita ricevute e registra i movimenti. Senza storno la giacenza resta invariata.")
                    Row {
                        Checkbox(reverse, { reverse = it }, enabled = !busy)
                        Text("Storna la merce ricevuta dal magazzino")
                    }
                    Button(onClick = { mutation("orders-delete", buildJsonObject { put("reverseStock", reverse) }) }, enabled = !busy) { Text("Elimina definitivamente") }
                }
                "substitute" -> {
                    Text("Scegli un altro prodotto dello stesso fornitore. Prezzo e totale saranno ricalcolati.")
                    OrderProductPicker(products, offers, record.text("fornitore_id"), productSearch, { productSearch = it }, busy) { product, offer ->
                        mutation("orders-substitute", woObject("itemId" to substituteId, "productId" to product.text("id")))
                    }
                }
            }
        }
    }
    if (picker) AdminFormDialog("Aggiungi prodotto", "Catalogo del fornitore selezionato", busy, { picker = false }) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OrderProductPicker(products, offers, draft.text("fornitore_id"), productSearch, { productSearch = it }, busy) { product, offer ->
                if (rows.any { it.text("prodotto_id") == product.text("id") }) {
                    error = "Prodotto gia presente nell'ordine."
                    picker = false
                } else {
                    rows = rows + woObject("prodotto_id" to product.text("id"), "codice" to offer?.text("codice_fornitore").orEmpty().ifBlank { product.text("codice") },
                        "descrizione" to product.text("descrizione").ifBlank { product.text("nome") },
                        "um" to product.text("um").ifBlank { product.text("unita_misura").ifBlank { "pz" } },
                        "quantita_ordinata" to "1", "prezzo_acquisto" to (offer?.text("prezzo_acquisto")?.ifBlank { null } ?: product.text("prezzo_acquisto").ifBlank { "0" }))
                    picker = false
                }
            }
        }
    }
}

@Composable
private fun OrderChoice(label: String, selected: String, options: List<Pair<String, String>>, enabled: Boolean, change: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { expanded = true }, enabled = enabled, modifier = Modifier.fillMaxWidth()) {
            Text("$label: ${options.find { it.first == selected }?.second ?: "Seleziona"}")
        }
        DropdownMenu(expanded, { expanded = false }) {
            options.forEach { (id, name) -> DropdownMenuItem(text = { Text(name) }, onClick = { expanded = false; change(id) }) }
        }
    }
}

@Composable
private fun OrderProductPicker(products: List<JsonObject>, offers: List<JsonObject>, supplier: String, search: String,
    searchChanged: (String) -> Unit, busy: Boolean, select: (JsonObject, JsonObject?) -> Unit) {
    OutlinedTextField(search, searchChanged, label = { Text("Cerca prodotto o codice fornitore") }, modifier = Modifier.fillMaxWidth())
    val selected = products.filter { product ->
        val offer = offers.find { it.text("component_id") == product.text("id") && it.text("fornitore_id") == supplier }
        (offer != null || product.text("fornitore_id") == supplier) &&
            product.text("stato").ifBlank { "attivo" } == "attivo" &&
            listOf(product.text("nome"), product.text("codice"), offer?.text("codice_fornitore").orEmpty()).any { it.contains(search, true) }
    }
    if (selected.isEmpty()) Text("Nessun prodotto associato al fornitore.")
    selected.forEach { product ->
        val offer = offers.find { it.text("component_id") == product.text("id") && it.text("fornitore_id") == supplier }
        OutlinedButton(onClick = { select(product, offer) }, enabled = !busy, modifier = Modifier.fillMaxWidth()) {
            Text("${product.text("codice")} - ${product.text("nome")}\n${woMoney(offer?.woNumber("prezzo_acquisto") ?: product.woNumber("prezzo_acquisto"))}")
        }
    }
}
