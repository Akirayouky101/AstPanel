package it.zgimpianti.amministratori

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.*

@Composable
internal fun EditHoursDialog(record: JsonObject, busy: Boolean, serverError: String?,
                             onDismiss: () -> Unit, onSave: (JsonObject) -> Unit) {
    val id = record.text("id")
    var day by rememberSaveable(id) { mutableStateOf(record.text("data")) }
    var exitDay by rememberSaveable(id) { mutableStateOf(record.text("data_uscita")) }
    var entry by rememberSaveable(id) { mutableStateOf(record.text("ora_ingresso").take(5)) }
    var exit by rememberSaveable(id) { mutableStateOf(record.text("ora_uscita").take(5)) }
    var breakStart by rememberSaveable(id) { mutableStateOf(record.text("pausa_inizio").take(5)) }
    var breakEnd by rememberSaveable(id) { mutableStateOf(record.text("pausa_fine").take(5)) }
    var removeBreak by rememberSaveable(id) { mutableStateOf(false) }
    var type by rememberSaveable(id) { mutableStateOf(record.text("tipo")) }
    var note by rememberSaveable(id) { mutableStateOf(record.text("note")) }
    var reason by rememberSaveable(id) { mutableStateOf("") }
    var error by rememberSaveable(id) { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text("Proponi modifica timbratura") },
        text = {
            Column(Modifier.heightIn(max = 460.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(day, { day = it }, label = { Text("Data ingresso (AAAA-MM-GG)") }, enabled = !busy)
                OutlinedTextField(entry, { entry = it }, label = { Text("Ingresso (HH:MM)") }, enabled = !busy)
                OutlinedTextField(exit, { exit = it; if (it.isBlank()) exitDay = "" }, label = { Text("Uscita (HH:MM)") }, enabled = !busy)
                if (exit.isNotBlank()) OutlinedTextField(exitDay, { exitDay = it },
                    label = { Text("Data uscita (facoltativa)") }, enabled = !busy)
                OutlinedTextField(breakStart, { breakStart = it; removeBreak = false }, label = { Text("Inizio pausa (HH:MM)") }, enabled = !busy)
                OutlinedTextField(breakEnd, { breakEnd = it; removeBreak = false }, label = { Text("Fine pausa (HH:MM)") }, enabled = !busy)
                TextButton(enabled = !busy, onClick = { breakStart = ""; breakEnd = ""; removeBreak = true }) { Text("Rimuovi pausa") }
                if (removeBreak) Text("La pausa e l'eventuale durata storica saranno rimosse.")
                ChoiceField("Tipo", type, listOf("normale", "straordinario", "permesso", "ferie", "malattia", "trasferta"), !busy) { type = it }
                OutlinedTextField(note, { if (it.length <= 2000) note = it }, label = { Text("Note") }, enabled = !busy)
                OutlinedTextField(reason, { if (it.length <= 500) reason = it }, label = { Text("Motivo modifica") }, enabled = !busy)
                Text("Gli orari originali restano validi fino all'accettazione del dipendente. Se la risposta si interrompe, verifica prima di riprovare.")
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = { TextButton(enabled = !busy, onClick = {
            val time = Regex("^(?:[01]\\d|2[0-3]):[0-5]\\d$")
            error = when {
                !calendarDatesValid(day, day) || (exitDay.isNotBlank() && !calendarDatesValid(day, exitDay)) -> "Inserire date valide e in ordine."
                listOf(entry, exit, breakStart, breakEnd).any { it.isNotBlank() && !it.matches(time) } -> "Inserire orari validi."
                exit.isNotBlank() && entry.isBlank() -> "Inserire l'ingresso prima dell'uscita."
                breakEnd.isNotBlank() && breakStart.isBlank() -> "Inserire prima l'inizio pausa."
                reason.isBlank() -> "Inserire il motivo della modifica."
                else -> null
            }
            if (error == null) onSave(buildJsonObject {
                put("id", id); put("expected_updated_at", record["updated_at"] ?: JsonNull)
                put("data", day); put("data_uscita", exitDay); put("ora_ingresso", entry); put("ora_uscita", exit)
                put("pausa_inizio", breakStart); put("pausa_fine", breakEnd); put("remove_break", removeBreak)
                put("tipo", type); put("note", note); put("motivo", reason)
            })
        }) { Text("Invia proposta") } },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("Annulla") } }
    )
}
