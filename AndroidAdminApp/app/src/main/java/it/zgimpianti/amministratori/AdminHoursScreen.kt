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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import it.zgimpianti.attendance.AttendanceHoursBreakdown
import it.zgimpianti.attendance.AttendanceHoursRow
import it.zgimpianti.attendance.attendanceHoursBreakdown
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale
import java.util.UUID
import kotlin.math.roundToInt

internal fun hoursLabel(hours: Double): String {
    val minutes = (hours * 60).roundToInt()
    return "${minutes / 60}h ${minutes % 60}m"
}

internal fun hoursEmployeeName(id: String, users: List<JsonObject>): String {
    val user = users.find { it.text("id") == id }
    return user?.let { "${it.text("nome")} ${it.text("cognome")}".trim() }.orEmpty().ifBlank { "Utente non disponibile" }
}

internal fun filterHours(records: List<JsonObject>, users: List<JsonObject>, search: String, type: String, status: String): List<JsonObject> =
    records.filter { row ->
        val name = hoursEmployeeName(row.text("user_id"), users)
        name.contains(search.trim(), true) &&
            (type.isBlank() || row.text("tipo") == type) &&
            (status.isBlank() || row.text("stato") == status)
    }

    private fun JsonObject.toAttendanceHoursRow() = AttendanceHoursRow(
        userId = text("user_id"),
        day = text("giorno"),
        shiftDay = text("data").ifBlank { text("giorno") },
        entry = text("ora_ingresso"),
        exit = text("ora_uscita"),
        exitDay = text("data_uscita"),
        startedAt = text("ingresso_at"),
        endedAt = text("uscita_at"),
        breakStart = text("pausa_inizio"),
        breakEnd = text("pausa_fine"),
        breakMinutes = text("pausa_minuti").toIntOrNull() ?: 0,
        breakStartedAt = text("pausa_inizio_at"),
        breakEndedAt = text("pausa_fine_at"),
        calculationVersion = text("calcolo_versione").toIntOrNull() ?: 1,
        hours = text("ore_giornaliere").toDoubleOrNull() ?: 0.0
    )

    internal fun adminHoursBreakdown(rows: List<JsonObject>): AttendanceHoursBreakdown =
        attendanceHoursBreakdown(rows.map(JsonObject::toAttendanceHoursRow))

internal fun hoursCsv(rows: List<JsonObject>, users: List<JsonObject>, search: String, type: String, status: String): String {
    val byId = users.associateBy { it.text("id") }
    fun numeric(row: JsonObject, key: String): Double? {
        val raw = row[key] ?: error("Valore orario mancante.")
        if (raw is JsonNull) return null
        val value = (raw as? JsonPrimitive)?.contentOrNull?.toDoubleOrNull()
        check(value != null && value.isFinite()) { "Valore orario non valido." }
        return value
    }
    val headers = listOf("Dipendente", "Ruolo", "Data", "Tipo", "Ingresso", "Uscita", "Ore lavorate",
        "Ore ordinarie giorno", "Ore straordinarie giorno", "Ore festive giorno",
        "Ore notturne 22-06", "Notturne festive", "Stato calcolo fasce", "Stato", "Note")
    val lines = filterHours(rows, users, search, type, status).map { row ->
        fun formatted(key: String) = numeric(row, key)?.let { String.format(Locale.ROOT, "%.2f", it) }.orEmpty()
        val user = byId[row.text("user_id")]
        listOf(hoursEmployeeName(row.text("user_id"), users), user?.text("ruolo").orEmpty(), row.text("data"),
            row.text("tipo"), row.text("ingresso"), row.text("uscita"),
            numeric(row, "ore")?.let { String.format(Locale.ROOT, "%.2f", it) }.orEmpty(),
            formatted("ore_ordinarie_giorno"), formatted("ore_straordinarie_giorno"),
            formatted("ore_festive_giorno"), formatted("ore_notturne_giorno"),
            formatted("ore_notturne_festive"), row.text("stato_calcolo_fasce"),
            row.text("stato"), row.text("note"))
    }
    return "\uFEFF" + (listOf(headers) + lines).joinToString("\r\n") { row -> row.joinToString(",") { csvCell(it) } } + "\r\n"
}

