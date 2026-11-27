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
import java.util.UUID

private val vehicleFields = listOf(
    "nome" to "Nome *", "targa" to "Targa *", "marca" to "Marca", "modello" to "Modello",
    "km_attuali" to "Km attuali", "data_scadenza_assicurazione" to "Scadenza assicurazione",
    "data_scadenza_revisione" to "Scadenza revisione", "data_scadenza_bollo" to "Scadenza bollo",
    "ultimo_tagliando_km" to "Ultimo tagliando (km)", "data_ultimo_tagliando" to "Data ultimo tagliando",
    "prossimo_tagliando_km" to "Prossimo tagliando (km)", "data_ultima_revisione" to "Data ultima revisione",
    "data_inizio_noleggio" to "Inizio noleggio", "data_fine_noleggio" to "Fine noleggio",
    "azienda_noleggio" to "Azienda noleggio", "costo_giornaliero" to "Costo giornaliero",
    "note_noleggio" to "Note noleggio"
)

@Composable
internal fun VehicleForm(original: JsonObject?, busy: Boolean, serverError: String?,
                         onDismiss: () -> Unit, onSave: (JsonObject) -> Unit) {
    val id = rememberSaveable { original?.text("id") ?: UUID.randomUUID().toString() }
    var values by rememberSaveable {
        mutableStateOf(vehicleFields.associate { (key, _) -> key to original?.text(key).orEmpty() })
    }
    var ownership by rememberSaveable { mutableStateOf(original?.text("proprieta")?.ifBlank { "aziendale" } ?: "aziendale") }
    var type by rememberSaveable { mutableStateOf(original?.text("tipo")?.lowercase()?.ifBlank { "furgone" } ?: "furgone") }
    var error by rememberSaveable { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text(if (original == null) "Nuovo mezzo" else "Modifica mezzo") },
        text = {
            Column(Modifier.heightIn(max = 460.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (original == null) ChoiceField("Proprieta", ownership, listOf("aziendale", "noleggio"), !busy) { ownership = it }
                else Text("Proprieta: $ownership · Stato invariato: ${original.text("stato")}")
                ChoiceField("Tipo", type, listOf("furgone", "auto", "van", "camion", "piattaforma_aerea"), !busy) { type = it }
                Text("Date nel formato AAAA-MM-GG. Costi in euro con punto decimale.")
                vehicleFields.forEachIndexed { index, (key, label) ->
                    if (index < 12 || ownership == "noleggio") OutlinedTextField(
                        value = values[key].orEmpty(),
                        onValueChange = { values = values + (key to it) },
                        label = { Text(label) }, enabled = !busy, modifier = Modifier.fillMaxWidth(),
                        singleLine = key != "note_noleggio"
                    )
                }

                if (original == null) Text("Se la risposta si interrompe, aggiorna la flotta prima di creare un nuovo mezzo.")
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            TextButton(enabled = !busy, onClick = {
                error = if (values["nome"].isNullOrBlank() || values["targa"].isNullOrBlank())
                    "Nome e targa sono obbligatori." else null
                if (error == null) onSave(buildJsonObject {
                    put("id", id); put("creating", original == null)
                    if (original != null) put("expected_updated_at", original["updated_at"] ?: JsonNull)
                    put("vehicle", buildJsonObject {
                        vehicleFields.forEach { (key, _) -> put(key, values[key].orEmpty()) }
                        put("proprieta", ownership); put("tipo", type)
                    })
                })
            }) { Text("Salva") }
        },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("Annulla") } }
    )
}

@Composable
internal fun VehicleAssignmentForm(original: JsonObject, busy: Boolean, serverError: String?,
                                   onDismiss: () -> Unit, onSave: (JsonObject) -> Unit) {
    var start by rememberSaveable { mutableStateOf(original.text("data_inizio")) }
    var end by rememberSaveable { mutableStateOf(original.text("data_fine")) }
    var startTime by rememberSaveable { mutableStateOf(original.text("ora_inizio")) }
    var endTime by rememberSaveable { mutableStateOf(original.text("ora_fine")) }
    var state by rememberSaveable { mutableStateOf(original.text("stato")) }
    var note by rememberSaveable { mutableStateOf(original.text("note")) }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text("Modifica assegnazione") },
        text = {
            Column(Modifier.heightIn(max = 460.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Date AAAA-MM-GG; orari HH:MM o HH:MM:SS.")
                OutlinedTextField(start, { start = it }, label = { Text("Data inizio") }, enabled = !busy)
                OutlinedTextField(startTime, { startTime = it }, label = { Text("Ora inizio") }, enabled = !busy)
                OutlinedTextField(end, { end = it }, label = { Text("Data fine") }, enabled = !busy)
                OutlinedTextField(endTime, { endTime = it }, label = { Text("Ora fine") }, enabled = !busy)
                ChoiceField("Stato", state, listOf("attiva", "completata", "annullata"), !busy) { state = it }
                OutlinedTextField(note, { if (it.length <= 10000) note = it }, label = { Text("Note") }, enabled = !busy)
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = { TextButton(enabled = !busy, onClick = {
            onSave(buildJsonObject {
                put("id", original.text("id")); put("expected_updated_at", original["updated_at"] ?: JsonNull)
                put("data_inizio", start); put("data_fine", end); put("ora_inizio", startTime)
                put("ora_fine", endTime); put("stato", state); put("note", note)
            })
        }) { Text("Salva") } },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("Annulla") } }
    )
}
