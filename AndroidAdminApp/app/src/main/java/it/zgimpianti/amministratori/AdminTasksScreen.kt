package it.zgimpianti.amministratori

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.*

internal fun taskClientName(task: JsonObject): String {
    val client = task["clients"] as? JsonObject ?: return ""
    return client.text("ragione_sociale").ifBlank { "${client.text("nome")} ${client.text("cognome")}".trim() }
}

internal fun taskPeople(task: JsonObject, names: Map<String, String>): List<String> =
    (task["assigned_ids"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
        .map { names[it].orEmpty().ifBlank { "Utente non disponibile" } }

internal fun taskIsOpen(task: JsonObject): Boolean =
    task.text("stato").lowercase() !in listOf("completato", "completata", "annullato", "annullata")

internal fun taskRoot(task: JsonObject, byId: Map<String, JsonObject>): JsonObject? {
    var current = task
    val visited = mutableSetOf<String>()
    while (true) {
        val id = current.text("id")
        if (id.isBlank() || !visited.add(id)) return null
        val parent = current.text("parent_task_id")
        if (parent.isBlank()) return current
        current = byId[parent] ?: return null
    }
}

internal fun filterTasks(tasks: List<JsonObject>, names: Map<String, String>, query: String,
                         status: String, visibility: String): List<JsonObject> = tasks.filter { task ->
    val text = "${task.text("titolo")} ${task.text("descrizione")} ${taskClientName(task)} ${taskPeople(task, names).joinToString(" ")}"
    text.contains(query.trim(), ignoreCase = true) &&
        (status.isBlank() || task.text("stato") == status) &&
        (visibility.isBlank() || (task["visibile"] == JsonPrimitive(false)) == (visibility == "standby"))
}

@Composable
internal fun AdminTasksScreen(data: JsonObject, busy: Boolean, serverError: String?, refresh: () -> Unit,
                              mutate: (String, JsonObject, () -> Unit) -> Unit,
                              loadCreateOptions: (() -> Unit) -> Unit = {},
                              pendingCreate: String = "", setPendingCreate: (String) -> Unit = {},
                              loadWorkSummary: suspend (String) -> TaskWorkSummary = { throw UnsupportedOperationException() }) {
    val tasks = data.wkRows("tasks")
    val names = data.wkRows("users").associate { it.text("id") to "${it.text("nome")} ${it.text("cognome")}".trim() }
    val byId = tasks.associateBy { it.text("id") }
    var query by rememberSaveable { mutableStateOf("") }
    var status by rememberSaveable { mutableStateOf("") }
    var visibility by rememberSaveable { mutableStateOf("") }
    var selectedId by remember { mutableStateOf<String?>(null) }
    var editing by remember { mutableStateOf(false) }
    var changingVisibility by remember { mutableStateOf(false) }
    var changingStatus by remember { mutableStateOf(false) }
    var newStatus by remember { mutableStateOf("") }
    var workSummaryReady by remember { mutableStateOf(false) }
    var changingDates by remember { mutableStateOf(false) }
    var startDate by rememberSaveable { mutableStateOf("") }
    var dueDate by rememberSaveable { mutableStateOf("") }
    var dateError by remember { mutableStateOf<String?>(null) }
    var schedulingReturn by remember { mutableStateOf(false) }
    val visible = filterTasks(tasks, names, query, status, visibility)
    LazyColumn(Modifier.fillMaxSize().testTag("tasks-list"), contentPadding = PaddingValues(20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            AdminHeading("Lavorazioni", "Interventi, assegnazioni e scadenze.")
            Text("Funzioni parziali: assegnazioni, materiali e programmazione non ancora modificabili dopo la creazione.")
            Text("${tasks.size} lavorazioni · ${visible.size} visualizzate")
            TextButton(onClick = refresh, enabled = !busy) { Text("Aggiorna") }
            OutlinedTextField(query, { query = it }, label = { Text("Cerca lavorazione, cliente o persona") },
                enabled = !busy, singleLine = true, modifier = Modifier.fillMaxWidth())
            ChoiceField("Stato", status, listOf("", "da_fare", "in_corso", "revisione", "completato", "annullato"), !busy) { status = it }
            ChoiceField("Visibilita", visibility, listOf("", "visibili", "standby"), !busy) { visibility = it }
        }
        if (visible.isEmpty()) item { Text("Nessuna lavorazione trovata.") }
        items(visible, key = { it.text("id") }) { task ->
            Surface(Modifier.fillMaxWidth().clickable(enabled = !busy) { selectedId = task.text("id") }, tonalElevation = 2.dp) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(task.text("titolo"), fontWeight = FontWeight.Bold)
                    Text("${task.text("stato").replace('_', ' ')} · Priorita ${task.text("priorita")}" +
                        if (task["visibile"] == JsonPrimitive(false)) " · Standby" else "")
                    Text(taskClientName(task).ifBlank { "Nessun cliente" })
                    Text("Scadenza: ${task.text("scadenza").ifBlank { "Non indicata" }}")
                }
            }
        }
    }
    selectedId?.let { id ->
        val task = byId[id]
        if (task == null) {
            AlertDialog(onDismissRequest = { selectedId = null }, title = { Text("Lavorazione non disponibile") },
                confirmButton = { TextButton(onClick = { selectedId = null }) { Text("Chiudi") } })
        } else if (schedulingReturn) {
            val root = taskRoot(task, byId)
            if (root == null) {
                AlertDialog(onDismissRequest = { schedulingReturn = false },
                    title = { Text("Lavorazione principale non disponibile") },
                    text = { Text("Aggiorna l'elenco e verifica i collegamenti prima di programmare il rientro.") },
                    confirmButton = { TextButton(onClick = { schedulingReturn = false }) { Text("Chiudi") } })
            } else {
                TaskReturnDialog(root, task, data.wkRows("users"), busy, serverError, pendingCreate, setPendingCreate,
                    { schedulingReturn = false }, mutate)
            }
        } else if (editing) {
            CalendarTaskEditDialog(task, busy, serverError, onDismiss = { editing = false }) { fields ->
                mutate("calendar-task-edit", fields) { editing = false; selectedId = null }
            }
        } else if (changingDates) {
            AlertDialog(onDismissRequest = { if (!busy) changingDates = false },
                title = { Text("Modifica date") },
                text = { Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Gli orari e le ore stimate non vengono modificati. Lascia vuoti entrambi i campi per rimuovere le date.")
                    OutlinedTextField(startDate, { startDate = it }, label = { Text("Inizio (AAAA-MM-GG, facoltativo)") }, singleLine = true, enabled = !busy)
                    OutlinedTextField(dueDate, { dueDate = it }, label = { Text("Scadenza (AAAA-MM-GG)") }, singleLine = true, enabled = !busy)
                    dateError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                    serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                } },
                confirmButton = { TextButton(enabled = !busy, onClick = {
                    dateError = when {
                        task.text("updated_at").isBlank() -> "Versione non disponibile: aggiornare e riprovare."
                        dueDate.isBlank() && startDate.isNotBlank() -> "Inserire anche la scadenza."
                        dueDate.isNotBlank() && !calendarDatesValid(startDate.ifBlank { dueDate }, dueDate) -> "Inserire date valide e in ordine."
                        else -> null
                    }
                    if (dateError == null) mutate("tasks-dates", buildJsonObject {
                        put("id", id); put("expected_updated_at", task.text("updated_at"))
                        put("data_inizio", startDate.takeIf { it.isNotBlank() }?.let(::JsonPrimitive) ?: JsonNull)
                        put("scadenza", dueDate.takeIf { it.isNotBlank() }?.let(::JsonPrimitive) ?: JsonNull)
                    }) { changingDates = false; selectedId = null }
                }) { Text("Salva") } },
                dismissButton = { TextButton(enabled = !busy, onClick = { changingDates = false }) { Text("Annulla") } })
        } else if (changingStatus) {
            AlertDialog(onDismissRequest = { if (!busy) changingStatus = false },
                title = { Text("Cambiare stato?") },
                text = { Column(Modifier.heightIn(max = 440.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    ChoiceField("Nuovo stato", newStatus, listOf("da_fare", "in_corso", "revisione", "completato"), !busy) {
                        newStatus = it
                        workSummaryReady = false
                    }
                    if (newStatus == "completato") {
                        Text("Il completamento puo scaricare i materiali impegnati dal magazzino. L'operazione non e annullabile da questa schermata.")
                        TaskWorkSummaryContent(id, loadWorkSummary) { workSummaryReady = it }
                    }
                    if (task.text("updated_at").isBlank()) Text("Versione non disponibile: aggiornare e riprovare.", color = MaterialTheme.colorScheme.error)
                    serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                } },
                confirmButton = { TextButton(enabled = !busy && newStatus != task.text("stato") && task.text("updated_at").isNotBlank() &&
                    (newStatus != "completato" || workSummaryReady), onClick = {
                    mutate("tasks-status", buildJsonObject {
                        put("id", id); put("expected_updated_at", task.text("updated_at"))
                        put("expected_state", task.text("stato")); put("state", newStatus)
                    }) { changingStatus = false; selectedId = null }
                }) { Text("Conferma") } },
                dismissButton = { TextButton(enabled = !busy, onClick = { changingStatus = false }) { Text("Annulla") } })
        } else if (changingVisibility) {
            val isStandby = task["visibile"] == JsonPrimitive(false)
            AlertDialog(onDismissRequest = { if (!busy) changingVisibility = false },
                title = { Text(if (isStandby) "Rendere visibile la lavorazione?" else "Spostare in standby?") },
                text = { Column {
                    Text(if (isStandby) "La lavorazione tornera visibile nel calendario se ha una scadenza."
                         else "La lavorazione non sara piu visibile nel calendario.")
                    if (task.text("updated_at").isBlank()) Text("Versione non disponibile: aggiornare e riprovare.", color = MaterialTheme.colorScheme.error)
                    serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                } },
                confirmButton = { TextButton(enabled = !busy && task.text("updated_at").isNotBlank(), onClick = {
                    mutate("tasks-visibility", buildJsonObject {
                        put("id", id); put("expected_updated_at", task.text("updated_at"))
                        put("expected_visibility", task["visibile"] ?: JsonNull); put("visible", isStandby)
                    }) { changingVisibility = false; selectedId = null }
                }) { Text("Conferma") } },
                dismissButton = { TextButton(enabled = !busy, onClick = { changingVisibility = false }) { Text("Annulla") } })
        } else AlertDialog(onDismissRequest = { selectedId = null }, title = { Text(task.text("titolo")) },
            text = { Column(Modifier.heightIn(max = 440.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("${task.text("stato").replace('_', ' ')} · Priorita ${task.text("priorita")} · ${task.text("progresso").ifBlank { "0" }}%")
                if (task["visibile"] == JsonPrimitive(false)) Text("Standby")
                Text("Cliente: ${taskClientName(task).ifBlank { "Non indicato" }}")
                task.text("parent_task_id").takeIf { it.isNotBlank() }?.let { parent ->
                    Text("Lavorazione madre: ${byId[parent]?.text("titolo").orEmpty().ifBlank { "Non disponibile" }}")
                }
                Text("Inizio: ${task.text("data_inizio").ifBlank { "Non indicato" }} · Scadenza: ${task.text("scadenza").ifBlank { "Non indicata" }}")
                if (task["giornate_json"] == null || task["giornate_json"] == JsonNull)
                    TextButton(enabled = !busy, onClick = {
                        startDate = task.text("data_inizio"); dueDate = task.text("scadenza")
                        dateError = null; changingDates = true
                    }) { Text("Modifica date") }
                else Text("Giornate dettagliate: modifica la programmazione dal web.")
                if (task.text("ora_inizio").isNotBlank() || task.text("ora_fine").isNotBlank())
                    Text("Orario pianificato: ${task.text("ora_inizio").take(5)} - ${task.text("ora_fine").take(5)}")
                Text("Assegnatari: ${taskPeople(task, names).joinToString().ifBlank { "Nessuno" }}")
                if (task.text("descrizione").isNotBlank()) Text(task.text("descrizione"))
                val root = taskRoot(task, byId)
                if (root == null) {
                    Text("Lavorazione principale non disponibile: aggiorna l'elenco e verifica i collegamenti.")
                } else if (taskIsOpen(task) && taskIsOpen(root)) {
                    Button(enabled = !busy, onClick = { schedulingReturn = true }) { Text("Programma rientro") }
                }
                if (root != null) {
                    val interventions = tasks.filter { it.text("parent_task_id") == root.text("id") }
                        .sortedWith(compareBy<JsonObject> { it.text("data_inizio").ifBlank { it.text("scadenza").ifBlank { "9999" } } }
                            .thenBy { it.text("id") })
                    if (interventions.isNotEmpty()) {
                        Text("Storico interventi", fontWeight = FontWeight.Bold)
                        interventions.forEach { intervention ->
                            Text("${visitLabel(intervention.text("visit_kind"))} · ${intervention.text("data_inizio").ifBlank { intervention.text("scadenza").ifBlank { "Senza data" } }} · ${intervention.text("titolo")} · ${taskPeople(intervention, names).joinToString().ifBlank { "Nessun assegnatario" }}")
                        }
                        TaskWorkSummaryContent(root.text("id"), loadWorkSummary)
                    }
                }
                Text("Materiali associati direttamente", fontWeight = FontWeight.Bold)
                val materials = task.wkRows("materials")
                if (materials.isEmpty()) Text("Nessun materiale associato direttamente.")
                materials.forEach { line ->
                    val product = line["components"] as? JsonObject
                    Text("${product?.text("nome").orEmpty().ifBlank { "Prodotto non disponibile" }} · " +
                        "${line.text("quantita")} ${product?.text("unita_misura").orEmpty()}")
                    if (line.text("note").isNotBlank()) Text(line.text("note"))
                }
                if (task.text("stato") in listOf("da_fare", "in_corso", "revisione"))
                    TextButton(enabled = !busy, onClick = {
                        newStatus = task.text("stato"); changingStatus = true
                    }) { Text("Cambia stato") }
                else Text("Per riaprire o cambiare lo stato di una lavorazione conclusa usare il web.")
                TextButton(enabled = !busy, onClick = { changingVisibility = true }) {
                    Text(if (task["visibile"] == JsonPrimitive(false)) "Rendi visibile" else "Metti in standby")
                }
            } },
            confirmButton = { TextButton(enabled = !busy, onClick = { editing = true }) { Text("Modifica dettagli") } },
            dismissButton = { TextButton(onClick = { selectedId = null }) { Text("Chiudi") } })
    }
}
