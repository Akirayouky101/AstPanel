package it.zgimpianti.amministratori

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import kotlinx.serialization.json.*

@Composable
internal fun WarehouseProductsScreen(
    data: JsonObject,
    busy: Boolean,
    run: (String, JsonObject, (JsonObject) -> Unit) -> Unit
) {
    val products = remember(data) { data.wpRows("products").map(::WarehouseProduct) }
    val suppliers = remember(data) { data.wpRows("suppliers") }
    var query by remember { mutableStateOf("") }
    var status by remember { mutableStateOf("") }
    var category by remember { mutableStateOf("") }
    var supplier by remember { mutableStateOf("") }
    var grouped by remember { mutableStateOf(false) }
    var collapsedGroups by remember { mutableStateOf(emptySet<String>()) }
    var groupQueries by remember { mutableStateOf(emptyMap<String, String>()) }
    var selected by remember { mutableStateOf<WarehouseProduct?>(null) }
    var dialog by remember { mutableStateOf("") }
    var history by remember { mutableStateOf(emptyList<JsonObject>()) }
    var reservations by remember { mutableStateOf(emptyList<JsonObject>()) }
    var scanned by remember { mutableStateOf(emptyList<WarehouseProduct>()) }
    var scanForCart by remember { mutableStateOf(false) }
    var unknownBarcode by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var cart by remember { mutableStateOf(emptyList<WarehouseProductCartLine>()) }
    var labels by remember { mutableStateOf(emptySet<String>()) }
    var labelMode by remember { mutableStateOf(false) }
    val filtered = remember(products, query, status, category, supplier) { wpFilter(products, query, status, category, supplier) }
    val stats = remember(products) { wpStats(products) }
    val supplierName: (String) -> String = { id -> suppliers.find { it.wpText("id") == id }?.wpText("ragione_sociale") ?: "Senza fornitore" }
    val scan: (String, Boolean) -> Unit = { value, bulk ->
        val matches = products.filter { it.matchesBarcode(value) }
        error = null
        unknownBarcode = ""
        when {
            matches.isEmpty() -> { unknownBarcode = value; error = "Barcode $value non trovato. È possibile creare un nuovo prodotto." }
            matches.size == 1 -> if (bulk) cart = wpAddToCart(cart, matches.single()) else selected = matches.single()
            else -> { scanned = matches; scanForCart = bulk }
        }
    }

    Column(Modifier.fillMaxSize().background(AdminColors.Canvas).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        AdminHeading("Prodotti", "Magazzino · giacenze, fornitori, movimenti ed etichette")
        Text("${stats.total} prodotti · ${stats.available} disponibili · ${stats.low} sotto scorta · ${stats.exhausted} esauriti · ${stats.reserved} impegnati",
            color = AdminColors.Muted, style = MaterialTheme.typography.bodySmall)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(enabled = !busy, onClick = { selected = null; unknownBarcode = ""; dialog = "new" }) { Text("Nuovo prodotto") }
            OutlinedButton(enabled = !busy, onClick = { dialog = "bulk" }) { Text("Carico multiplo (${cart.sumOf { it.quantity }})") }
            OutlinedButton(enabled = !busy, onClick = { dialog = "suppliers" }) { Text("Loghi fornitori") }
            OutlinedButton(enabled = !busy, onClick = { labelMode = !labelMode }) { Text(if (labelMode) "Fine selezione" else "Etichette") }
            if (labelMode) OutlinedButton(enabled = labels.isNotEmpty() && !busy, onClick = { dialog = "labels" }) { Text("Stampa (${labels.size})") }
            OutlinedButton(enabled = !busy, onClick = { run("products-load", buildJsonObject {}) {} }) { Text("Aggiorna") }
        }
        OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), label = { Text("Nome, codice, barcode, descrizione") }, singleLine = true)
        WarehouseScanner(onScan = { scan(it, false) }, onError = { error = it }, enabled = !busy)
        if (error != null) {
            Text(error.orEmpty(), color = AdminColors.Error)
            if (unknownBarcode.isNotEmpty()) TextButton(enabled = !busy, onClick = { selected = null; dialog = "new"; error = null }) { Text("Crea da barcode scansionato") }
        }
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            WarehouseProductChoice("Giacenza", status, listOf("" to "Tutte", "disponibili" to "Disponibili", "bassa" to "Sotto scorta",
                "esauriti" to "Esauriti", "impegnati" to "Impegnati")) { status = it }
            WarehouseProductChoice("Categoria", category, listOf("" to "Tutte") + products.map { it.category }.distinct().sorted().map { it to it }) { category = it }
            WarehouseProductChoice("Fornitore", supplier, listOf("" to "Tutti") + suppliers.map { it.wpText("id") to it.wpText("ragione_sociale") }) { supplier = it }
            FilterChip(selected = grouped, onClick = { grouped = !grouped }, label = { Text("Raggruppa per fornitore") })
            if (labelMode) TextButton(onClick = { labels = labels + filtered.map { it.id } }) { Text("Seleziona filtrati") }
            if (labelMode) TextButton(onClick = { labels = emptySet() }) { Text("Deseleziona tutti") }
        }
        Text("${filtered.size} risultati", style = MaterialTheme.typography.labelMedium, color = AdminColors.Muted)
        LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(bottom = 24.dp)) {
            if (filtered.isEmpty()) item { Text("Nessun prodotto corrisponde ai filtri.") }
            val groups = if (grouped) wpSupplierGroups(filtered).toSortedMap(compareBy<String> { supplierName(it) }.thenBy { it }) else mapOf("" to filtered)
            groups.forEach { (id, rows) ->
                if (grouped) item(key = "supplier-$id") {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(Modifier.fillMaxWidth().clickable { collapsedGroups = if (id in collapsedGroups) collapsedGroups - id else collapsedGroups + id },
                            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            val logo = suppliers.find { it.wpText("id") == id }?.wpText("logo_url").orEmpty()
                            if (logo.isNotBlank()) AsyncImage(logo, "Logo ${supplierName(id)}", Modifier.size(40.dp))
                            Text("${if (id in collapsedGroups) "▸" else "▾"} ${supplierName(id)} · ${rows.size} prodotti", fontWeight = FontWeight.Bold, color = AdminColors.Primary)
                        }
                        if (id !in collapsedGroups) OutlinedTextField(groupQueries[id].orEmpty(),
                            { groupQueries = groupQueries + (id to it) }, Modifier.fillMaxWidth(), label = { Text("Cerca in ${supplierName(id)}") })
                    }
                }
                val visibleRows = if (grouped && id in collapsedGroups) emptyList() else rows.filter {
                    val search = if (grouped) groupQueries[id].orEmpty() else ""
                    search.isBlank() || "${it.name} ${it.code} ${it.supplierLinks.find { link -> link.wpText("fornitore_id") == id }?.wpText("codice_fornitore")}".contains(search, true)
                }
                items(visibleRows, key = { "$id-${it.id}" }) { product ->
                    Card(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                        if (labelMode) labels = if (product.id in labels) labels - product.id else labels + product.id
                        else selected = product
                    }, colors = CardDefaults.cardColors(containerColor = Color.White)) {
                        Row(Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            if (labelMode) Checkbox(product.id in labels, onCheckedChange = { checked -> labels = if (checked) labels + product.id else labels - product.id })
                            if (product.raw.wpText("foto_url").isNotEmpty()) AsyncImage(product.raw.wpText("foto_url"), "Foto ${product.name}", Modifier.size(60.dp))
                            Column(Modifier.weight(1f)) {
                                Text(product.name, fontWeight = FontWeight.Bold)
                                val link = if (grouped) product.supplierLinks.find { it.wpText("fornitore_id") == id } else null
                                Text("${link?.wpText("codice_fornitore")?.ifBlank { product.code } ?: product.code} · ${product.category}", color = AdminColors.Muted)
                                Text("Fisica ${wpQuantity(product.physical)} · Impegnata ${wpQuantity(product.reserved)} · Libera ${wpQuantity(product.free)} ${product.unit}",
                                    style = MaterialTheme.typography.bodySmall, color = if (product.status == "esauriti") AdminColors.Error else AdminColors.Ink)
                                Text("Min. ${wpQuantity(product.minimum)} · € ${link?.wpText("prezzo_acquisto") ?: product.raw.wpText("prezzo_acquisto")}", style = MaterialTheme.typography.bodySmall)
                            }
                        }
                    }
                }
            }
        }
    }

    val product = selected
    if (product != null && dialog.isEmpty()) AdminFormDialog(product.name, product.code.ifBlank { product.category }, busy, { selected = null }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (product.raw.wpText("foto_url").isNotEmpty()) AsyncImage(product.raw.wpText("foto_url"), "Foto prodotto", Modifier.fillMaxWidth().height(160.dp))
            Text(product.raw.wpText("descrizione"))
            Text("Fisica: ${wpQuantity(product.physical)} ${product.unit}\nImpegnata: ${wpQuantity(product.reserved)}\nLibera: ${wpQuantity(product.free)}\nScorta minima: ${wpQuantity(product.minimum)}")
            Text("Seriale richiesto: ${if (product.raw.wpText("ha_seriale") == "true") "Sì" else "No"}")
            Text("Barcode: ${product.barcode}\nSecondari: ${product.aliases.joinToString(", ").ifBlank { "Nessuno" }}")
            product.supplierLinks.forEach { link ->
                Text("${if (link.wpText("principale") == "true") "★ " else ""}${supplierName(link.wpText("fornitore_id"))}\n€ ${link.wpText("prezzo_acquisto")} · Codice ${link.wpText("codice_fornitore")}")
            }
            if (product.supplierLinks.isEmpty()) Text("Nessun fornitore associato · € ${product.raw.wpText("prezzo_acquisto")}")
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(enabled = !busy, onClick = { dialog = "carico" }) { Text("Carico") }
                OutlinedButton(enabled = !busy, onClick = { dialog = "scarico" }) { Text("Scarico") }
                OutlinedButton(enabled = !busy, onClick = { dialog = "edit" }) { Text("Modifica") }
            }
            if (product.category == "Vestiario") OutlinedButton(enabled = !busy, onClick = { dialog = "size" }) { Text("Aggiungi taglia") }
            OutlinedButton(enabled = !busy, onClick = {
                run("products-history", buildJsonObject { put("id", product.id) }) { history = it.wpRows("movements"); dialog = "history" }
            }) { Text("Storico, filtri e grafico") }
            OutlinedButton(enabled = !busy, onClick = {
                run("products-reservations", buildJsonObject { put("id", product.id) }) { reservations = it.wpRows("reservations"); dialog = "reservations" }
            }) { Text("Impegni attivi") }
            OutlinedButton(enabled = !busy, onClick = { labels = setOf(product.id); dialog = "labels" }) { Text("Barcode, QR ed etichette") }
            TextButton(enabled = !busy, onClick = { dialog = "delete" }) { Text("Elimina prodotto", color = AdminColors.Error) }
        }
    }
    if (dialog in listOf("new", "edit", "size")) key(dialog, product?.id) {
        WarehouseProductForm(product, suppliers, dialog, unknownBarcode, busy, { dialog = "" }, run) {
            dialog = ""; selected = null; unknownBarcode = ""
        }
    }
    if (product != null && dialog in listOf("carico", "scarico")) {
        WarehouseProductMovement(product, dialog, busy, { dialog = "" }, run) { selected = null; dialog = "" }
    }
    if (product != null && dialog == "delete" && !LocalWarehouseChecking.current) AlertDialog(onDismissRequest = { if (!busy) dialog = "" },
        title = { Text("Eliminare ${product.name}?") }, text = { Text("Archivia il prodotto conservando lo storico. Gli impegni attivi devono essere liberati prima.") },
        confirmButton = { TextButton(enabled = !busy, onClick = {
            run("products-delete", buildJsonObject { put("id", product.id); put("expected", product.expected) }) { selected = null; dialog = "" }
        }) { Text("Elimina") } }, dismissButton = { TextButton(enabled = !busy, onClick = { dialog = "" }) { Text("Annulla") } })
    if (product != null && dialog == "history") WarehouseProductHistory(product, history, busy) { dialog = "" }
    if (product != null && dialog == "reservations") AdminFormDialog("Impegni attivi", product.name, busy, { dialog = "" }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (reservations.isEmpty()) Text("Nessun impegno attivo.")
            reservations.forEach { row ->
                val quote = row["preventivi"] as? JsonObject
                val task = row["tasks"] as? JsonObject
                val kit = row["kits"] as? JsonObject
                Text("${row.wpText("tipo_impegno")} · ${row.wpText("quantita_impegnata")} ${product.unit}", fontWeight = FontWeight.Bold)
                Text(listOfNotNull(quote?.let { "Preventivo ${it.wpText("numero")} · ${it.wpText("cliente_nome")}" },
                    task?.let { "Lavorazione ${it.wpText("titolo")}" }, kit?.let { "Kit ${it.wpText("codice_kit")}" }).joinToString("\n"))
                Text("${wpDate(row.wpText("created_at"))}\n${row.wpText("note")}")
                HorizontalDivider()
            }
        }
    }
    if (dialog == "bulk") WarehouseProductBulk(products, cart, busy, error, unknownBarcode, { cart = it }, { scan(it, true) }, { error = it },
        { selected = null; dialog = "new"; error = null }, { dialog = "" }, run) {
        cart = emptyList(); dialog = ""
    }
    if (dialog == "labels") WarehouseProductLabels(products.filter { it.id in labels }, busy) { dialog = "" }
    if (dialog == "suppliers") WarehouseProductSuppliers(suppliers, busy, { dialog = "" }, run)
    if (scanned.isNotEmpty()) AdminFormDialog("Scegli taglia / prodotto", "Il barcode appartiene a più varianti", busy, { scanned = emptyList() }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp)) {
            scanned.forEach { match -> TextButton(enabled = !busy, onClick = {
                if (scanForCart) cart = wpAddToCart(cart, match) else selected = match
                scanned = emptyList()
            }) { Text("${match.name} · libera ${wpQuantity(match.free)} ${match.unit}") } }
        }
    }
}

