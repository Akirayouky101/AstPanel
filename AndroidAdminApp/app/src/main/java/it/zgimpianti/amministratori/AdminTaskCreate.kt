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
internal fun TaskReturnDialog(root: JsonObject, previous: JsonObject, users: List<JsonObject>,
                              busy: Boolean, serverError: String?, pending: String,
                              setPending: (String) -> Unit, close: () -> Unit,
                              mutate: (String, JsonObject, () -> Unit) -> Unit,
                              initialDate: String = LocalDate.now(ZoneId.of("Europe/Rome")).toString()) {
    var date by rememberSaveable(previous.text("id")) {
        mutableStateOf(initialDate)
    }
    var start by rememberSaveable(previous.text("id")) { mutableStateOf("") }
    var end by rememberSaveable(previous.text("id")) { mutableStateOf("") }
    var note by rememberSaveable(previous.text("id")) { mutableStateOf("") }
    val priorIds = (previous["assigned_ids"] as? JsonArray).orEmpty()
        .mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.toSet()
    val rootIds = (root["assigned_ids"] as? JsonArray).orEmpty()
        .mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.toSet()
    var selected by remember(previous.text("id")) { mutableStateOf(priorIds.ifEmpty { rootIds }) }
    var error by remember { mutableStateOf<String?>(null) }
    val people = users.filter { it.text("ruolo").lowercase() in
        setOf("dipendente", "tecnico", "titolare", "segreteria", "esterno") }
    val unavailable = selected - people.map { it.text("id") }.toSet()
    fun send(fields: JsonObject) {
        mutate("tasks-create", fields) { setPending(""); close() }
    }
    AdminFormDialog("Programma rientro", root.text("titolo"), busy, close) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (pending.isNotBlank()) {
                Text("Esito non confermato. Ripeti la stessa richiesta: non crea duplicati. Se l'app viene chiusa o la sessione termina, verifica l'elenco prima di creare di nuovo.",
                    color = MaterialTheme.colorScheme.error)
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                Button(onClick = { send(Json.parseToJsonElement(pending).jsonObject) }, enabled = !busy) {
                    Text("Riprova salvataggio")
                }
                TextButton(onClick = close, enabled = !busy) { Text("Chiudi e verifica elenco") }
            } else {
                Text("Cliente: ${taskClientName(root).ifBlank { "Non disponibile" }}")
                OutlinedTextField(date, { date = it }, Modifier.fillMaxWidth(),
                    label = { Text("Data (AAAA-MM-GG) *") }, enabled = !busy)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(start, { start = it }, Modifier.weight(1f), label = { Text("Ora inizio") }, enabled = !busy)
                    OutlinedTextField(end, { end = it }, Modifier.weight(1f), label = { Text("Ora fine") }, enabled = !busy)
                }
                Text("Assegnatari *", fontWeight = FontWeight.Bold)
                people.forEach { person ->
                    val id = person.text("id")
                    Row(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                        selected = if (id in selected) selected - id else selected + id
                    }) {
                        Checkbox(id in selected, null)
                        Text("${person.text("nome")} ${person.text("cognome")} (${person.text("stato")})")
                    }
                }
                unavailable.forEach { id ->
                    Row(Modifier.fillMaxWidth().clickable(enabled = !busy) { selected = selected - id }) {
                        Checkbox(true, null)
                        Text("Assegnatario non disponibile: rimuovere dalla selezione")
                    }
                }
                OutlinedTextField(note, { note = it }, Modifier.fillMaxWidth(), label = { Text("Nota facoltativa") }, enabled = !busy)
                Text("Materiali della lavorazione principale (solo riferimento)", fontWeight = FontWeight.Bold)
                val materials = root.wkRows("materials")
                if (materials.isEmpty()) Text("Nessun materiale associato direttamente.")
                materials.forEach { line ->
                    val product = line["components"] as? JsonObject
                    Text("${product?.text("nome").orEmpty().ifBlank { "Prodotto non disponibile" }} · ${line.text("quantita")} ${product?.text("unita_misura").orEmpty()}")
                }
                Text("Il rientro non copia materiali o preventivi e non chiude la lavorazione principale.")
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                Button(onClick = {
                    val day = WarehouseKitTaskDay(date, start, end)
                    val title = "Rientro - ${root.text("titolo")}".take(255)
                    error = when {
                        !taskIsOpen(root) -> "La lavorazione principale e conclusa."
                        unavailable.isNotEmpty() -> "Rimuovi gli assegnatari non disponibili."
                        note.length > 10000 -> "Nota troppo lunga."
                        else -> warehouseKitTaskError(title, root.text("client_id"), date, date, listOf(day), selected)
                    }
                    if (error == null) {
                        val payload = warehouseKitTaskPayload(title, note, "", root.text("client_id"), "media",
                            date, date, listOf(day), people.map { it.text("id") }.filter { it in selected }, emptyList(), root.text("id"), "return")
                        val fields = buildJsonObject {
                            put("id", UUID.randomUUID().toString())
                            put("data", JsonObject(payload + ("materiali" to JsonArray(emptyList()))))
                        }
                        setPending(fields.toString())
                        send(fields)
                    }
                }, enabled = !busy) { Text("Programma rientro") }
                TextButton(onClick = close, enabled = !busy) { Text("Annulla") }
            }
        }
    }
}

