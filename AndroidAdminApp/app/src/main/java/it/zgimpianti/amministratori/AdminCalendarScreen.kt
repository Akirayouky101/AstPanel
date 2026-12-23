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
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.Locale

internal fun calendarDatesValid(start: String, end: String): Boolean = try {
    val first = LocalDate.parse(start)
    val last = LocalDate.parse(end)
    first.year in 1..9999 && last.year in 1..9999 && first.toString() == start && last.toString() == end && !last.isBefore(first)
} catch (_: DateTimeParseException) { false }

internal fun calendarTimesValid(start: String, end: String): Boolean {
    val time = Regex("^(?:[01]\\d|2[0-3]):[0-5]\\d$")
    return start.matches(time) && end.matches(time) && start < end
}

internal fun calendarMonthCells(month: YearMonth): List<LocalDate?> {
    val first = month.atDay(1)
    val offset = first.dayOfWeek.value - 1
    val size = ((offset + month.lengthOfMonth() + 6) / 7) * 7
    return List(size) { index ->
        val day = index - offset + 1
        if (day in 1..month.lengthOfMonth()) month.atDay(day) else null
    }
}

@Composable
internal fun AdminCalendarScreen(data: JsonObject, busy: Boolean, refresh: () -> Unit,
                                 mutate: (String, JsonObject, () -> Unit) -> Unit, serverError: String? = null,
                                 taskData: JsonObject = buildJsonObject {},
                                 loadTaskOptions: (() -> Unit) -> Unit = {},
                                 pendingCreate: String = "", setPendingCreate: (String) -> Unit = {},
                                 createTask: (String, JsonObject, () -> Unit) -> Unit = { _, _, _ -> },
                                 kitId: String? = null, kitData: JsonObject = buildJsonObject {},
                                 runKit: (String, JsonObject, (JsonObject) -> Unit) -> Unit = { _, _, _ -> },
                                 clearKit: () -> Unit = {}, kitCreated: () -> Unit = {}) {
    val blocks = data.wkRows("blocks")
    val users = data.wkRows("users")
    val tasks = data.wkRows("tasks")
    val names = users.associate { it.text("id") to "${it.text("nome")} ${it.text("cognome")}".trim() }
    var query by rememberSaveable { mutableStateOf("") }
    var creating by rememberSaveable { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<JsonObject?>(null) }
    val today = remember { LocalDate.now(ZoneId.of("Europe/Rome")).toString() }
    var dayInput by rememberSaveable { mutableStateOf(today) }
    var selectedDay by rememberSaveable { mutableStateOf(today) }
    var monthInput by rememberSaveable { mutableStateOf(today.take(7)) }
    var dayError by rememberSaveable { mutableStateOf<String?>(null) }
    var selectedTask by remember { mutableStateOf<CalendarTaskDay?>(null) }
    var editingTask by remember { mutableStateOf(false) }
    var createWork by remember { mutableStateOf(false) }
    var chooseReturn by remember { mutableStateOf(false) }
    var returnRoot by remember { mutableStateOf<JsonObject?>(null) }
    var createKitWork by remember { mutableStateOf(false) }
    val scheduled = calendarTaskDay(tasks, LocalDate.parse(selectedDay))
    val visible = blocks.filter { block ->
        val selected = (block["user_ids"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
        "${block.text("motivo")} ${block.text("data_inizio")} ${block.text("data_fine")} ${selected.joinToString { names[it].orEmpty() }}"
            .contains(query.trim(), true)
    }
    LazyColumn(Modifier.fillMaxSize().testTag("calendar-list"), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            AdminHeading("Calendario", "Lavorazioni, indisponibilita e chiusure.")
            Text("Funzioni parziali: modifica programmazione, assegnazioni e wizard non ancora disponibili.")
            Row {
                TextButton(onClick = refresh, enabled = !busy) { Text("Aggiorna") }
                TextButton(onClick = { creating = true }, enabled = !busy) { Text("Nuovo blocco") }
            }
            OutlinedTextField(query, { query = it }, label = { Text("Cerca per motivo, persona o data") },
                singleLine = true, enabled = !busy, modifier = Modifier.fillMaxWidth())
            OutlinedTextField(dayInput, { dayInput = it }, label = { Text("Giorno lavorazioni (AAAA-MM-GG)") },
                singleLine = true, enabled = !busy, modifier = Modifier.fillMaxWidth())
            TextButton(enabled = !busy, onClick = {
                if (calendarDatesValid(dayInput, dayInput)) {
                    selectedDay = dayInput; monthInput = dayInput.take(7); dayError = null
                }
                else dayError = "Inserire una data valida."
            }) { Text("Mostra giorno") }
            dayError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            CalendarMonthGrid(YearMonth.parse(monthInput), LocalDate.parse(selectedDay), busy,
                onMonthChange = { monthInput = it.toString() },
                onDaySelect = { selectedDay = it.toString(); dayInput = selectedDay; dayError = null })
            if (kitId != null) {
                Text("Kit selezionato: scegli il giorno e avvia la nuova lavorazione.")
                TextButton(onClick = clearKit, enabled = !busy) { Text("Rimuovi kit") }
            }
            Button(onClick = {
                if (kitId != null) createKitWork = true else loadTaskOptions { createWork = true }
            }, enabled = !busy) { Text("Nuova lavorazione") }
            TextButton(onClick = { loadTaskOptions { chooseReturn = true } }, enabled = !busy) {
                Text("Rientro su lavorazione aperta")
            }
            Text("Lavorazioni · $selectedDay", fontWeight = FontWeight.Bold)
            if (scheduled.invalid.isNotEmpty())
                Text("${scheduled.invalid.size} lavorazioni con date o giornate non valide: verificare nel web.",
                    color = MaterialTheme.colorScheme.error)
        }
        val dayTasks = scheduled.events.filter { event ->
            val task = event.task
            val people = (task["assigned_ids"] as? JsonArray).orEmpty().joinToString(" ") { names[(it as? JsonPrimitive)?.contentOrNull].orEmpty() }
            "${task.text("titolo")} ${task.text("descrizione")} $people".contains(query.trim(), true)
        }
        if (dayTasks.isEmpty()) item { Text("Nessuna lavorazione programmata per il giorno.") }
        items(dayTasks) { event ->
            val task = event.task
            Surface(Modifier.fillMaxWidth().clickable(enabled = !busy) { selectedTask = event }, tonalElevation = 2.dp) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(task.text("titolo"), fontWeight = FontWeight.Bold)
                    if (task.text("parent_task_id").isNotBlank()) Text(visitLabel(task.text("visit_kind")))
                    Text(if (event.start.isBlank()) "Tutto il giorno" else "${event.start.take(5)} - ${event.end.take(5).ifBlank { "--:--" }}")
                    val people = (task["assigned_ids"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
                    Text(if (people.isEmpty()) "Nessun assegnatario" else people.joinToString { names[it].orEmpty().ifBlank { "Utente non disponibile" } })
                }
            }
        }
        item { Text("Blocchi e assenze", fontWeight = FontWeight.Bold) }
        if (visible.isEmpty()) item { Text("Nessun blocco trovato.") }
        items(visible, key = { it.text("id") }) { block ->
            val selected = (block["user_ids"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
            Surface(Modifier.fillMaxWidth(), tonalElevation = 2.dp) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(block.text("motivo").ifBlank { "Blocco" }, fontWeight = FontWeight.Bold)
                    Text("${block.text("data_inizio")} - ${block.text("data_fine")}")
                    if (block.text("ora_inizio").isNotBlank() && block.text("ora_fine").isNotBlank())
                        Text("${block.text("ora_inizio").take(5)} - ${block.text("ora_fine").take(5)}")
                    Text(if (selected.isEmpty()) "Tutti" else selected.joinToString { names[it].orEmpty().ifBlank { it } })
                    TextButton(onClick = { deleting = block }, enabled = !busy) { Text("Elimina") }
                }
            }
        }
    }
    if (createWork) TaskCreateDialog(taskData, busy, serverError, pendingCreate, setPendingCreate,
        { createWork = false }, selectedDay, createTask)
    if (createKitWork && kitId != null) WarehouseKitsScreen(kitData, busy, runKit,
        onScheduleTask = {}, initialTaskKitId = kitId, initialTaskDate = selectedDay,
        onTaskExit = { createKitWork = false },
        onTaskCreated = { createKitWork = false; kitCreated() }, serverError = serverError)
    if (chooseReturn) {
        val roots = taskData.wkRows("tasks").filter { it.text("parent_task_id").isBlank() && taskIsOpen(it) }
        AlertDialog(onDismissRequest = { chooseReturn = false }, title = { Text("Rientro su lavorazione aperta") },
            text = { Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState())) {
                if (roots.isEmpty()) Text("Nessuna lavorazione aperta disponibile.")
                roots.forEach { root ->
                    Text("${root.text("titolo")} · ${taskClientName(root).ifBlank { "Cliente non indicato" }}",
                        Modifier.fillMaxWidth().clickable(enabled = !busy) { chooseReturn = false; returnRoot = root }.padding(12.dp))
                }
            } },
            confirmButton = { TextButton(onClick = { chooseReturn = false }) { Text("Annulla") } })
    }
    returnRoot?.let { root ->
        val previous = taskData.wkRows("tasks").filter {
            it.text("parent_task_id") == root.text("id") && it.text("data_inizio").isNotBlank() &&
                it.text("data_inizio") <= selectedDay
        }.maxWithOrNull(compareBy<JsonObject> { it.text("data_inizio") }.thenBy { it.text("id") }) ?: root
        TaskReturnDialog(root, previous, taskData.wkRows("users"), busy, serverError, pendingCreate,
            setPendingCreate, { returnRoot = null }, createTask, selectedDay)
    }
    selectedTask?.let { event ->
        val task = event.task
        val client = task["clients"] as? JsonObject
        if (editingTask) CalendarTaskEditDialog(task, busy, serverError, onDismiss = { editingTask = false }) { fields ->
            mutate("calendar-task-edit", fields) { editingTask = false; selectedTask = null }
        } else AlertDialog(onDismissRequest = { selectedTask = null },
            title = { Text(task.text("titolo")) },
            text = { Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("$selectedDay · ${if (event.start.isBlank()) "Tutto il giorno" else "${event.start.take(5)} - ${event.end.take(5).ifBlank { "--:--" }}"}")
                Text("Stato: ${task.text("stato")} · Priorita: ${task.text("priorita")}")
                Text("Dal ${task.text("data_inizio").ifBlank { task.text("scadenza") }} al ${task.text("scadenza")}")
                client?.let {
                    val name = it.text("ragione_sociale").ifBlank { "${it.text("nome")} ${it.text("cognome")}".trim() }
                    if (name.isNotBlank()) Text("Cliente: $name")
                }
                if (task.text("descrizione").isNotBlank()) Text(task.text("descrizione"))
            } },
            confirmButton = { TextButton(enabled = !busy, onClick = { editingTask = true }) { Text("Modifica dettagli") } },
            dismissButton = { TextButton(onClick = { selectedTask = null }) { Text("Chiudi") } })
    }
    deleting?.let { block ->
        AlertDialog(onDismissRequest = { if (!busy) deleting = null },
            title = { Text("Eliminare il blocco?") },
            text = { Text("${block.text("motivo").ifBlank { "Blocco" }}: ${block.text("data_inizio")} - ${block.text("data_fine")}") },
            confirmButton = {
                TextButton(enabled = !busy, onClick = {
                    mutate("calendar-block-delete", buildJsonObject {
                        put("id", block.text("id")); put("data_inizio", block.text("data_inizio")); put("data_fine", block.text("data_fine"))
                    }) { deleting = null }
                }) { Text("Elimina") }
            },
            dismissButton = { TextButton(enabled = !busy, onClick = { deleting = null }) { Text("Annulla") } })
    }
    if (creating) CalendarBlockDialog(users, busy, onDismiss = { creating = false }) { fields ->
        mutate("calendar-block-create", fields) { creating = false }
    }
}