@Composable
internal fun WarehouseProductChoice(label: String, value: String, choices: List<Pair<String, String>>, onChange: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { open = true }) { Text("$label: ${choices.find { it.first == value }?.second ?: value}") }
        DropdownMenu(open, { open = false }, Modifier.heightIn(max = 320.dp)) {
            choices.forEach { (id, name) -> DropdownMenuItem(text = { Text(name) }, onClick = { onChange(id); open = false }) }
        }
    }
}

@Composable
private fun WarehouseProductMovement(product: WarehouseProduct, type: String, busy: Boolean, dismiss: () -> Unit,
    run: (String, JsonObject, (JsonObject) -> Unit) -> Unit, done: () -> Unit) {
    var quantity by remember { mutableStateOf("1") }
    var reason by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    AdminFormDialog(if (type == "carico") "Carico" else "Scarico", product.name, busy, dismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Giacenza fisica: ${wpQuantity(product.physical)} ${product.unit}. Le quantità fisiche devono essere intere.")
            OutlinedTextField(quantity, { quantity = it }, label = { Text("Quantità") }, enabled = !busy)
            OutlinedTextField(reason, { reason = it }, label = { Text("Causale") }, enabled = !busy)
            if (type == "scarico" && (wpInteger(quantity, true)?.toDouble() ?: 0.0) > product.free)
                Text("Attenzione: lo scarico supera la giacenza libera e può rendere negativa la disponibilità.", color = AdminColors.Error)
            error?.let { Text(it, color = AdminColors.Error) }
            Button(enabled = !busy, onClick = {
                val amount = wpInteger(quantity, true)
                if (amount == null) error = "Inserire una quantità intera maggiore di zero."
                else run("products-move", buildJsonObject {
                    put("id", product.id); put("expected", product.expected); put("type", type); put("quantity", amount); put("reason", reason)
                }) { done() }
            }) { Text("Registra movimento") }
        }
    }
}