internal fun hoursLiveLabel(item: JsonObject): String {
    val row = item["row"] as? JsonObject
    val absence = item["absence"] as? JsonObject
    return when {
        absence != null -> "${absence.text("tipo")} · fino al ${absence.text("data_fine")}" +
            if ((item["openCount"] as? JsonPrimitive)?.intOrNull.orZero() > 0) " · turno aperto da verificare" else ""
        row == null || row.text("ora_ingresso").isBlank() -> "Fuori sede"
        item["needsReview"] == JsonPrimitive(true) -> "Turno aperto da verificare"
        row.text("ora_uscita").isBlank() && row.text("pausa_inizio").isNotBlank() && row.text("pausa_fine").isBlank() -> "In pausa"
        row.text("ora_uscita").isBlank() -> "Al lavoro · ${row.text("data")} " +
            (item.text("elapsed").toDoubleOrNull()?.let(::hoursLabel) ?: "durata non disponibile")
        else -> "Turno concluso"
    }
}

private fun Int?.orZero() = this ?: 0

private fun hourState(state: String) = when (state) {
    "approved" -> "Approvata"
    "pending" -> "In attesa"
    "rejected" -> "Rifiutata"
    else -> state
}

@Composable
internal fun AdminHoursScreen(data: JsonObject, loadedStart: String, loadedEnd: String, busy: Boolean,
                              load: (String, String) -> Unit,
                              decide: (JsonObject, String, String, () -> Unit) -> Unit,
                              create: (JsonObject, () -> Unit) -> Unit,
                              history: (JsonObject, (JsonArray) -> Unit) -> Unit,
                              delete: (JsonObject, String, () -> Unit) -> Unit, serverError: String? = null,
                              export: (String, String, String, String, String) -> Unit = { _, _, _, _, _ -> },
                              live: JsonObject? = null, refreshLive: () -> Unit = {},
                              stale: Boolean = false, edit: (JsonObject, () -> Unit) -> Unit = { _, _ -> },
                              share: (String, String, String, String, String) -> Unit = { _, _, _, _, _ -> }) {
    val users = data.wkRows("users")
    val pending = data.wkRows("pending")
    val records = data.wkRows("records")
    val daily = data.wkRows("daily")
    var start by rememberSaveable(loadedStart) { mutableStateOf(loadedStart) }
    var end by rememberSaveable(loadedEnd) { mutableStateOf(loadedEnd) }
    var search by rememberSaveable { mutableStateOf("") }
    var type by rememberSaveable { mutableStateOf("") }
    var state by rememberSaveable { mutableStateOf("") }
    var error by rememberSaveable { mutableStateOf<String?>(null) }
    var selected by remember { mutableStateOf<JsonObject?>(null) }
    var decision by remember { mutableStateOf<String?>(null) }
    var reason by rememberSaveable { mutableStateOf("") }
    var creating by rememberSaveable { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }
    var sharing by rememberSaveable { mutableStateOf(false) }
    var changes by remember { mutableStateOf<JsonArray?>(null) }
    val visible = filterHours(records, users, search, type, state)
    val summary = daily.filter { row ->
        row.text("stato") == "approved" &&
            hoursEmployeeName(row.text("user_id"), users).contains(search.trim(), ignoreCase = true)
    }
    val totals = summary.groupBy { it.text("user_id") }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            AdminHeading("Orari e timbrature", "Registro, riepiloghi e approvazioni.")
            Text("Funzioni parziali: invio automatico dei resoconti non ancora disponibile.")
            Text("Stato live · aggiornamento ogni 60 secondi", fontWeight = FontWeight.Bold)
            TextButton(onClick = refreshLive, enabled = !busy) { Text("Aggiorna stato live") }
            if (live == null) Text("Stato live non disponibile o in aggiornamento.")
            else {
                Text("Aggiornato: ${live.text("updated_at")}")
                val employees = live.wkRows("employees")
                if (employees.isEmpty()) Text("Nessun dipendente trovato.")
                employees.forEach { item ->
                    val employee = item["user"] as? JsonObject
                    Text("${employee?.text("nome").orEmpty()} ${employee?.text("cognome").orEmpty()} · ${hoursLiveLabel(item)}")
                    val count = (item["openCount"] as? JsonPrimitive)?.intOrNull.orZero()
                    if (count > 1) Text("$count turni aperti: visualizzato il piu recente, verificare.")
                }
            }
            TextButton(onClick = { creating = true }, enabled = !busy) { Text("Nuova timbratura") }
            TextButton(onClick = { export(loadedStart, loadedEnd, search, type, state) }, enabled = !busy) { Text("Esporta CSV del periodo") }
            TextButton(onClick = { sharing = true }, enabled = !busy) { Text("Condividi resoconto CSV") }
            Text("Il CSV usa il periodo applicato e i filtri correnti; esclude le timbrature rifiutate.")
            OutlinedTextField(start, { start = it }, label = { Text("Dal (AAAA-MM-GG)") }, enabled = !busy, singleLine = true)
            OutlinedTextField(end, { end = it }, label = { Text("Al (AAAA-MM-GG)") }, enabled = !busy, singleLine = true)
            TextButton(enabled = !busy, onClick = {
                if (calendarDatesValid(start, end)) { error = null; load(start, end) }
                else error = "Inserire date valide e in ordine."
            }) { Text("Applica periodo") }
            error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            OutlinedTextField(search, { search = it }, label = { Text("Cerca dipendente") },
                enabled = !busy, singleLine = true, modifier = Modifier.fillMaxWidth())
            ChoiceField("Tipo", type, listOf("", "normale", "straordinario", "permesso", "ferie", "malattia", "trasferta"), !busy) { type = it }
            val states = listOf("", "approved", "pending", "rejected")
            ChoiceField("Stato", hourState(state), states.map(::hourState), !busy) { label ->
                state = states.first { hourState(it) == label }
            }
            Text("${pending.size} approvazioni in attesa, anche fuori dal periodo", fontWeight = FontWeight.Bold)
        }
        if (pending.isEmpty()) item { Text("Nessuna approvazione in attesa.") }
        items(pending, key = { "pending-${it.text("id")}" }) { record ->
            HoursCard(record, users, busy) { selected = record; decision = null; reason = "" }
        }
        item {
            Text("Riepilogo approvato · $loadedStart - $loadedEnd", fontWeight = FontWeight.Bold)
            if (stale) Text("Riepilogo non aggiornato: ricaricare il periodo.", color = MaterialTheme.colorScheme.error)
            else if (totals.isEmpty()) Text("Nessuna ora approvata nel periodo.")
        }
        (if (stale) emptyList() else totals.toList()).sortedBy { hoursEmployeeName(it.first, users) }.forEach { (id, rows) ->
            item(key = "total-$id") {
                val complete = rows.mapNotNull { it.text("ore_giornaliere").toDoubleOrNull() }
                val missing = rows.count { it.text("ora_ingresso").isNotBlank() && it.text("ore_giornaliere").toDoubleOrNull() == null }
                val breakdown = adminHoursBreakdown(rows)
                Column {
                    Text("${hoursEmployeeName(id, users)} · ${hoursLabel(complete.sum())}")
                    Text("Ordinarie ${hoursLabel(breakdown.ordinary)} · Straordinarie ${hoursLabel(breakdown.overtime)}")
                    Text("Festive ${hoursLabel(breakdown.festive)} · Notturne ${hoursLabel(breakdown.night)}")
                    Text("Di cui notturne festive ${hoursLabel(breakdown.festiveNight)}, già comprese nelle festive.")
                    if (breakdown.unverifiedRows > 0) {
                        Text("${hoursLabel(breakdown.unverifiedHours)} in ${breakdown.unverifiedRows} intervalli da verificare.")
                    }
                    Text("Ferie ${rows.count { it.text("tipo") == "ferie" }} · Permessi ${rows.count { it.text("tipo") == "permesso" }}")
                    if (missing > 0) Text("$missing turni senza ore calcolate")
                }
            }
        }
        item { Text("Registro · ${visible.size}", fontWeight = FontWeight.Bold) }
        if (visible.isEmpty()) item { Text("Nessuna timbratura nel periodo.") }
        items(visible, key = { "record-${it.text("id")}" }) { record ->
            HoursCard(record, users, busy) { selected = record; decision = null; reason = "" }
        }
    }
    if (sharing) AlertDialog(
        onDismissRequest = { if (!busy) sharing = false },
        title = { Text("Condividere il resoconto?") },
        text = { Text("Il CSV contiene dati delle timbrature e sara affidato all'app che scegli. Seleziona un destinatario e invia dall'app scelta; l'invio non viene confermato qui.") },
        confirmButton = { TextButton(enabled = !busy, onClick = {
            sharing = false
            share(loadedStart, loadedEnd, search, type, state)
        }) { Text("Scegli app") } },
        dismissButton = { TextButton(enabled = !busy, onClick = { sharing = false }) { Text("Annulla") } }
    )
    selected?.let { record ->
        if (editing) {
            EditHoursDialog(record, busy, serverError, onDismiss = { editing = false }) { fields ->
                edit(fields) { editing = false; selected = null }
            }
        } else if (deleting) {
            AlertDialog(onDismissRequest = { if (!busy) deleting = false },
                title = { Text("Proporre l'eliminazione?") },
                text = { Column {
                    Text("${hoursEmployeeName(record.text("user_id"), users)} · ${record.text("data")}")
                    Text("La timbratura resta valida fino all'accettazione del dipendente. Lo storico viene conservato.")
                    OutlinedTextField(reason, { if (it.length <= 500) reason = it },
                        label = { Text("Motivo obbligatorio") }, enabled = !busy)
                    serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                } },
                confirmButton = { TextButton(enabled = !busy && reason.isNotBlank(), onClick = {
                    delete(record, reason.trim()) { deleting = false; selected = null; changes = null; reason = "" }
                }) { Text("Invia proposta") } },
                dismissButton = { TextButton(enabled = !busy, onClick = { deleting = false }) { Text("Annulla") } })
        } else if (changes != null) {
            AlertDialog(onDismissRequest = { changes = null }, title = { Text("Storico modifiche") },
                text = { Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (changes!!.isEmpty()) Text("Nessuna modifica registrata.")
                    changes!!.forEach { element ->
                        val change = element as? JsonObject ?: error("Risposta storico non valida.")
                        Text("${change.text("campo_modificato")} · ${change.text("created_at")}", fontWeight = FontWeight.SemiBold)
                        Text("${change.text("valore_vecchio").ifBlank { "Vuoto" }} → ${change.text("valore_nuovo").ifBlank { "Vuoto" }}")
                        Text("${hoursEmployeeName(change.text("modificato_da"), users)} · ${change.text("motivo")}")
                    }
                } },
                confirmButton = { TextButton(onClick = { changes = null }) { Text("Chiudi") } })
        } else if (decision == null) {
            AlertDialog(onDismissRequest = { if (!busy) selected = null },
                title = { Text(hoursEmployeeName(record.text("user_id"), users)) },
                text = {
                    Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("${record.text("data")} · ${record.text("tipo")} · ${hourState(record.text("stato"))}")
                        Text("Ingresso: ${record.text("ora_ingresso").take(5).ifBlank { "--:--" }}")
                        val exitDate = record.text("data_uscita").takeIf { it.isNotBlank() && it != record.text("data") }
                        Text("Uscita: ${record.text("ora_uscita").take(5).ifBlank { "--:--" }}${exitDate?.let { " ($it)" }.orEmpty()}")
                        record.text("ore_lavorate").toDoubleOrNull()?.let { Text("Ore turno: ${hoursLabel(it)}") }
                        if (record.text("note").isNotBlank()) Text("Note: ${record.text("note")}")
                        if (record.text("rejection_reason").isNotBlank()) Text("Motivo rifiuto: ${record.text("rejection_reason")}")
                        TextButton(onClick = { history(record) { changes = it } }, enabled = !busy) { Text("Storico modifiche") }
                        TextButton(onClick = { editing = true }, enabled = !busy) { Text("Proponi modifica") }
                        TextButton(onClick = { reason = ""; deleting = true }, enabled = !busy) { Text("Proponi eliminazione") }
                        serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                    }
                },
                confirmButton = {
                    if (record.text("stato") == "pending") Row {
                        TextButton(onClick = { decision = "approved" }, enabled = !busy) { Text("Approva") }
                        TextButton(onClick = { decision = "rejected" }, enabled = !busy) { Text("Rifiuta") }
                    }
                },
                dismissButton = { TextButton(onClick = { selected = null }, enabled = !busy) { Text("Chiudi") } })
        } else {
            val chosen = decision!!
            AlertDialog(onDismissRequest = { if (!busy) decision = null },
                title = { Text(if (chosen == "approved") "Proporre l'approvazione?" else "Proporre il rifiuto?") },
                text = { Column {
                    if (chosen == "rejected") OutlinedTextField(reason, { if (it.length <= 500) reason = it },
                        label = { Text("Motivo (facoltativo)") }, enabled = !busy)
                    else Text("La decisione sarà applicata dopo l'accettazione del dipendente.")
                    serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                } },
                confirmButton = { TextButton(onClick = {
                    decide(record, chosen, reason) { selected = null; decision = null; reason = "" }
                }, enabled = !busy) { Text("Invia proposta") } },
                dismissButton = { TextButton(onClick = { decision = null }, enabled = !busy) { Text("Annulla") } })
        }
    }
    if (creating) ManualHoursDialog(users, busy, serverError, onDismiss = { creating = false }) { fields ->
        create(fields) { creating = false }
    }
}