@Composable
internal fun CalendarTaskEditDialog(task: JsonObject, busy: Boolean, serverError: String?,
                                   onDismiss: () -> Unit, onSave: (JsonObject) -> Unit) {
    var title by rememberSaveable(task.text("id")) { mutableStateOf(task.text("titolo")) }
    var description by rememberSaveable(task.text("id")) { mutableStateOf(task.text("descrizione")) }
    var priority by rememberSaveable(task.text("id")) { mutableStateOf(task.text("priorita")) }
    var error by rememberSaveable(task.text("id")) { mutableStateOf<String?>(null) }
    AlertDialog(onDismissRequest = { if (!busy) onDismiss() }, title = { Text("Modifica dettagli lavorazione") },
        text = {
            Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Date, giornate, stato e assegnazioni non vengono modificati.")
                OutlinedTextField(title, { if (it.length <= 255) title = it }, label = { Text("Titolo") }, enabled = !busy)
                OutlinedTextField(description, { if (it.length <= 10000) description = it }, label = { Text("Descrizione") }, enabled = !busy)
                ChoiceField("Priorita", priority, listOf("bassa", "media", "alta"), !busy) { priority = it }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = { TextButton(enabled = !busy, onClick = {
            error = when {
                title.isBlank() -> "Inserire il titolo."
                priority !in listOf("bassa", "media", "alta") -> "Selezionare una priorita valida."
                task.text("updated_at").isBlank() -> "Versione lavorazione non disponibile. Aggiornare e riprovare."
                else -> null
            }
            if (error == null) onSave(buildJsonObject {
                put("id", task.text("id")); put("expected_updated_at", task.text("updated_at"))
                put("titolo", title); put("descrizione", description); put("priorita", priority)
            })
        }) { Text("Salva") } },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("Annulla") } })
}

