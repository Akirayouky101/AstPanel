package it.zgimpianti.amministratori

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

@Composable
internal fun TaskCreateDialog(data: JsonObject, busy: Boolean, serverError: String?, pending: String,
                              setPending: (String) -> Unit, close: () -> Unit,
                              mutate: (String, JsonObject, () -> Unit) -> Unit) {
    var title by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    var category by rememberSaveable { mutableStateOf("") }
    var priority by rememberSaveable { mutableStateOf("media") }
    var client by rememberSaveable { mutableStateOf("") }
    var clientSearch by rememberSaveable { mutableStateOf("") }
    var productSearch by rememberSaveable { mutableStateOf("") }
    var start by rememberSaveable { mutableStateOf(LocalDate.now(ZoneId.of("Europe/Rome")).toString()) }
    var end by rememberSaveable { mutableStateOf(LocalDate.now(ZoneId.of("Europe/Rome")).toString()) }
    var weekends by rememberSaveable { mutableStateOf(true) }
    var days by remember { mutableStateOf(warehouseKitTaskDays(start, end, weekends)) }
    var employees by remember { mutableStateOf(emptySet<String>()) }
    var selectedQuotes by remember { mutableStateOf(emptySet<String>()) }
    var parent by remember { mutableStateOf("") }
    val quantities = remember { mutableStateMapOf<String, String>() }
    var error by remember { mutableStateOf<String?>(null) }
    var abandon by remember { mutableStateOf(false) }
    val clients = data.wkRows("clients")
    val products = data.wkRows("products")
    val people = data.wkRows("users").filter { it.text("ruolo").lowercase() in
        setOf("dipendente", "tecnico", "titolare", "segreteria", "esterno") }
    val locked = pending.isNotBlank()
    fun regenerate(from: String = start, to: String = end, include: Boolean = weekends) {
        days = warehouseKitTaskDays(from, to, include, days)
    }
    fun send(fields: JsonObject) {
        mutate("tasks-create", fields) { setPending(""); close() }
    }
    AdminFormDialog("Nuova lavorazione", "Cliente, giornate, assegnatari e materiali", busy, close) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (locked) {
                Text("Esito non confermato. Ripeti la stessa richiesta: non crea duplicati. Se l'app viene chiusa o la sessione termina, verifica l'elenco prima di creare di nuovo.", color = MaterialTheme.colorScheme.error)
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                Button(onClick = { send(Json.parseToJsonElement(pending).jsonObject) }, enabled = !busy) { Text("Riprova salvataggio") }
                TextButton(onClick = close, enabled = !busy) { Text("Chiudi e verifica elenco") }
                TextButton(onClick = { abandon = true }, enabled = !busy) { Text("Abbandona richiesta") }
            } else {
                OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth(), label = { Text("Titolo *") }, enabled = !busy)
                OutlinedTextField(description, { description = it }, Modifier.fillMaxWidth(), label = { Text("Descrizione") }, enabled = !busy)
                OutlinedTextField(category, { category = it }, Modifier.fillMaxWidth(), label = { Text("Categoria") }, enabled = !busy)
                ChoiceField("Priorita", priority, listOf("bassa", "media", "alta"), !busy) { priority = it }
                Text("Cliente: ${clients.firstOrNull { it.text("id") == client }?.let { taskClientName(buildJsonObject { put("clients", it) }) }.orEmpty().ifBlank { "non selezionato" }}", fontWeight = FontWeight.Bold)
                OutlinedTextField(clientSearch, { clientSearch = it }, Modifier.fillMaxWidth(), label = { Text("Cerca cliente") }, enabled = !busy)
                if (clientSearch.isNotBlank()) clients.filter {
                    "${it.text("ragione_sociale")} ${it.text("nome")} ${it.text("cognome")}".contains(clientSearch.trim(), true)
                }.take(20).forEach { row ->
                    val name = taskClientName(buildJsonObject { put("clients", row) })
                    Text(name, Modifier.fillMaxWidth().clickable(enabled = !busy) {
                        client = row.text("id"); clientSearch = ""; selectedQuotes = emptySet(); parent = ""
                    }.padding(8.dp))
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(start, { start = it; regenerate(from = it) }, Modifier.weight(1f), label = { Text("Inizio AAAA-MM-GG") }, enabled = !busy)
                    OutlinedTextField(end, { end = it; regenerate(to = it) }, Modifier.weight(1f), label = { Text("Fine AAAA-MM-GG") }, enabled = !busy)
                }
                Row(Modifier.clickable(enabled = !busy) { weekends = !weekends; regenerate(include = weekends) }) {
                    Checkbox(weekends, null); Text("Includi sabato e domenica")
                }
                Text("Giornate (${days.size}) · Ore stimate ${warehouseKitTaskHours(days)}", fontWeight = FontWeight.Bold)
                days.forEach { day ->
                    fun update(next: WarehouseKitTaskDay) { days = days.map { if (it.date == day.date) next else it } }
                    Text(day.date)
                    Row {
                        Checkbox(day.fullDay, { update(day.copy(fullDay = it)) }, enabled = !busy)
                        Text("Giornata intera (08:00–17:00, pausa 60 min)")
                        TextButton(onClick = { days = days - day }, enabled = !busy && days.size > 1) { Text("Rimuovi") }
                    }
                    if (!day.fullDay) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(day.start, { update(day.copy(start = it)) }, Modifier.weight(1f), label = { Text("Ora inizio") }, enabled = !busy)
                        OutlinedTextField(day.end, { update(day.copy(end = it)) }, Modifier.weight(1f), label = { Text("Ora fine") }, enabled = !busy)
                    }
                    warehouseKitDayError(day)?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                }
                Text("Assegnatari *", fontWeight = FontWeight.Bold)
                people.forEach { person ->
                    val id = person.text("id")
                    Row(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                        employees = if (id in employees) employees - id else employees + id
                    }) {
                        Checkbox(id in employees, null)
                        Text("${person.text("nome")} ${person.text("cognome")} (${person.text("stato")})")
                    }
                }
                if (client.isNotBlank()) {
                    val quotes = data.wkRows("quotes").filter { it.text("cliente_id") == client }
                    if (quotes.isNotEmpty()) {
                        Text("Preventivi del cliente", fontWeight = FontWeight.Bold)
                        quotes.forEach { quote ->
                            val id = quote.text("id")
                            Row(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                                selectedQuotes = if (id in selectedQuotes) selectedQuotes - id else selectedQuotes + id
                            }) {
                                Checkbox(id in selectedQuotes, null)
                                Text("${quote.text("numero")} · ${quote.text("oggetto")} (${quote.text("stato")})")
                            }
                        }
                    }
                    val parents = data.wkRows("tasks").filter { it.text("client_id") == client &&
                        it.text("parent_task_id").isBlank() && it.text("stato") !in listOf("completato", "annullato") }
                    if (parents.isNotEmpty()) {
                        Text("Lavorazione madre", fontWeight = FontWeight.Bold)
                        Row(Modifier.fillMaxWidth().clickable(enabled = !busy) { parent = "" }) {
                            RadioButton(parent.isBlank(), null); Text("Nessuna")
                        }
                        parents.forEach { task ->
                            Row(Modifier.fillMaxWidth().clickable(enabled = !busy) { parent = task.text("id") }) {
                                RadioButton(parent == task.text("id"), null)
                                Text(task.text("titolo"))
                            }
                        }
                    }
                }
                Text("Materiali (quantita intera)", fontWeight = FontWeight.Bold)
                OutlinedTextField(productSearch, { productSearch = it }, Modifier.fillMaxWidth(), label = { Text("Cerca materiale") }, enabled = !busy)
                if (productSearch.isNotBlank()) products.filter {
                    "${it.text("nome")} ${it.text("codice")}".contains(productSearch.trim(), true)
                }.take(20).forEach { product ->
                    Text("${product.text("nome")} · ${product.text("codice")}", Modifier.fillMaxWidth().clickable(enabled = !busy) {
                        quantities.putIfAbsent(product.text("id"), "1"); productSearch = ""
                    }.padding(8.dp))
                }
                quantities.toMap().forEach { (id, value) ->
                    val product = products.firstOrNull { it.text("id") == id }
                    Row {
                        OutlinedTextField(value, { quantities[id] = it }, Modifier.weight(1f),
                            label = { Text("${product?.text("nome").orEmpty()} · ${product?.text("unita_misura").orEmpty()}") }, enabled = !busy)
                        TextButton(onClick = { quantities.remove(id) }, enabled = !busy) { Text("Rimuovi") }
                    }
                }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                Button(onClick = {
                    error = warehouseKitTaskError(title, client, start, end, days, employees)
                        ?: when {
                            description.length > 10000 -> "Descrizione troppo lunga."
                            category.length > 100 -> "Categoria troppo lunga."
                            quantities.size > 200 -> "Massimo 200 materiali."
                            selectedQuotes.size > 20 -> "Massimo 20 preventivi."
                            quantities.values.any { !it.matches(Regex("^[1-9][0-9]{0,6}$")) } -> "Inserisci quantita intere positive (massimo 9999999)."
                            warehouseKitTaskHours(days) > 999.99 -> "Ore stimate superiori al limite."
                            else -> null
                        }
                    if (error == null) {
                        val payload = warehouseKitTaskPayload(title, description, category, client, priority, start, end, days,
                            people.map { it.text("id") }.filter { it in employees }, selectedQuotes.toList(), parent)
                        val fields = buildJsonObject {
                            put("id", UUID.randomUUID().toString())
                            put("data", JsonObject(payload + ("materiali" to buildJsonArray {
                                quantities.forEach { (id, quantity) -> addJsonObject {
                                    put("component_id", id); put("quantita", quantity.toInt())
                                } }
                            })))
                        }
                        setPending(fields.toString())
                        send(fields)
                    }
                }, enabled = !busy) { Text("Crea lavorazione") }
                TextButton(onClick = close, enabled = !busy) { Text("Annulla") }
            }
            if (abandon) AlertDialog(
                onDismissRequest = { abandon = false },
                title = { Text("Abbandonare la richiesta?") },
                text = { Text("Se la lavorazione e stata creata ma la risposta e andata persa, una nuova richiesta puo crearne un duplicato. Verifica prima l'elenco.") },
                confirmButton = { TextButton(onClick = { setPending(""); abandon = false }, enabled = !busy) { Text("Abbandona") } },
                dismissButton = { TextButton(onClick = { abandon = false }) { Text("Continua") } }
            )
        }
    }
}