@Composable
private fun ManualHoursDialog(users: List<JsonObject>, busy: Boolean, serverError: String?,
                              onDismiss: () -> Unit, onSave: (JsonObject) -> Unit) {
    val today = remember { LocalDate.now(ZoneId.of("Europe/Rome")).toString() }
    val id = rememberSaveable { UUID.randomUUID().toString() }
    var user by rememberSaveable { mutableStateOf("") }
    var day by rememberSaveable { mutableStateOf(today) }
    var exitDay by rememberSaveable { mutableStateOf("") }
    var entry by rememberSaveable { mutableStateOf("") }
    var exit by rememberSaveable { mutableStateOf("") }
    var type by rememberSaveable { mutableStateOf("normale") }
    var reason by rememberSaveable { mutableStateOf("") }
    var note by rememberSaveable { mutableStateOf("") }
    var error by rememberSaveable { mutableStateOf<String?>(null) }
    AlertDialog(onDismissRequest = { if (!busy) onDismiss() }, title = { Text("Nuova timbratura") },
        text = {
            Column(Modifier.heightIn(max = 460.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Dipendente", fontWeight = FontWeight.Bold)
                users.forEach { employee ->
                    val employeeId = employee.text("id")
                    Row(Modifier.fillMaxWidth().clickable(enabled = !busy) { user = employeeId }) {
                        RadioButton(selected = user == employeeId, onClick = { user = employeeId }, enabled = !busy)
                        Text(hoursEmployeeName(employeeId, users))
                    }
                }
                OutlinedTextField(day, { day = it }, label = { Text("Data ingresso (AAAA-MM-GG)") }, enabled = !busy, singleLine = true)
                OutlinedTextField(entry, { entry = it }, label = { Text("Ingresso (HH:MM)") }, enabled = !busy, singleLine = true)
                OutlinedTextField(exit, { exit = it; if (it.isBlank()) exitDay = "" }, label = { Text("Uscita (HH:MM, facoltativa)") }, enabled = !busy, singleLine = true)
                if (exit.isNotBlank()) OutlinedTextField(exitDay, { exitDay = it },
                    label = { Text("Data uscita (facoltativa)") }, enabled = !busy, singleLine = true)
                Text("Se l'uscita e precedente all'ingresso, viene considerata il giorno successivo.")
                Text("Se il salvataggio si interrompe, aggiorna il registro prima di creare una nuova timbratura.")
                ChoiceField("Tipo", type, listOf("normale", "straordinario", "permesso", "ferie", "malattia", "trasferta"), !busy) { type = it }
                OutlinedTextField(reason, { if (it.length <= 500) reason = it }, label = { Text("Motivo inserimento") }, enabled = !busy)
                OutlinedTextField(note, { if (it.length <= 2000) note = it }, label = { Text("Note (facoltative)") }, enabled = !busy)
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy, onClick = {
                val time = Regex("^(?:[01]\\d|2[0-3]):[0-5]\\d$")
                error = when {
                    user.isBlank() -> "Selezionare un dipendente."
                    !calendarDatesValid(day, day) || (exitDay.isNotBlank() && !calendarDatesValid(day, exitDay)) -> "Inserire date valide e in ordine."
                    !entry.matches(time) || (exit.isNotBlank() && !exit.matches(time)) -> "Inserire orari validi."
                    reason.isBlank() -> "Inserire il motivo dell'inserimento."
                    else -> null
                }
                if (error == null) onSave(buildJsonObject {
                    put("id", id); put("user_id", user); put("data", day); put("data_uscita", exitDay)
                    put("ora_ingresso", entry); put("ora_uscita", exit); put("tipo", type)
                    put("motivo", reason); put("note", note)
                })
            }) { Text("Salva") }
        },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("Annulla") } })
}

@Composable
private fun HoursCard(record: JsonObject, users: List<JsonObject>, busy: Boolean, onClick: () -> Unit) {
    Surface(Modifier.fillMaxWidth().clickable(enabled = !busy, onClick = onClick), tonalElevation = 2.dp) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(hoursEmployeeName(record.text("user_id"), users), fontWeight = FontWeight.SemiBold)
            Text("${record.text("data")} · ${record.text("tipo")} · ${hourState(record.text("stato"))}")
            Text("${record.text("ora_ingresso").take(5).ifBlank { "--:--" }} - ${record.text("ora_uscita").take(5).ifBlank { "--:--" }}")
        }
    }
}