@Composable
private fun WarehouseProductBulk(products: List<WarehouseProduct>, cart: List<WarehouseProductCartLine>, busy: Boolean, externalError: String?, unknownBarcode: String,
    change: (List<WarehouseProductCartLine>) -> Unit, scan: (String) -> Unit, error: (String) -> Unit, create: () -> Unit, dismiss: () -> Unit,
    run: (String, JsonObject, (JsonObject) -> Unit) -> Unit, done: () -> Unit) {
    var query by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var reason by remember { mutableStateOf("Carico Multiplo") }
    var confirm by remember { mutableStateOf(false) }
    AdminFormDialog("Carico multiplo", "${cart.size} prodotti · ${cart.sumOf { it.quantity }} unità", busy, dismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            WarehouseScanner(onScan = scan, onError = error, enabled = !busy)
            externalError?.let { Text(it, color = AdminColors.Error) }
            if (unknownBarcode.isNotBlank()) TextButton(enabled = !busy, onClick = create) { Text("Crea prodotto da barcode sconosciuto") }
            OutlinedTextField(code, { code = it }, label = { Text("Barcode manuale") }, enabled = !busy)
            TextButton(enabled = !busy && code.isNotBlank(), onClick = { scan(code); code = "" }) { Text("Aggiungi barcode") }
            OutlinedTextField(query, { query = it }, label = { Text("Cerca e aggiungi prodotto") }, enabled = !busy)
            if (query.isNotBlank()) wpFilter(products, query, "", "", "").forEach { product ->
                TextButton(enabled = !busy, onClick = { change(wpAddToCart(cart, product)); query = "" }) { Text(product.name) }
            }
            cart.forEach { line ->
                Text(line.product.name, fontWeight = FontWeight.Bold)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(enabled = !busy && line.quantity > 1, onClick = { change(cart.map { if (it.product.id == line.product.id) it.copy(quantity = it.quantity - 1) else it }) }) { Text("−") }
                    OutlinedTextField(line.quantity.toString(), { value ->
                        value.toIntOrNull()?.takeIf { it in 1..99999999 }?.let { amount -> change(cart.map { if (it.product.id == line.product.id) it.copy(quantity = amount) else it }) }
                    }, Modifier.width(110.dp), enabled = !busy, label = { Text("Quantità") })
                    OutlinedButton(enabled = !busy, onClick = { change(wpAddToCart(cart, line.product)) }) { Text("+") }
                    TextButton(enabled = !busy, onClick = { change(cart.filterNot { it.product.id == line.product.id }) }) { Text("Rimuovi") }
                }
            }
            OutlinedTextField(reason, { reason = it }, label = { Text("Causale per tutte le righe") }, enabled = !busy)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(enabled = !busy && cart.isNotEmpty(), onClick = { change(emptyList()) }) { Text("Svuota") }
                Button(enabled = !busy && cart.isNotEmpty(), onClick = { confirm = true }) { Text("Carica tutto") }
            }
        }
    }
    if (confirm && !LocalWarehouseChecking.current) AlertDialog(onDismissRequest = { if (!busy) confirm = false }, title = { Text("Confermare il carico?") },
        text = { Text("${cart.size} prodotti, ${cart.sumOf { it.quantity }} unità. L'operazione è atomica: nessun carico parziale.") },
        confirmButton = { TextButton(enabled = !busy, onClick = {
            run("products-bulk-load", buildJsonObject {
                put("items", JsonArray(cart.map { line -> buildJsonObject {
                    put("id", line.product.id); put("quantity", line.quantity); put("reason", reason); put("expected", line.product.expected)
                } }))
            }) { confirm = false; done() }
        }) { Text("Conferma carico") } }, dismissButton = { TextButton(enabled = !busy, onClick = { confirm = false }) { Text("Annulla") } })
}