@Composable
private fun CalendarMonthGrid(month: YearMonth, selectedDay: LocalDate, busy: Boolean,
                              onMonthChange: (YearMonth) -> Unit, onDaySelect: (LocalDate) -> Unit) {
    val label = month.format(DateTimeFormatter.ofPattern("LLLL yyyy", Locale.ITALIAN))
    val cells = remember(month) { calendarMonthCells(month) }
    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(onClick = { onMonthChange(month.minusMonths(1)) },
                modifier = Modifier.width(48.dp).semantics { contentDescription = "Mese precedente" },
                enabled = !busy && month > YearMonth.of(1, 1), contentPadding = PaddingValues(0.dp)) { Text("<") }
            Text(label, modifier = Modifier.padding(top = 12.dp), fontWeight = FontWeight.Bold)
            TextButton(onClick = { onMonthChange(month.plusMonths(1)) },
                modifier = Modifier.width(48.dp).semantics { contentDescription = "Mese successivo" },
                enabled = !busy && month < YearMonth.of(9999, 12), contentPadding = PaddingValues(0.dp)) { Text(">") }
        }
        Row(Modifier.fillMaxWidth()) {
            listOf("L", "M", "M", "G", "V", "S", "D").forEach {
                Text(it, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            }
        }
        cells.chunked(7).forEach { week ->
            Row(Modifier.fillMaxWidth()) {
                week.forEach { date ->
                    if (date == null) Spacer(Modifier.weight(1f).height(40.dp))
                    else TextButton(onClick = { onDaySelect(date) }, enabled = !busy,
                        modifier = Modifier.weight(1f).height(40.dp).semantics {
                            contentDescription = "Seleziona ${date}"
                        },
                        contentPadding = PaddingValues(0.dp),
                        colors = ButtonDefaults.textButtonColors(
                            containerColor = if (date == selectedDay) MaterialTheme.colorScheme.primaryContainer
                            else MaterialTheme.colorScheme.surface
                        )) { Text(date.dayOfMonth.toString()) }
                }
            }
        }
    }
}

