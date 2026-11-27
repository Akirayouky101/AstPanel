package it.zgimpianti.amministratori

import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.JsonObject

private val pendingRequestStates = setOf("pendente", "pending", "in_attesa")

internal fun requestState(value: String): String = when (value.lowercase()) {
    "pendente", "pending", "in_attesa" -> "In attesa"
    "approvata", "approved" -> "Approvata"
    "rifiutata", "rejected" -> "Rifiutata"
    "in_lavorazione" -> "In lavorazione"
    else -> value
}

internal fun filterRequests(records: List<JsonObject>, users: List<JsonObject>, query: String,
                            type: String, status: String, priority: String): List<JsonObject> {
    val names = users.associate { it.text("id") to "${it.text("nome")} ${it.text("cognome")} ${it.text("email")}" }
    return records.filter { request ->
        val search = "${request.text("titolo")} ${request.text("descrizione")} ${names[request.text("user_id")].orEmpty()}"
        search.contains(query.trim(), ignoreCase = true) &&
            (type.isBlank() || request.text("tipo").equals(type, true)) &&
            (status.isBlank() || requestState(request.text("stato")).equals(status, true)) &&
            (priority.isBlank() || request.text("priorita").equals(priority, true))
    }
}

@Composable
internal fun AdminRequestsScreen(data: JsonObject, busy: Boolean, refresh: () -> Unit,
                                 decide: (JsonObject, String, String, () -> Unit) -> Unit, initialRequestId: String? = null) {
    val requests = data.wkRows("requests")
    val users = data.wkRows("users")
    val names = users.associateBy { it.text("id") }
    var query by rememberSaveable { mutableStateOf("") }
    var type by rememberSaveable { mutableStateOf("") }
    var status by rememberSaveable { mutableStateOf("") }
    var priority by rememberSaveable { mutableStateOf("") }
    var selected by remember { mutableStateOf<JsonObject?>(null) }
    var decision by remember { mutableStateOf<String?>(null) }
    var note by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(initialRequestId) {
        if (initialRequestId != null) selected = requests.find { it.text("id") == initialRequestId }
    }
    val visible = filterRequests(requests, users, query, type, status, priority)
    val grouped = visible.groupBy { it.text("user_id") }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            AdminHeading("Richieste", "Consulta e gestisci le richieste dei dipendenti.")
            Text("${requests.count { it.text("stato").lowercase() in pendingRequestStates }} in attesa · ${requests.size} totali")
            TextButton(onClick = refresh, enabled = !busy) { Text("Aggiorna") }
            OutlinedTextField(query, { query = it }, label = { Text("Cerca richieste") },
                singleLine = true, modifier = Modifier.fillMaxWidth(), enabled = !busy)
            ChoiceField("Tipo", type, listOf("", "ferie", "permessi", "materiali", "veicoli", "straordinari"), !busy) { type = it }
            ChoiceField("Stato", status, listOf("", "In attesa", "Approvata", "Rifiutata", "In lavorazione"), !busy) { status = it }
            ChoiceField("Priorita", priority, listOf("", "alta", "media", "normale", "bassa", "urgente"), !busy) { priority = it }
            TextButton(onClick = { query = ""; type = ""; status = ""; priority = "" }, enabled = !busy) { Text("Azzera filtri") }
        }
        if (visible.isEmpty()) item { Text("Nessuna richiesta trovata.") }
        grouped.forEach { (userId, records) ->
            val user = names[userId]
            val name = user?.let { "${it.text("nome")} ${it.text("cognome")}".trim() }.orEmpty().ifBlank { "Utente sconosciuto" }
            item { Text("$name · ${records.size} richieste", fontWeight = FontWeight.Bold) }
            items(records, key = { it.text("id") }) { record ->
                Surface(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                    selected = record; decision = null; note = ""
                }, tonalElevation = 2.dp) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(record.text("titolo").ifBlank { "Richiesta" }, fontWeight = FontWeight.SemiBold)
                        Text("${record.text("tipo")} · ${requestState(record.text("stato"))} · ${record.text("priorita")}")
                        Text(wpDate(record.text("created_at")), color = AdminColors.Muted)
                    }
                }
            }
        }
    }
    selected?.let { record ->
        val user = names[record.text("user_id")]
        val name = user?.let { "${it.text("nome")} ${it.text("cognome")}".trim() }.orEmpty().ifBlank { "Utente sconosciuto" }
        if (decision == null) {
            AlertDialog(onDismissRequest = { if (!busy) selected = null },
                title = { Text(record.text("titolo").ifBlank { "Richiesta" }) },
                text = {
                    Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("$name · ${user?.text("email").orEmpty()}")
                        Text("${record.text("tipo")} · ${requestState(record.text("stato"))} · ${record.text("priorita")}")
                        Text("Richiesta: ${wpDate(record.text("created_at"))}")
                        if (record.text("data_inizio").isNotBlank() || record.text("data_fine").isNotBlank())
                            Text("Periodo: ${record.text("data_inizio")} - ${record.text("data_fine")}")
                        Text(record.text("descrizione").ifBlank { "Nessuna descrizione" })
                        if (record.text("note").isNotBlank()) Text("Note: ${record.text("note")}")
                        if (record.text("risposta").isNotBlank()) Text("Risposta: ${record.text("risposta")}")
                    }
                },
                confirmButton = {
                    if (record.text("stato").lowercase() in pendingRequestStates) {
                        Row {
                            TextButton(onClick = { decision = "approvata" }, enabled = !busy) { Text("Approva") }
                            TextButton(onClick = { decision = "rifiutata" }, enabled = !busy) { Text("Rifiuta") }
                        }
                    }
                },
                dismissButton = { TextButton(onClick = { selected = null }, enabled = !busy) { Text("Chiudi") } })
        } else {
            val chosen = decision!!
            AlertDialog(onDismissRequest = { if (!busy) decision = null },
                title = { Text(if (chosen == "approvata") "Approvare la richiesta?" else "Rifiutare la richiesta?") },
                text = { OutlinedTextField(note, { if (it.length <= 10000) note = it }, label = { Text("Note (facoltative)") },
                    enabled = !busy, modifier = Modifier.fillMaxWidth()) },
                confirmButton = {
                    TextButton(onClick = { decide(record, chosen, note) { selected = null; decision = null; note = "" } },
                        enabled = !busy) { Text(if (chosen == "approvata") "Approva" else "Rifiuta") }
                },
                dismissButton = { TextButton(onClick = { decision = null }, enabled = !busy) { Text("Annulla") } })
        }
    }
}