@Composable
internal fun TaskCreateDialog(data: JsonObject, busy: Boolean, serverError: String?, pending: String,
                              setPending: (String) -> Unit, close: () -> Unit,
                              mutate: (String, JsonObject, () -> Unit) -> Unit) {
    TaskCreateDialog(data, busy, serverError, pending, setPending, close,
        LocalDate.now(ZoneId.of("Europe/Rome")).toString(), mutate)
}

@Composable
internal fun TaskCreateDialog(data: JsonObject, busy: Boolean, serverError: String?, pending: String,
                              setPending: (String) -> Unit, close: () -> Unit, initialDate: String,
                              mutate: (String, JsonObject, () -> Unit) -> Unit) {
    var title by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    var category by rememberSaveable { mutableStateOf("") }
    var priority by rememberSaveable { mutableStateOf("media") }
    var client by rememberSaveable { mutableStateOf("") }
    var clientSearch by rememberSaveable { mutableStateOf("") }
    var start by rememberSaveable { mutableStateOf(initialDate) }
    var end by rememberSaveable { mutableStateOf(initialDate) }
    var weekends by rememberSaveable { mutableStateOf(true) }
    var days by remember { mutableStateOf(warehouseKitTaskDays(start, end, weekends)) }
    var employees by remember { mutableStateOf(emptySet<String>()) }
    var selectedQuotes by remember { mutableStateOf(emptySet<String>()) }
    var advanced by rememberSaveable { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var abandon by remember { mutableStateOf(false) }
    val clients = data.wkRows("clients")
    val people = data.wkRows("users").filter { it.text("ruolo").lowercase() in
        setOf("dipendente", "tecnico", "titolare", "segreteria", "esterno") }
    val locked = pending.isNotBlank()
    fun regenerate(from: String = start, to: String = end, include: Boolean = weekends) {
        days = warehouseKitTaskDays(from, to, include, days)
    }
    fun send(fields: JsonObject) {
        mutate("tasks-create", fields) { setPending(""); close() }
    }
    AdminFormDialog("Nuova lavorazione", "Cliente, data e assegnatari", busy, close) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (locked) {
                Text("Esito non confermato. Ripeti la stessa richiesta: non crea duplicati. Se l'app viene chiusa o la sessione termina, verifica l'elenco prima di creare di nuovo.", color = MaterialTheme.colorScheme.error)
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                Button(onClick = { send(Json.parseToJsonElement(pending).jsonObject) }, enabled = !busy) { Text("Riprova salvataggio") }
                TextButton(onClick = close, enabled = !busy) { Text("Chiudi e verifica elenco") }
                TextButton(onClick = { abandon = true }, enabled = !busy) { Text("Abbandona richiesta") }
            } else {
                OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth(), label = { Text("Titolo *") }, enabled = !busy)
                Text("Cliente: ${clients.firstOrNull { it.text("id") == client }?.let { taskClientName(buildJsonObject { put("clients", it) }) }.orEmpty().ifBlank { "non selezionato" }}", fontWeight = FontWeight.Bold)
                OutlinedTextField(clientSearch, { clientSearch = it }, Modifier.fillMaxWidth(), label = { Text("Cerca cliente") }, enabled = !busy)
                if (clientSearch.isNotBlank()) clients.filter {
                    "${it.text("ragione_sociale")} ${it.text("nome")} ${it.text("cognome")}".contains(clientSearch.trim(), true)
                }.take(20).forEach { row ->
                    val name = taskClientName(buildJsonObject { put("clients", row) })
                    Text(name, Modifier.fillMaxWidth().clickable(enabled = !busy) {
                        client = row.text("id"); clientSearch = ""; selectedQuotes = emptySet()
                    }.padding(8.dp))
                }
                OutlinedTextField(start, {
                    val oldStart = start
                    start = it
                    if (end == oldStart) end = it
                    regenerate(from = it, to = end)
                }, Modifier.fillMaxWidth(), label = { Text("Data inizio AAAA-MM-GG") }, enabled = !busy)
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
                TextButton(onClick = { advanced = !advanced }, enabled = !busy) {
                    Text(if (advanced) "Nascondi altri dettagli" else "Altri dettagli")
                }
                if (advanced) {
                OutlinedTextField(description, { description = it }, Modifier.fillMaxWidth(), label = { Text("Descrizione") }, enabled = !busy)
                OutlinedTextField(category, { category = it }, Modifier.fillMaxWidth(), label = { Text("Categoria") }, enabled = !busy)
                ChoiceField("Priorita", priority, listOf("bassa", "media", "alta"), !busy) { priority = it }
                OutlinedTextField(end, { end = it; regenerate(to = it) }, Modifier.fillMaxWidth(), label = { Text("Fine AAAA-MM-GG") }, enabled = !busy)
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
                }
                }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                Button(onClick = {
                    error = warehouseKitTaskError(title, client, start, end, days, employees)
                        ?: when {
                            description.length > 10000 -> "Descrizione troppo lunga."
                            category.length > 100 -> "Categoria troppo lunga."
                            selectedQuotes.size > 20 -> "Massimo 20 preventivi."
                            warehouseKitTaskHours(days) > 999.99 -> "Ore stimate superiori al limite."
                            else -> null
                        }
                    if (error == null) {
                        val payload = warehouseKitTaskPayload(title, description, category, client, priority, start, end, days,
                            people.map { it.text("id") }.filter { it in employees }, selectedQuotes.toList(), "")
                        val fields = buildJsonObject {
                            put("id", UUID.randomUUID().toString())
                            put("data", JsonObject(payload + ("materiali" to JsonArray(emptyList()))))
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