@Composable
private fun CalendarBlockDialog(users: List<JsonObject>, busy: Boolean, onDismiss: () -> Unit, onSave: (JsonObject) -> Unit) {
    var start by rememberSaveable { mutableStateOf(LocalDate.now().toString()) }
    var end by rememberSaveable { mutableStateOf(LocalDate.now().toString()) }
    var reason by rememberSaveable { mutableStateOf("") }
    var all by rememberSaveable { mutableStateOf(true) }
    var allDay by rememberSaveable { mutableStateOf(true) }
    var from by rememberSaveable { mutableStateOf("08:00") }
    var until by rememberSaveable { mutableStateOf("12:00") }
    var selected by rememberSaveable { mutableStateOf(emptyList<String>()) }
    var error by rememberSaveable { mutableStateOf<String?>(null) }
    AlertDialog(onDismissRequest = { if (!busy) onDismiss() }, title = { Text("Nuovo blocco") },
        text = {
            Column(Modifier.heightIn(max = 450.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(start, { start = it }, label = { Text("Dal (AAAA-MM-GG)") }, enabled = !busy, singleLine = true)
                OutlinedTextField(end, { end = it }, label = { Text("Al (AAAA-MM-GG)") }, enabled = !busy, singleLine = true)
                OutlinedTextField(reason, { if (it.length <= 500) reason = it }, label = { Text("Motivo (facoltativo)") }, enabled = !busy)
                Row(Modifier.fillMaxWidth().clickable(enabled = !busy) { allDay = !allDay }) {
                    Checkbox(allDay, onCheckedChange = { allDay = it }, enabled = !busy); Text("Tutto il giorno")
                }
                if (!allDay) {
                    OutlinedTextField(from, { from = it }, label = { Text("Dalle (HH:MM)") }, enabled = !busy, singleLine = true)
                    OutlinedTextField(until, { until = it }, label = { Text("Alle (HH:MM)") }, enabled = !busy, singleLine = true)
                }
                Row(Modifier.fillMaxWidth().clickable(enabled = !busy) { all = !all }) {
                    Checkbox(all, onCheckedChange = { all = it }, enabled = !busy); Text("Tutti i dipendenti")
                }
                if (!all) users.forEach { user ->
                    val id = user.text("id")
                    Row(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                        selected = if (id in selected) selected - id else selected + id
                    }) {
                        Checkbox(id in selected, onCheckedChange = {
                            selected = if (it) selected + id else selected - id
                        }, enabled = !busy)
                        Text("${user.text("nome")} ${user.text("cognome")} (${user.text("ruolo")})")
                    }
                }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy, onClick = {
                error = when {
                    !calendarDatesValid(start, end) -> "Inserire date valide e in ordine."
                    !allDay && !calendarTimesValid(from, until) -> "Inserire un intervallo orario valido."
                    !all && selected.isEmpty() -> "Selezionare almeno un dipendente."
                    else -> null
                }
                if (error == null) onSave(buildJsonObject {
                    put("data_inizio", start); put("data_fine", end); put("motivo", reason)
                    put("colore", "#ef4444")
                    put("user_ids", if (all) JsonNull else JsonArray(selected.map(::JsonPrimitive)))
                    put("ora_inizio", if (allDay) JsonNull else JsonPrimitive(from))
                    put("ora_fine", if (allDay) JsonNull else JsonPrimitive(until))
                })
            }) { Text("Salva") }
        },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("Annulla") } })
}
