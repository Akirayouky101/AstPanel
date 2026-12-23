package it.zgimpianti.amministratori

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.serialization.json.*
import java.util.UUID

private class WkConfirm(val title: String, val message: String, val button: String, val action: () -> Unit)

private fun wkId() = UUID.randomUUID().toString()

@Composable
internal fun WarehouseKitsScreen(data: JsonObject, busy: Boolean, run: (String, JsonObject, (JsonObject) -> Unit) -> Unit,
                                 onScheduleTask: (String) -> Unit, initialTaskKitId: String? = null,
                                 initialTaskDate: String = "", onTaskExit: () -> Unit = {},
                                 onTaskCreated: () -> Unit = {}, serverError: String? = null) {
    val context = LocalContext.current
    val kits = remember(data) { warehouseKitParse(data) }
    val products = remember(data) { warehouseKitProducts(data) }
    val clients = remember(data) { data.wkRows("clients") }
    val employees = remember(data) { data.wkRows("employees") }
    val suppliers = remember(data) { data.wkRows("suppliers") }
    val categories = remember(data) { data.wkStrings("categories") }
    val stats = remember(kits) { warehouseKitStats(kits) }

    var query by remember { mutableStateOf("") }
    var stateFilter by remember { mutableStateOf("attivi") }
    var recipientFilter by remember { mutableStateOf("") }
    var selectedId by remember { mutableStateOf<String?>(null) }
    var mode by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var info by remember { mutableStateOf<String?>(null) }
    var confirm by remember { mutableStateOf<WkConfirm?>(null) }
    var requestId by remember { mutableStateOf(wkId()) }
    val kit = kits.firstOrNull { it.id == selectedId }

    // Bozze locali (solo remember: eliminate con la composizione alla revoca dell'accesso).
    var draft by remember { mutableStateOf(buildJsonObject {}) }
    var recipientSearch by remember { mutableStateOf("") }
    var batch by remember { mutableStateOf(listOf<WarehouseKitBatchLine>()) }
    var batchSerialText by remember { mutableStateOf(mapOf<String, String>()) }
    var notFound by remember { mutableStateOf(listOf<String>()) }
    var serialFor by remember { mutableStateOf<WarehouseKitProduct?>(null) }
    var productSearch by remember { mutableStateOf("") }
    var productDraft by remember { mutableStateOf(buildJsonObject {}) }
    var productReturn by remember { mutableStateOf("add") }
    var lineId by remember { mutableStateOf("") }
    var lineQuantity by remember { mutableStateOf("") }
    var lineSerials by remember { mutableStateOf("") }
    var picked by remember { mutableStateOf(mapOf<String, Int>()) }
    var pickedSerials by remember { mutableStateOf(setOf<String>()) }
    var pickingKit by remember { mutableStateOf("") }
    var kitCodeInput by remember { mutableStateOf("") }
    var deliveryCodeInput by remember { mutableStateOf("") }
    var deliveredBy by remember { mutableStateOf("") }
    var deliveryNote by remember { mutableStateOf("") }
    var orderList by remember { mutableStateOf(listOf<JsonObject>()) }
    var orderSearch by remember { mutableStateOf("") }
    var orderDetail by remember { mutableStateOf<JsonObject?>(null) }
    var orderGroup by remember { mutableStateOf(-1) }
    var orderVerified by remember { mutableStateOf(mapOf<String, Int>()) }
    var extra by remember { mutableStateOf<JsonObject?>(null) }
    var taskOptions by remember { mutableStateOf(buildJsonObject {}) }
    var taskTitle by remember { mutableStateOf("") }
    var taskDescription by remember { mutableStateOf("") }
    var taskCategory by remember { mutableStateOf("") }
    var taskClient by remember { mutableStateOf("") }
    var taskClientSearch by remember { mutableStateOf("") }
    var taskPriority by remember { mutableStateOf("media") }
    var taskStart by remember { mutableStateOf("") }
    var taskEnd by remember { mutableStateOf("") }
    var taskWeekends by remember { mutableStateOf(false) }
    var taskDays by remember { mutableStateOf(listOf<WarehouseKitTaskDay>()) }
    var taskEmployees by remember { mutableStateOf(setOf<String>()) }
    var taskQuotes by remember { mutableStateOf(setOf<String>()) }
    var taskAdvanced by remember { mutableStateOf(false) }

    fun close() { mode = ""; error = null; info = null }
    fun open(next: String) { error = null; info = null; mode = next }

    fun mutate(action: String, target: WarehouseKit?, next: String = "detail", done: (JsonObject) -> Unit = {}, build: JsonObjectBuilder.() -> Unit) {
        error = null
        val payload = buildJsonObject {
            put("requestId", requestId)
            if (target != null) { put("kit_id", target.id); put("expected_updated_at", target.updatedAt) }
            build()
        }
        run(action, payload) { result ->
            requestId = wkId()
            done(result)
            mode = next
        }
    }

    fun withAvailability(target: WarehouseKit, items: List<Pair<String, Int>>?, title: String, proceed: (Boolean) -> Unit) {
        error = null
        run("kits-availability", buildJsonObject {
            put("kit_id", target.id)
            if (items != null) put("items", warehouseKitItemsPayload(items))
        }) { result ->
            val shortages = result.wkRows("shortages")
            if (shortages.isEmpty()) proceed(false)
            else confirm = WkConfirm(title, "Disponibilita insufficiente:\n" + shortages.joinToString("\n") {
                "- ${it.text("nome")}: mancano ${it.wkInt("mancante")} (liberi ${it.wkInt("disponibile")})"
            } + "\n\nProcedendo i mancanti vengono registrati sul kit e aggiunti a un ordine fornitore 'da ordinare'.",
                "Procedi con mancanti") { proceed(true) }
        }
    }

    fun addedInfo(result: JsonObject) = buildString {
        val orders = result.wkStrings("supplier_orders").size
        val missingSupplier = result.wkStrings("without_supplier")
        val sent = result.wkStrings("sent_orders")
        append("${result.wkInt("lines")} prodotti aggiunti.")
        if (orders > 0) append(" Ordini fornitore 'da ordinare' aggiornati: $orders.")
        if (sent.isNotEmpty()) append(" Ordini gia inviati al fornitore non modificati: ${sent.joinToString()}.")
        if (missingSupplier.isNotEmpty()) append(" Senza fornitore: ${missingSupplier.joinToString()}.")
        if (result.flag("returned_to_preparation")) append(" Il kit e tornato in preparazione.")
    }

    fun submitItems(target: WarehouseKit, items: List<Pair<String, Int>>, serials: Map<String, List<String>>, source: String, after: () -> Unit) {
        if (items.isEmpty()) { error = "Nessun prodotto da aggiungere."; return }
        withAvailability(target, items, "Aggiungere comunque?") { allow ->
            mutate("kits-add-items", target, done = { result -> after(); info = addedInfo(result) }) {
                put("items", warehouseKitItemsPayload(items, serials))
                put("allow_shortage", allow)
                put("source", source)
            }
        }
    }

    /** Righe da ordine interno: la RPC rilegge le righe sotto lock e rifiuta quantita frazionarie prima di scrivere. */
    fun submitOrder(target: WarehouseKit, orderId: String, lines: List<JsonObject>, verified: Map<String, Int>?, after: () -> Unit) {
        val selected = warehouseKitOrderLines(lines, verified)
        if (selected.isEmpty()) { error = "Nessun prodotto da aggiungere."; return }
        withAvailability(target, warehouseKitOrderItems(lines, verified), "Aggiungere comunque?") { allow ->
            mutate("kits-add-items", target, done = { result -> after(); info = addedInfo(result) }) {
                put("order_id", orderId)
                put("order_lines", warehouseKitOrderLinesPayload(selected))
                put("allow_shortage", allow)
            }
        }
    }

    fun loadTaskOptions(target: WarehouseKit, clientId: String) {
        run("kits-task-options", buildJsonObject { put("kit_id", target.id); if (clientId.isNotBlank()) put("cliente_id", clientId) }) {
            taskOptions = it
            taskClient = it.text("cliente_id")
            taskQuotes = emptySet(); taskAdvanced = false
            if (mode != "task") open("task")
        }
    }

    fun acceptAddScan(raw: String) {
        val code = raw.trim()
        if (code.isEmpty()) return
        val pendingSerial = serialFor
        if (pendingSerial != null) {
            val result = warehouseKitBatchAdd(batch, pendingSerial, code)
            batch = result.value; info = if (result.error) null else result.message; error = if (result.error) result.message else null
            if (!result.error) batchSerialText = batchSerialText + (pendingSerial.id to batch.first { it.productId == pendingSerial.id }.serials.joinToString("\n"))
            serialFor = null
            return
        }
        val product = warehouseKitFindProduct(products, code)
        when {
            product == null -> {
                if (notFound.none { it.equals(code, true) }) notFound = notFound + code
                error = "Codice $code non trovato: crearlo come prodotto non disponibile."
            }
            product.serial -> { serialFor = product; info = "${product.name}: scansionare o digitare il seriale."; error = null }
            else -> {
                val result = warehouseKitBatchAdd(batch, product)
                batch = result.value; info = result.message; error = null
            }
        }
    }

    fun startPicking(target: WarehouseKit) {
        if (pickingKit != target.id) { picked = emptyMap(); pickedSerials = emptySet(); pickingKit = target.id }
        open("picking")
    }

    fun startProduct(barcode: String, back: String) {
        productDraft = buildJsonObject {
            put("barcode", barcode); put("nome", ""); put("categoria", categories.firstOrNull().orEmpty())
            put("fornitore_id", ""); put("quantita", "1"); put("seriali", ""); put("ha_seriale", false)
        }
        productReturn = back
        open("product")
    }

    LaunchedEffect(initialTaskKitId) {
        if (initialTaskKitId != null) {
            val target = kits.firstOrNull { it.id == initialTaskKitId }
            if (target == null) {
                error = "Kit non disponibile: torna al calendario e riprova."
                mode = "kit-unavailable"
            } else {
                selectedId = target.id
                taskTitle = target.name
                taskDescription = ""; taskCategory = ""; taskPriority = "media"; taskClientSearch = ""
                taskStart = initialTaskDate; taskEnd = initialTaskDate; taskWeekends = false
                taskDays = warehouseKitTaskDays(initialTaskDate, initialTaskDate, includeWeekends = true)
                taskEmployees = emptySet()
                open("task")
                loadTaskOptions(target, target.raw.text("cliente_id"))
            }
        }
    }

    if (initialTaskKitId == null) LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        item { AdminHeading("Kit", "Preparazione, impegni, picking e consegna con verifica QR") }
        item {
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                WkStat("Totale", stats.total, "attivi") { stateFilter = it }
                WkStat("Preparazione", stats.preparation, "preparazione") { stateFilter = it }
                WkStat("In consegna", stats.ready, "pronto") { stateFilter = it }
                WkStat("Consegnati", stats.delivered, "consegnato") { stateFilter = it }
                WkStat("Annullati", stats.canceled, "annullato") { stateFilter = it }
                WkStat("Eliminati", stats.deleted, "eliminato") { stateFilter = it }
            }
            if (stats.withMissing > 0) Text("Kit con componenti mancanti: ${stats.withMissing}", color = AdminColors.Warning, fontWeight = FontWeight.Bold)
        }
        item {
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = {
                    draft = buildJsonObject { put("destinatario_tipo", "dipendente") }; recipientSearch = ""; selectedId = null; open("edit")
                }, enabled = !busy) { Text("Nuovo kit") }
                OutlinedButton(onClick = { kitCodeInput = ""; deliveryCodeInput = ""; selectedId = null; open("verify") }, enabled = !busy) { Text("Verifica QR") }
                OutlinedButton(onClick = { run("kits-load", buildJsonObject {}) {} }, enabled = !busy) { Text("Aggiorna") }
            }
        }
        item {
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), label = { Text("Cerca codice, nome, destinatario, componente, seriale") }, singleLine = true)
            WarehouseScanner({ value ->
                val found = warehouseKitByCode(kits, value)
                if (found != null) { selectedId = found.id; open("detail") } else query = value.trim()
            }, { error = it }, enabled = !busy)
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                listOf("attivi" to "Attivi", "tutti" to "Tutti", "preparazione" to "Preparazione", "pronto" to "In consegna",
                    "consegnato" to "Consegnati", "eliminato" to "Eliminati").forEach { (value, label) ->
                    FilterChip(stateFilter == value, { stateFilter = value }, { Text(label) })
                }
            }
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                listOf("" to "Tutti i destinatari", "cliente" to "Clienti", "dipendente" to "Dipendenti", "altro" to "Altro").forEach { (value, label) ->
                    FilterChip(recipientFilter == value, { recipientFilter = value }, { Text(label) })
                }
            }
        }
        if (mode == "" && error != null) item { AdminFeedback(error.orEmpty()) }
        val visible = warehouseKitFilter(kits, query, stateFilter, recipientFilter)
        if (visible.isEmpty()) item { Text("Nessun kit trovato.", color = AdminColors.Muted) }
        items(visible, key = { it.id }) { row ->
            Card(Modifier.fillMaxWidth().clickable(enabled = !busy) { selectedId = row.id; open("detail") },
                colors = CardDefaults.cardColors(containerColor = androidx.compose.ui.graphics.Color.White), border = BorderStroke(1.dp, AdminColors.Line)) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(row.code, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                        WkBadge(warehouseKitStateName(row.state), row.state)
                    }
                    Text(row.name, fontWeight = FontWeight.SemiBold)
                    Text("${warehouseKitRecipientName(row.recipientType)}: ${row.recipient.ifBlank { "-" }}", color = AdminColors.Muted)
                    Text("${row.lines.size} componenti - ${row.totalQuantity} pezzi" + if (row.totalMissing > 0) " - mancanti ${row.totalMissing}" else "",
                        color = if (row.totalMissing > 0) AdminColors.Warning else AdminColors.Muted, fontSize = 13.sp)
                    Text("Creato ${row.raw.text("created_at").take(10)} ${row.raw.text("creato_da_nome")}".trim(), color = AdminColors.Muted, fontSize = 12.sp)
                }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }

    val pending = confirm
    if (pending != null) {
        AdminFormDialog(pending.title, kit?.code ?: "Kit", busy, { confirm = null }) {
            WkBody {
                Text(pending.message)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { confirm = null }, enabled = !busy) { Text("Annulla") }
                    Button(onClick = { confirm = null; pending.action() }, enabled = !busy) { Text(pending.button) }
                }
            }
        }
        return
    }

    when (mode) {
        "kit-unavailable" -> AdminFormDialog("Kit non disponibile", "Calendario", busy, onTaskExit) {
            WkBody(error) { TextButton(onClick = onTaskExit) { Text("Chiudi") } }
        }
        "edit" -> {
            val existing = kit
            AdminFormDialog(if (existing == null) "Nuovo kit" else "Modifica kit", existing?.code ?: "Dati e destinatario", busy, ::close) {
                WkBody(error, info) {
                    OutlinedTextField(draft.text("nome_kit"), { draft = draft.withText("nome_kit", it) }, Modifier.fillMaxWidth(), label = { Text("Nome kit *") })
                    OutlinedTextField(draft.text("descrizione"), { draft = draft.withText("descrizione", it) }, Modifier.fillMaxWidth(), label = { Text("Descrizione") }, minLines = 2)
                    Text("Destinatario", fontWeight = FontWeight.Bold)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        listOf("cliente", "dipendente", "altro").forEach { type ->
                            FilterChip(draft.text("destinatario_tipo") == type, { draft = draft.withText("destinatario_tipo", type); recipientSearch = "" },
                                { Text(warehouseKitRecipientName(type)) })
                        }
                    }
                    when (draft.text("destinatario_tipo")) {
                        "altro" -> OutlinedTextField(draft.text("destinatario_altro"), { draft = draft.withText("destinatario_altro", it) },
                            Modifier.fillMaxWidth(), label = { Text("Destinatario *") })
                        else -> {
                            val client = draft.text("destinatario_tipo") == "cliente"
                            val key = if (client) "cliente_id" else "dipendente_id"
                            val options = if (client) clients else employees
                            val label: (JsonObject) -> String = { row -> if (client) row.text("nome_visualizzato") else
                                row.text("nome_completo").ifBlank { row.text("email") } }
                            val chosen = options.firstOrNull { it.text("id") == draft.text(key) }
                            Text(if (chosen == null) "Nessuna selezione" else "Selezionato: ${label(chosen)}",
                                color = if (chosen == null) AdminColors.Warning else AdminColors.Success)
                            OutlinedTextField(recipientSearch, { recipientSearch = it }, Modifier.fillMaxWidth(),
                                label = { Text(if (client) "Cerca cliente" else "Cerca dipendente") }, singleLine = true)
                            options.filter { recipientSearch.isBlank() || label(it).contains(recipientSearch.trim(), true) ||
                                it.text("email").contains(recipientSearch.trim(), true) }.take(30).forEach { row ->
                                Text(label(row) + if (row.text("email").isNotBlank()) " - ${row.text("email")}" else "",
                                    Modifier.fillMaxWidth().clickable { draft = draft.withText(key, row.text("id")) }.padding(vertical = 6.dp),
                                    fontWeight = if (row.text("id") == draft.text(key)) FontWeight.Bold else FontWeight.Normal)
                            }
                        }
                    }
                    Button(onClick = {
                        val validation = warehouseKitFormError(draft)
                        if (validation != null) { error = validation; return@Button }
                        mutate("kits-save", existing, done = { result -> selectedId = result.text("kit_id").takeIf { it.isNotBlank() } ?: selectedId
                            info = if (existing == null) "Kit ${result.text("codice_kit")} creato." else "Kit aggiornato." }) {
                            listOf("nome_kit", "descrizione", "destinatario_tipo").forEach { put(it, draft.text(it)) }
                            when (draft.text("destinatario_tipo")) {
                                "cliente" -> put("cliente_id", draft.text("cliente_id"))
                                "dipendente" -> put("dipendente_id", draft.text("dipendente_id"))
                                else -> put("destinatario_altro", draft.text("destinatario_altro"))
                            }
                        }
                    }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { Text("Salva") }
                }
            }
        }
        "detail" -> if (kit != null) {
            AdminFormDialog("${kit.code} - ${warehouseKitStateName(kit.state)}", kit.name, busy, ::close) {
                WkBody(error, info) {
                    warehouseKitHeaderLines(kit).drop(1).forEach { Text(it, color = AdminColors.Muted) }
                    if (kit.raw.text("descrizione").isNotBlank()) Text(kit.raw.text("descrizione"))
                    if (kit.state == "consegnato") {
                        Text("Consegnato il ${kit.raw.text("consegnato_a").take(16).replace('T', ' ')} da ${kit.raw.text("consegnato_da_nome_completo")}", fontWeight = FontWeight.Bold)
                        if (kit.raw.text("note_consegna").isNotBlank()) Text("Note: ${kit.raw.text("note_consegna")}")
                        if (kit.raw.text("consegna_latitudine").isNotBlank()) Text("Posizione: ${kit.raw.text("consegna_latitudine")}, ${kit.raw.text("consegna_longitudine")}", color = AdminColors.Muted)
                    }
                    if (kit.state == "eliminato") Text("Eliminato il ${kit.raw.text("deleted_at").take(16).replace('T', ' ')}", color = AdminColors.Error)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.weight(1f)) {
                            Box(Modifier.size(120.dp)) { WarehouseCodeImage(kit.qrKit, true) }; Text("QR kit", fontSize = 12.sp)
                        }
                        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.weight(1f)) {
                            Box(Modifier.size(120.dp)) { WarehouseCodeImage(kit.qrDelivery, true) }; Text("QR consegna ${kit.deliveryCode}", fontSize = 12.sp)
                        }
                    }
                    HorizontalDivider()
                    Text("Componenti (${kit.lines.size})", fontWeight = FontWeight.Bold)
                    if (kit.lines.isEmpty()) Text("Nessun componente.", color = AdminColors.Muted)
                    kit.lines.forEach { line ->
                        val product = products.firstOrNull { it.id == line.productId }
                        Column(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                            Text("${line.quantity} x ${line.name}", fontWeight = FontWeight.SemiBold)
                            Text(listOf(line.code, line.barcode).filter { it.isNotBlank() }.joinToString(" - ") +
                                (product?.let { " - giacenza ${it.stock}, liberi ${it.free}" } ?: ""), color = AdminColors.Muted, fontSize = 12.sp)
                            if (line.missing > 0) Text("Mancanti: ${line.missing}", color = AdminColors.Warning, fontWeight = FontWeight.Bold)
                            if (line.productId.isBlank()) Text("Prodotto non piu in catalogo", color = AdminColors.Error)
                            if (line.serials.isNotEmpty()) Text("S/N: ${line.serials.joinToString()}", fontSize = 12.sp)
                            if (kit.editable) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                TextButton(onClick = { lineId = line.id; lineQuantity = line.quantity.toString(); lineSerials = line.serials.joinToString("\n"); open("item") },
                                    enabled = !busy && line.productId.isNotBlank()) { Text("Quantita/seriali") }
                                TextButton(onClick = {
                                    confirm = WkConfirm("Rimuovere componente?", "${line.quantity} x ${line.name} verra tolto dal kit e l'impegno liberato.", "Rimuovi") {
                                        mutate("kits-remove-item", kit, done = { info = "Componente rimosso." }) { put("item_id", line.id) }
                                    }
                                }, enabled = !busy) { Text("Rimuovi", color = AdminColors.Error) }
                            }
                        }
                    }
                    HorizontalDivider()
                    val actions = mutableListOf<Pair<String, () -> Unit>>()
                    fun act(label: String, block: () -> Unit) { actions += label to block }
                    if (kit.editable) {
                        act("Aggiungi prodotti") { open("add") }
                        act("Da ordine interno") {
                            orderDetail = null; orderGroup = -1; orderVerified = emptyMap()
                            run("kits-internal-orders", buildJsonObject {}) { orderList = it.wkRows("orders"); open("orders") }
                        }
                        act("Picking") { startPicking(kit) }
                    }
                    if (kit.state == "pronto") act("Consegna (QR)") {
                        kitCodeInput = ""; deliveryCodeInput = ""; deliveredBy = ""; deliveryNote = ""; open("deliver")
                    }
                    if (kit.state != "eliminato" && kit.state != "consegnato") act("Modifica dati") {
                        draft = buildJsonObject {
                            listOf("nome_kit", "descrizione", "destinatario_tipo", "cliente_id", "dipendente_id", "destinatario_altro").forEach { put(it, kit.raw.text(it)) }
                        }
                        recipientSearch = ""; open("edit")
                    }
                    warehouseKitTransitions(kit.state).forEach { (target, label) ->
                        act(label) {
                            when {
                                target == "pronto" && kit.state == "preparazione" -> { confirm = WkConfirm("Mettere In consegna senza picking?",
                                    "I prodotti saranno scaricati dal magazzino e gli impegni chiusi. Si consiglia prima il picking.", "In consegna") {
                                    mutate("kits-set-state", kit, done = { info = "Kit In consegna." }) { put("stato", "pronto"); put("picking_verified", false) }
                                } }
                                else -> { confirm = WkConfirm("$label?",
                                    "I prodotti saranno reintegrati e nuovamente impegnati per il kit.", label) {
                                    mutate("kits-set-state", kit, done = { info = "Stato aggiornato." }) { put("stato", target) }
                                } }
                            }
                        }
                    }
                    if (kit.state != "eliminato") act("Crea lavorazione") {
                        onScheduleTask(kit.id)
                    }
                    if (kit.totalMissing > 0 || kit.editable) act("Mancanti e ordini") {
                        run("kits-missing", buildJsonObject { put("kit_id", kit.id) }) { extra = it; open("missing") }
                    }
                    act("Storico") { run("kits-history", buildJsonObject { put("kit_id", kit.id) }) { extra = it; open("history") } }
                    act("Stampa picking") { warehousePrint(context, "Picking ${kit.code}", warehouseKitPickingLines(kit), listOf(kit.qrKit to true)) }
                    act("Stampa etichette QR") { warehousePrint(context, "QR ${kit.code}", warehouseKitHeaderLines(kit) +
                        listOf("QR kit: ${kit.qrKit}", "QR consegna: ${kit.qrDelivery}"), listOf(kit.qrKit to true, kit.qrDelivery to true)) }
                    act("Stampa consegna") { warehousePrint(context, "Consegna ${kit.code}", warehouseKitDeliveryLines(kit), listOf(kit.qrDelivery to true)) }
                    if (kit.state in setOf("preparazione", "pronto", "annullato")) act("Elimina") {
                        val explanation = if (kit.state == "pronto")
                            "I prodotti saranno reintegrati in magazzino e il kit rimarra ripristinabile."
                        else "Gli impegni saranno liberati senza modificare la giacenza fisica; il kit rimarra ripristinabile."
                        confirm = WkConfirm("Eliminare il kit?", explanation, "Elimina") {
                            mutate("kits-delete", kit, done = { info = "Kit eliminato." }) {}
                        }
                    }
                    if (kit.state == "eliminato") act("Ripristina") {
                        confirm = WkConfirm("Ripristinare il kit?",
                            "Il kit torna allo stato precedente. Se i prodotti non sono disponibili, il ripristino viene bloccato.", "Ripristina") {
                            mutate("kits-restore", kit, done = { info = "Kit ripristinato: ${warehouseKitStateName(it.text("stato"))}." }) {}
                        }
                    }
                    actions.chunked(2).forEach { pair ->
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            pair.forEach { (label, action) ->
                                OutlinedButton(onClick = action, enabled = !busy, modifier = Modifier.weight(1f)) { Text(label, fontSize = 13.sp) }
                            }
                            if (pair.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }
        "add" -> if (kit != null) {
            AdminFormDialog("Aggiungi prodotti", kit.code, busy, { serialFor = null; open("detail") }) {
                WkBody(error, info) {
                    val waiting = serialFor
                    Text(if (waiting != null) "Seriale per ${waiting.name}" else "Scansiona prodotti (scansioni ripetute = quantita)", fontWeight = FontWeight.Bold)
                    WarehouseScanner(::acceptAddScan, { error = it }, enabled = !busy)
                    var manual by remember { mutableStateOf("") }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        OutlinedTextField(manual, { manual = it }, Modifier.weight(1f), label = { Text(if (waiting != null) "Seriale" else "Codice / barcode") }, singleLine = true)
                        TextButton(onClick = { acceptAddScan(manual); manual = "" }, enabled = manual.isNotBlank()) { Text("OK") }
                    }
                    if (waiting != null) TextButton(onClick = {
                        batch = warehouseKitBatchAdd(batch, waiting).value; serialFor = null; info = "${waiting.name} aggiunto senza seriale."
                    }) { Text("Aggiungi senza seriale") }
                    OutlinedTextField(productSearch, { productSearch = it }, Modifier.fillMaxWidth(), label = { Text("Cerca a magazzino") }, singleLine = true)
                    if (productSearch.isNotBlank()) products.filter { p -> listOf(p.name, p.code, p.barcode, p.category).any { it.contains(productSearch.trim(), true) } }
                        .take(30).forEach { p ->
                            Row(Modifier.fillMaxWidth().clickable { batch = warehouseKitBatchAdd(batch, p).value; info = "${p.name} aggiunto." }.padding(vertical = 6.dp)) {
                                Column(Modifier.weight(1f)) {
                                    Text(p.name, fontWeight = FontWeight.SemiBold)
                                    Text("${p.code} - ${p.category}", fontSize = 12.sp, color = AdminColors.Muted)
                                }
                                Text("liberi ${p.free}", color = if (p.free > 0) AdminColors.Success else AdminColors.Error)
                            }
                        }
                    if (notFound.isNotEmpty()) {
                        Text("Codici non trovati", fontWeight = FontWeight.Bold, color = AdminColors.Warning)
                        notFound.forEach { code ->
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(code, Modifier.weight(1f))
                                TextButton(onClick = { startProduct(code, "add") }, enabled = !busy) { Text("Crea prodotto") }
                                TextButton(onClick = { notFound = notFound - code }) { Text("Ignora") }
                            }
                        }
                    }
                    TextButton(onClick = { startProduct("", "add") }, enabled = !busy) { Text("Crea prodotto non disponibile") }
                    HorizontalDivider()
                    Text("Da aggiungere (${batch.sumOf { it.quantity }} pezzi)", fontWeight = FontWeight.Bold)
                    batch.forEach { line ->
                        val free = products.firstOrNull { it.id == line.productId }?.free ?: 0
                        Column(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(line.name, fontWeight = FontWeight.SemiBold)
                                    Text("liberi $free", fontSize = 12.sp, color = if (free >= line.quantity) AdminColors.Muted else AdminColors.Warning)
                                }
                                TextButton(onClick = {
                                    batch = if (line.quantity <= 1) batch - line else batch.map { if (it.productId == line.productId) it.copy(quantity = it.quantity - 1) else it }
                                }) { Text("-") }
                                Text(line.quantity.toString(), fontWeight = FontWeight.Bold)
                                TextButton(onClick = { batch = batch.map { if (it.productId == line.productId) it.copy(quantity = it.quantity + 1) else it } }) { Text("+") }
                            }
                            if (line.serial || line.serials.isNotEmpty()) OutlinedTextField(batchSerialText[line.productId] ?: line.serials.joinToString("\n"),
                                { value -> batchSerialText = batchSerialText + (line.productId to value) }, Modifier.fillMaxWidth(),
                                label = { Text("Seriali (uno per riga)") }, minLines = 1)
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { batch = emptyList(); batchSerialText = emptyMap(); notFound = emptyList(); serialFor = null }, enabled = !busy) { Text("Svuota") }
                        Button(onClick = {
                            val serials = batch.associate { it.productId to warehouseKitParseSerials(batchSerialText[it.productId] ?: it.serials.joinToString("\n")) }
                            val invalid = batch.firstNotNullOfOrNull { line -> warehouseKitSerialError(serials[line.productId].orEmpty(), line.quantity)?.let { "${line.name}: $it" } }
                            if (invalid != null) { error = invalid; return@Button }
                            submitItems(kit, batch.map { it.productId to it.quantity }, serials, "scansione multipla") {
                                batch = emptyList(); batchSerialText = emptyMap(); notFound = emptyList(); serialFor = null; productSearch = ""
                            }
                        }, enabled = !busy && batch.isNotEmpty(), modifier = Modifier.weight(1f)) { Text("Aggiungi al kit") }
                    }
                }
            }
        }
        "product" -> AdminFormDialog("Prodotto non disponibile", "Creato a giacenza 0" + if (kit != null) " e aggiunto come mancante" else "", busy,
            { open(if (kit != null) productReturn else "") }) {
            WkBody(error, info) {
                listOf("barcode" to "Barcode *", "codice" to "Codice (vuoto = barcode)", "nome" to "Nome *", "descrizione" to "Descrizione").forEach { (key, label) ->
                    OutlinedTextField(productDraft.text(key), { productDraft = productDraft.withText(key, it) }, Modifier.fillMaxWidth(), label = { Text(label) })
                }
                if (productDraft.text("barcode").isBlank()) WarehouseScanner({ productDraft = productDraft.withText("barcode", it.trim()) }, { error = it }, enabled = !busy)
                Text("Categoria *", fontWeight = FontWeight.Bold)
                OutlinedTextField(productDraft.text("categoria"), { productDraft = productDraft.withText("categoria", it) }, Modifier.fillMaxWidth(), singleLine = true)
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    categories.forEach { category -> FilterChip(productDraft.text("categoria") == category, { productDraft = productDraft.withText("categoria", category) }, { Text(category) }) }
                }
                Text("Fornitore (per ordine automatico)", fontWeight = FontWeight.Bold)
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    FilterChip(productDraft.text("fornitore_id").isBlank(), { productDraft = productDraft.withText("fornitore_id", "") }, { Text("Nessuno") })
                    suppliers.forEach { supplier -> FilterChip(productDraft.text("fornitore_id") == supplier.text("id"),
                        { productDraft = productDraft.withText("fornitore_id", supplier.text("id")) }, { Text(supplier.text("ragione_sociale")) }) }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(productDraft.flag("ha_seriale"), { productDraft = JsonObject(productDraft + ("ha_seriale" to JsonPrimitive(it))) })
                    Text("Prodotto con seriale")
                }
                if (kit != null) {
                    OutlinedTextField(productDraft.text("quantita"), { productDraft = productDraft.withText("quantita", it) }, Modifier.fillMaxWidth(), label = { Text("Quantita nel kit") }, singleLine = true)
                    if (productDraft.flag("ha_seriale")) OutlinedTextField(productDraft.text("seriali"), { productDraft = productDraft.withText("seriali", it) },
                        Modifier.fillMaxWidth(), label = { Text("Seriali (uno per riga)") })
                }
                Button(onClick = {
                    val quantity = warehouseKitQuantity(productDraft.text("quantita"))
                    val serials = warehouseKitParseSerials(productDraft.text("seriali"))
                    val validation = when {
                        productDraft.text("barcode").isBlank() -> "Barcode obbligatorio."
                        productDraft.text("nome").isBlank() -> "Nome obbligatorio."
                        productDraft.text("categoria").isBlank() -> "Categoria obbligatoria."
                        kit != null && quantity == null -> "Quantita intera da 1 a 100000."
                        kit != null -> warehouseKitSerialError(serials, quantity ?: 0)
                        else -> null
                    }
                    if (validation != null) { error = validation; return@Button }
                    val barcode = productDraft.text("barcode").trim()
                    mutate("kits-create-product", kit, next = if (kit != null) productReturn else "", done = { result ->
                        notFound = notFound.filterNot { it.equals(barcode, true) }
                        info = "Prodotto ${(result["product"] as? JsonObject)?.text("nome").orEmpty()} creato" + if (kit != null) " e aggiunto come mancante." else "."
                    }) {
                        listOf("barcode", "codice", "nome", "descrizione", "categoria", "fornitore_id").forEach { key ->
                            productDraft.text(key).trim().takeIf { it.isNotEmpty() }?.let { put(key, it) }
                        }
                        put("ha_seriale", productDraft.flag("ha_seriale"))
                        if (kit != null) { put("quantita", quantity ?: 1); putJsonArray("seriali") { serials.forEach { add(it) } } }
                    }
                }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { Text("Crea prodotto") }
            }
        }
        "item" -> {
            val line = kit?.lines?.firstOrNull { it.id == lineId }
            if (kit != null && line != null) AdminFormDialog(line.name, "Quantita e seriali", busy, { open("detail") }) {
                WkBody(error, info) {
                    OutlinedTextField(lineQuantity, { lineQuantity = it }, Modifier.fillMaxWidth(), label = { Text("Quantita (intera)") }, singleLine = true)
                    OutlinedTextField(lineSerials, { lineSerials = it }, Modifier.fillMaxWidth(), label = { Text("Seriali (uno per riga)") }, minLines = 3)
                    WarehouseScanner({ value -> lineSerials = (warehouseKitParseSerials(lineSerials) + value.trim()).joinToString("\n") }, { error = it }, enabled = !busy)
                    Button(onClick = {
                        val quantity = warehouseKitQuantity(lineQuantity)
                        val serials = warehouseKitParseSerials(lineSerials)
                        val validation = if (quantity == null) "Quantita intera da 1 a 100000." else warehouseKitSerialError(serials, quantity)
                        if (validation != null) { error = validation; return@Button }
                        val send = { allow: Boolean ->
                            mutate("kits-update-item", kit, done = { result -> info = "Componente aggiornato." +
                                if (result.flag("returned_to_preparation")) " Il kit e tornato in preparazione." else "" }) {
                                put("item_id", line.id); put("quantita", quantity ?: 1); put("allow_shortage", allow)
                                putJsonArray("seriali") { serials.forEach { add(it) } }
                            }
                        }
                        if ((quantity ?: 0) > line.quantity) withAvailability(kit, listOf(line.productId to (quantity ?: 0) - line.quantity), "Aumentare con mancanti?", send)
                        else send(false)
                    }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { Text("Salva") }
                }
            }
        }
        "picking" -> if (kit != null) {
            AdminFormDialog("Picking ${kit.code}", "Scansiona ogni componente prelevato", busy, { open("detail") }) {
                WkBody(error, info) {
                    val complete = warehouseKitPickingComplete(kit, picked)
                    Text("${kit.lines.sumOf { minOf(picked[it.id] ?: 0, it.quantity) }}/${kit.totalQuantity} pezzi verificati",
                        fontWeight = FontWeight.Bold, color = if (complete) AdminColors.Success else AdminColors.Ink)
                    WarehouseScanner({ value ->
                        val result = warehouseKitPick(kit, products, picked, pickedSerials, value)
                        picked = result.value.first; pickedSerials = result.value.second
                        if (result.error) { error = result.message; info = null } else { info = result.message; error = null }
                    }, { error = it }, enabled = !busy)
                    kit.lines.forEach { line ->
                        val count = picked[line.id] ?: 0
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Checkbox(count >= line.quantity, { checked -> picked = picked + (line.id to if (checked) line.quantity else 0) })
                            Column(Modifier.weight(1f)) {
                                Text(line.name, fontWeight = FontWeight.SemiBold)
                                Text("$count/${line.quantity} ${line.code}", fontSize = 12.sp, color = AdminColors.Muted)
                                line.serials.forEach { serial ->
                                    Text((if (serial.lowercase() in pickedSerials) "[x] " else "[ ] ") + serial, fontSize = 12.sp)
                                }
                            }
                            TextButton(onClick = { picked = picked + (line.id to maxOf(count - 1, 0)) }) { Text("-") }
                            TextButton(onClick = { picked = picked + (line.id to minOf(count + 1, line.quantity)) }) { Text("+") }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { picked = emptyMap(); pickedSerials = emptySet(); info = null; error = null }) { Text("Azzera") }
                        OutlinedButton(onClick = { warehousePrint(context, "Picking ${kit.code}", warehouseKitPickingLines(kit), listOf(kit.qrKit to true)) }) { Text("Stampa") }
                    }
                    if (kit.state == "preparazione") Button(onClick = {
                        mutate("kits-set-state", kit, done = { info = "Picking completato: kit In consegna."; pickingKit = "" }) { put("stato", "pronto"); put("picking_verified", true) }
                    }, enabled = !busy && complete, modifier = Modifier.fillMaxWidth()) { Text("Metti In consegna") }
                    else if (complete) Text("Picking completato.", color = AdminColors.Success, fontWeight = FontWeight.Bold)
                }
            }
        }
        "verify", "deliver" -> {
            val target = kit
            AdminFormDialog(if (mode == "deliver") "Consegna kit" else "Verifica QR", target?.let { "${it.code} - ${it.recipient}" } ?: "Scansiona il QR del kit", busy,
                { open(if (target != null && mode == "deliver") "detail" else "") }) {
                WkBody(error, info) {
                    Text("1. QR kit", fontWeight = FontWeight.Bold)
                    OutlinedTextField(kitCodeInput, { kitCodeInput = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Codice kit") })
                    WarehouseScanner({ value ->
                        kitCodeInput = value.trim()
                        if (mode == "verify") {
                            val found = warehouseKitByCode(kits, value)
                            if (found == null) error = "Nessun kit con questo codice." else { selectedId = found.id; error = null; info = "Kit ${found.code} - ${warehouseKitStateName(found.state)}" }
                        }
                    }, { error = it }, enabled = !busy)
                    Text("2. QR consegna", fontWeight = FontWeight.Bold)
                    OutlinedTextField(deliveryCodeInput, { deliveryCodeInput = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Codice consegna") })
                    WarehouseScanner({ deliveryCodeInput = it.trim() }, { error = it }, enabled = !busy)
                    val verified = target != null && warehouseKitQrVerified(target, kitCodeInput, deliveryCodeInput)
                    if (target != null && kitCodeInput.isNotBlank() && deliveryCodeInput.isNotBlank()) {
                        Text(if (verified) "Verifica superata: i QR corrispondono al kit ${target.code}." else "Verifica non superata: i codici non appartengono allo stesso kit.",
                            color = if (verified) AdminColors.Success else AdminColors.Error, fontWeight = FontWeight.Bold)
                        if (verified) target.lines.forEach { Text("${it.quantity} x ${it.name}", fontSize = 13.sp) }
                    }
                    if (mode == "verify" && verified && target?.state == "pronto") Button(onClick = { deliveredBy = ""; deliveryNote = ""; open("deliver") },
                        modifier = Modifier.fillMaxWidth()) { Text("Procedi alla consegna") }
                    if (mode == "verify" && verified && target != null && target.state != "pronto") Text("Kit nello stato ${warehouseKitStateName(target.state)}: consegna non disponibile.", color = AdminColors.Warning)
                    if (mode == "deliver" && target != null) {
                        OutlinedTextField(deliveredBy, { deliveredBy = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Consegnato da (vuoto = utente corrente)") })
                        OutlinedTextField(deliveryNote, { deliveryNote = it }, Modifier.fillMaxWidth(), label = { Text("Note consegna") })
                        Text("I prodotti sono gia stati scaricati quando il kit e passato In consegna.", color = AdminColors.Muted, fontSize = 12.sp)
                        Button(onClick = {
                            if (!verified) { error = "Scansionare QR kit e QR consegna corretti."; return@Button }
                            mutate("kits-deliver", target, done = { info = "Kit consegnato." }) {
                                put("kit_code", kitCodeInput.trim()); put("delivery_code", deliveryCodeInput.trim())
                                deliveredBy.trim().takeIf { it.isNotEmpty() }?.let { put("consegnato_da_nome", it) }
                                deliveryNote.trim().takeIf { it.isNotEmpty() }?.let { put("note", it) }
                            }
                        }, enabled = !busy && verified && target.state == "pronto", modifier = Modifier.fillMaxWidth()) { Text("Conferma consegna") }
                    }
                }
            }
        }
        "orders" -> if (kit != null) {
            val detail = orderDetail
            AdminFormDialog("Da ordine interno", kit.code, busy, { open("detail") }) {
                WkBody(error, info) {
                    if (detail == null) {
                        OutlinedTextField(orderSearch, { orderSearch = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Cerca ordine o cliente") })
                        orderList.filter { order -> orderSearch.isBlank() || listOf("numero", "codice_ordine", "oggetto", "cliente_nome_cache", "fornitore_nome")
                            .any { order.text(it).contains(orderSearch.trim(), true) } }.take(50).forEach { order ->
                            Column(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                                run("kits-internal-order", buildJsonObject { put("order_id", order.text("id")) }) { orderDetail = it; orderGroup = -1; orderVerified = emptyMap() }
                            }.padding(vertical = 6.dp)) {
                                Text("${order.text("numero").ifBlank { order.text("codice_ordine") }} - ${order.text("oggetto")}", fontWeight = FontWeight.SemiBold)
                                Text("${order.text("data_ordine")} - ${order.text("cliente_nome_cache").ifBlank { "senza cliente" }} - ${order.text("stato")}", fontSize = 12.sp, color = AdminColors.Muted)
                            }
                        }
                    } else {
                        val order = detail["order"] as? JsonObject ?: buildJsonObject {}
                        val groups = detail.wkRows("groups")
                        Text("Ordine ${order.text("numero")} - ${order.text("oggetto")}", fontWeight = FontWeight.Bold)
                        TextButton(onClick = { orderDetail = null }) { Text("Cambia ordine") }
                        if (orderGroup !in groups.indices) {
                            Text("Seleziona il cliente", fontWeight = FontWeight.Bold)
                            groups.forEachIndexed { index, group ->
                                OutlinedButton(onClick = { orderGroup = index; orderVerified = emptyMap() }, modifier = Modifier.fillMaxWidth()) {
                                    Text("${group.text("cliente_nome")} (${group.wkRows("lines").size} righe)")
                                }
                            }
                        } else {
                            val group = groups[orderGroup]
                            val lines = group.wkRows("lines")
                            Text("Cliente: ${group.text("cliente_nome")}", fontWeight = FontWeight.Bold)
                            val verifyCode = { value: String ->
                                if (value.isNotBlank()) {
                                    val result = warehouseKitVerifyOrderLine(lines, orderVerified, products, value)
                                    orderVerified = result.value
                                    if (result.error) { error = result.message; info = null } else { info = result.message; error = null }
                                }
                            }
                            WarehouseScanner({ verifyCode(it) }, { error = it }, enabled = !busy)
                            var manualOrderCode by remember { mutableStateOf("") }
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                OutlinedTextField(manualOrderCode, { manualOrderCode = it }, Modifier.weight(1f), label = { Text("Codice / barcode") }, singleLine = true)
                                TextButton(onClick = { verifyCode(manualOrderCode); manualOrderCode = "" }, enabled = !busy && manualOrderCode.isNotBlank()) { Text("OK") }
                            }
                            lines.forEach { line ->
                                val count = orderVerified[line.text("id")] ?: 0
                                Column(Modifier.padding(vertical = 4.dp)) {
                                    val whole = warehouseKitOrderLineQuantity(line)
                                    Text("${line.text("quantita")} ${line.text("um")} ${line.text("descrizione")}", fontWeight = FontWeight.SemiBold)
                                    Text(when {
                                        line.text("prodotto_id").isBlank() -> "Prodotto non in catalogo: escluso"
                                        whole == null -> "Quantita non intera: correggere l'ordine interno"
                                        else -> "Verificati $count/$whole"
                                    }, color = if (line.text("prodotto_id").isBlank() || whole == null) AdminColors.Error
                                        else if (count >= whole) AdminColors.Success else AdminColors.Muted, fontSize = 12.sp)
                                }
                            }
                            val verifiedItems = warehouseKitOrderItems(lines, orderVerified)
                            val allItems = warehouseKitOrderItems(lines, null)
                            val fractional = warehouseKitOrderFractionalError(lines)
                            val orderId = order.text("id")
                            val reset = { orderDetail = null; orderGroup = -1; orderVerified = emptyMap() }
                            if (fractional != null) AdminFeedback(fractional)
                            Button(onClick = { submitOrder(kit, orderId, lines, orderVerified, reset) },
                                enabled = !busy && verifiedItems.isNotEmpty(), modifier = Modifier.fillMaxWidth()) { Text("Aggiungi solo verificati (${verifiedItems.sumOf { it.second }})") }
                            OutlinedButton(onClick = {
                                if (fractional != null) { error = fractional; return@OutlinedButton }
                                confirm = WkConfirm("Aggiungere tutto senza verifica?", "Verranno aggiunti ${allItems.sumOf { it.second }} pezzi senza scansione.", "Aggiungi tutto") {
                                    submitOrder(kit, orderId, lines, null, reset)
                                }
                            }, enabled = !busy && allItems.isNotEmpty() && fractional == null, modifier = Modifier.fillMaxWidth()) { Text("Aggiungi tutto") }
                        }
                    }
                }
            }
        }
        "task" -> if (kit != null) {
            val options = taskOptions
            val taskEmployeesList = options.wkRows("employees")
            val hours = warehouseKitTaskHours(taskDays)
            fun regenerate(start: String = taskStart, end: String = taskEnd, weekends: Boolean = taskWeekends) {
                taskDays = warehouseKitTaskDays(start, end, weekends, taskDays)
            }
            AdminFormDialog("Nuova lavorazione", "Kit ${kit.code}", busy, { if (initialTaskKitId != null) onTaskExit() else open("detail") }) {
                WkBody(error ?: serverError, info) {
                    OutlinedTextField(taskTitle, { taskTitle = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Titolo lavorazione *") })
                    val selectedClient = clients.firstOrNull { it.text("id") == taskClient }
                    Text("Cliente *: ${selectedClient?.text("nome_visualizzato") ?: "non selezionato"}", fontWeight = FontWeight.SemiBold)
                    OutlinedTextField(taskClientSearch, { taskClientSearch = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Cerca cliente") })
                    if (taskClientSearch.isNotBlank()) clients.filter { it.text("nome_visualizzato").contains(taskClientSearch.trim(), true) }.take(15).forEach { row ->
                        Text(row.text("nome_visualizzato"), Modifier.fillMaxWidth().clickable(enabled = !busy) {
                            taskClientSearch = ""; loadTaskOptions(kit, row.text("id"))
                        }.padding(vertical = 6.dp))
                    }
                    OutlinedTextField(taskStart, {
                        val oldStart = taskStart
                        taskStart = it
                        if (taskEnd == oldStart) taskEnd = it
                        regenerate(start = it, end = taskEnd)
                    }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Data inizio *") })
                    Text("Assegnatari * (${taskEmployees.size})", fontWeight = FontWeight.Bold)
                    taskEmployeesList.forEach { row ->
                        val userId = row.text("id")
                        Row(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                            taskEmployees = if (userId in taskEmployees) taskEmployees - userId else taskEmployees + userId
                        }, verticalAlignment = Alignment.CenterVertically) {
                            Checkbox(userId in taskEmployees, null)
                            Text("${row.text("nome_completo")} (${row.text("ruolo")})")
                            row.text("stato").takeIf { it.isNotBlank() && !it.equals("attivo", true) }?.let {
                                Text(" - $it, nessuna notifica push", fontSize = 12.sp, color = AdminColors.Muted)
                            }
                        }
                    }
                    TextButton(onClick = { taskAdvanced = !taskAdvanced }, enabled = !busy) {
                        Text(if (taskAdvanced) "Nascondi altri dettagli" else "Altri dettagli")
                    }
                    if (taskAdvanced) {
                    val linked = options.wkRows("linked_tasks")
                    if (linked.isNotEmpty()) {
                        Text("Lavorazioni gia collegate al kit", fontWeight = FontWeight.Bold)
                        linked.forEach { Text("${it.text("codice_lavorazione")} - ${it.text("titolo")} (${it.text("stato")})", fontSize = 12.sp, color = AdminColors.Muted) }
                        HorizontalDivider()
                    }
                    Text("Priorita", fontWeight = FontWeight.SemiBold)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        warehouseKitTaskPriorities.forEach { (value, label) ->
                            FilterChip(taskPriority == value, { taskPriority = value }, label = { Text(label) })
                        }
                    }
                    OutlinedTextField(taskEnd, { taskEnd = it; regenerate(end = it) }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Scadenza *") })
                    Row(Modifier.clickable(enabled = !busy) { taskWeekends = !taskWeekends; regenerate(weekends = taskWeekends) },
                        verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(taskWeekends, null)
                        Text("Includi sabato e domenica")
                    }
                    Text("Giornate (${taskDays.size}) - ore stimate $hours", fontWeight = FontWeight.Bold)
                    taskDays.forEach { day ->
                        val update = { next: WarehouseKitTaskDay -> taskDays = taskDays.map { if (it.date == day.date) next else it } }
                        Column(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(day.date, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                                Row(Modifier.clickable(enabled = !busy) { update(day.copy(fullDay = !day.fullDay)) }, verticalAlignment = Alignment.CenterVertically) {
                                    Checkbox(day.fullDay, null)
                                    Text("Giornata intera", fontSize = 12.sp)
                                }
                                TextButton(onClick = { taskDays = taskDays - day }, enabled = taskDays.size > 1) { Text("Rimuovi giorno", color = AdminColors.Error, fontSize = 12.sp) }
                            }
                            if (!day.fullDay) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                OutlinedTextField(day.start, { update(day.copy(start = it)) }, Modifier.weight(1f), singleLine = true, label = { Text("Ora inizio") })
                                OutlinedTextField(day.end, { update(day.copy(end = it)) }, Modifier.weight(1f), singleLine = true, label = { Text("Ora fine") })
                            } else Text("08:00 - 17:00, pausa 60 minuti", fontSize = 12.sp, color = AdminColors.Muted)
                            warehouseKitDayError(day)?.let { Text(it, color = AdminColors.Error, fontSize = 12.sp) }
                        }
                    }
                    OutlinedTextField(taskCategory, { taskCategory = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Categoria") })
                    OutlinedTextField(taskDescription, { taskDescription = it }, Modifier.fillMaxWidth(), minLines = 2, label = { Text("Descrizione") })
                    val quotes = options.wkRows("quotes")
                    if (quotes.isNotEmpty()) {
                        Text("Preventivi del cliente", fontWeight = FontWeight.Bold)
                        quotes.forEach { row ->
                            val quoteId = row.text("id")
                            Row(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                                taskQuotes = if (quoteId in taskQuotes) taskQuotes - quoteId else taskQuotes + quoteId
                            }, verticalAlignment = Alignment.CenterVertically) {
                                Checkbox(quoteId in taskQuotes, null)
                                Text("${row.text("numero")} - ${row.text("oggetto")} (${row.text("stato")})")
                            }
                            }
                        }
                    }
                    Text("I materiali restano impegnati dal kit: la lavorazione e collegata al kit senza duplicare gli impegni.", color = AdminColors.Muted, fontSize = 12.sp)
                    Button(onClick = {
                        val validation = warehouseKitTaskError(taskTitle, taskClient, taskStart, taskEnd, taskDays, taskEmployees)
                        if (validation != null) { error = validation; return@Button }
                        val ordered = taskEmployeesList.map { it.text("id") }.filter { it in taskEmployees }
                        val submit = {
                            mutate("kits-create-task", kit, done = {
                                info = it.text("message").ifBlank { "Lavorazione creata." }
                                if (initialTaskKitId != null) onTaskCreated()
                            }) {
                                warehouseKitTaskPayload(taskTitle, taskDescription, taskCategory, taskClient, taskPriority, taskStart, taskEnd, taskDays,
                                    ordered, taskQuotes.toList(), "").forEach { (key, value) -> put(key, value) }
                            }
                        }
                        if (hours == 0.0) confirm = WkConfirm("Ore stimate a zero", "Nessun orario indicato: creare comunque la lavorazione?", "Crea lavorazione") { submit() }
                        else submit()
                    }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { Text("Crea lavorazione") }
                }
            }
        }
        "missing" -> if (kit != null) {
            val result = extra ?: buildJsonObject {}
            AdminFormDialog("Componenti mancanti", kit.code, busy, { open("detail") }) {
                WkBody(error, info) {
                    val items = result.wkRows("items")
                    if (items.isEmpty()) Text("Nessun componente mancante.", color = AdminColors.Success)
                    items.forEach { Text("${it.wkInt("quantita_mancante")} di ${it.wkInt("quantita")} x ${it.text("prodotto_nome")}", fontWeight = FontWeight.SemiBold) }
                    HorizontalDivider()
                    Text("Ordini fornitore collegati", fontWeight = FontWeight.Bold)
                    val orders = result.wkRows("orders")
                    if (orders.isEmpty()) Text("Nessun ordine collegato.", color = AdminColors.Muted)
                    orders.forEach { order ->
                        Text("${order.text("numero")} - ${order.text("fornitore_nome")} - ${orderStateName(order.text("stato"))}", fontWeight = FontWeight.SemiBold)
                        order.wkRows("lines").forEach { Text("  ${it.text("descrizione")}: ordinati ${it.text("quantita_ordinata")}, ricevuti ${it.text("quantita_ricevuta").ifBlank { "0" }}", fontSize = 12.sp) }
                    }
                }
            }
        }
        "history" -> if (kit != null) {
            val result = extra ?: buildJsonObject {}
            AdminFormDialog("Storico", kit.code, busy, { open("detail") }) {
                WkBody(error, info) {
                    result.wkRows("audit").forEach { row ->
                        Column(Modifier.padding(vertical = 3.dp)) {
                            Text("${wpDate(row.text("created_at"))} - ${row.text("user_name").ifBlank { "Sistema" }}", fontSize = 12.sp, color = AdminColors.Muted)
                            Text(row.text("description").ifBlank { row.text("operation") } +
                                (if (row.text("component_name").isNotBlank()) " - ${row.text("component_name")} ${row.text("quantity")}" else "") +
                                (if (row.text("old_value").isNotBlank()) " (${row.text("old_value")} -> ${row.text("new_value")})" else ""))
                        }
                    }
                    if (result.wkRows("movements").isNotEmpty()) {
                        HorizontalDivider(); Text("Movimenti di magazzino", fontWeight = FontWeight.Bold)
                        result.wkRows("movements").forEach { Text("${wpDate(it.text("data_movimento"))} ${it.text("tipo_movimento")} ${it.text("quantita")} ${it.text("descrizione")}", fontSize = 12.sp) }
                    }
                    if (result.wkRows("commitments").isNotEmpty()) {
                        HorizontalDivider(); Text("Impegni", fontWeight = FontWeight.Bold)
                        result.wkRows("commitments").forEach { row ->
                            val name = products.firstOrNull { it.id == row.text("prodotto_id") }?.name ?: "Prodotto"
                            Text("$name: ${row.text("quantita_impegnata")} - ${row.text("stato")}", fontSize = 12.sp)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun WkBody(error: String? = null, info: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (error != null) AdminFeedback(error)
        if (info != null) AdminFeedback(info, error = false)
        content()
    }
}

@Composable
private fun WkStat(label: String, value: Int, filter: String, onClick: (String) -> Unit) {
    Card(Modifier.clickable { onClick(filter) }, colors = CardDefaults.cardColors(containerColor = AdminColors.PrimarySoft)) {
        Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
            Text(value.toString(), fontWeight = FontWeight.Bold, fontSize = 20.sp, color = AdminColors.Ink)
            Text(label, fontSize = 12.sp, color = AdminColors.Muted)
        }
    }
}

@Composable
private fun WkBadge(label: String, state: String) {
    val color = when (state) {
        "pronto", "consegnato" -> AdminColors.Success
        "annullato", "eliminato" -> AdminColors.Error
        else -> AdminColors.Warning
    }
    Surface(color = color.copy(alpha = 0.12f), shape = MaterialTheme.shapes.small) {
        Text(label, Modifier.padding(horizontal = 8.dp, vertical = 3.dp), color = color, fontSize = 12.sp, fontWeight = FontWeight.Bold)
    }
}