@Composable
private fun WarehouseProductHistory(product: WarehouseProduct, rows: List<JsonObject>, busy: Boolean, dismiss: () -> Unit) {
    var type by remember { mutableStateOf("") }
    var query by remember { mutableStateOf("") }
    var from by remember { mutableStateOf("") }
    var until by remember { mutableStateOf("") }
    var chart by remember { mutableStateOf(true) }
    val context = LocalContext.current
    val filtered = rows.filter { wpMovementMatches(it, type, query, from, until) }
    val balances = wpChartBalances(rows, product.physical)
    AdminFormDialog("Storico e andamento giacenza", product.name, busy, dismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            WarehouseProductChoice("Tipo", type, listOf("" to "Tutti") + rows.map { it.wpText("tipo_movimento") }.distinct().map { it to it }) { type = it }
            OutlinedTextField(query, { query = it }, label = { Text("Cerca causale, operatore o riferimento") })
            OutlinedTextField(from, { from = it }, label = { Text("Dal (AAAA-MM-GG)") })
            OutlinedTextField(until, { until = it }, label = { Text("Al (AAAA-MM-GG)") })
            Text("${filtered.size} movimenti · saldo quantità ${wpQuantity(filtered.sumOf { it.wpNumber("quantita") })} ${product.unit}")
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = { chart = !chart }) { Text(if (chart) "Nascondi grafico" else "Mostra grafico") }
                TextButton(enabled = filtered.isNotEmpty(), onClick = { warehousePrint(context, "Storico ${product.name}",
                    filtered.map { "${wpDate(it.wpText("data_movimento"))} · ${it.wpText("tipo_movimento")} · ${it.wpText("quantita")} · ${it.wpText("causale")}" }) }) { Text("Stampa storico") }
            }
            if (chart && balances.isNotEmpty()) {
                Text("Andamento completo · ${wpDate(rows.first().wpText("data_movimento"))} — ${wpDate(rows.last().wpText("data_movimento"))}")
                val low = minOf(0.0, balances.min())
                val high = maxOf(1.0, balances.max())
                val color = AdminColors.Primary
                Canvas(Modifier.fillMaxWidth().height(180.dp)) {
                    val range = (high - low).coerceAtLeast(1.0)
                    val points = balances.mapIndexed { index, value -> Offset(
                        if (balances.size == 1) size.width / 2 else size.width * index / (balances.size - 1),
                        (size.height * (1 - (value - low) / range)).toFloat().coerceIn(2f, size.height - 2f)) }
                    val baseline = (size.height * (1 - (0 - low) / range)).toFloat()
                    drawLine(Color.LightGray, Offset(0f, baseline), Offset(size.width, baseline))
                    points.zipWithNext().forEach { (a, b) -> drawLine(color, a, b, strokeWidth = 3f) }
                    points.forEach { drawCircle(color, 3f, it) }
                }
                Text("Scala ${wpQuantity(low)} — ${wpQuantity(high)} ${product.unit}", style = MaterialTheme.typography.labelSmall)
            }
            if (rows.isEmpty()) Text("Nessun movimento registrato.")
            filtered.asReversed().forEach { row ->
                Text("${wpDate(row.wpText("data_movimento"))} · ${row.wpText("tipo_movimento")} · ${row.wpText("quantita")} ${product.unit}", fontWeight = FontWeight.Bold)
                Text("Da ${row.wpText("giacenza_prima")} a ${row.wpText("giacenza_dopo")}\n${row.wpText("causale")}")
                Text(row.wpText("created_by_name").ifBlank { "Operatore non disponibile" }, style = MaterialTheme.typography.bodySmall)
                val extras = row.entries.filter { (key, value) ->
                    (key.contains("operatore") || key.contains("utente") || key.contains("ordine") || key.contains("kit") || key.contains("lavorazione")) && value != JsonNull
                }
                if (extras.isNotEmpty()) Text(extras.joinToString("\n") { "${it.key}: ${(it.value as? JsonPrimitive)?.contentOrNull ?: it.value}" }, style = MaterialTheme.typography.bodySmall)
                HorizontalDivider()
            }
        }
    }
}
