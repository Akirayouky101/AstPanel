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
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

private val maintenanceFields = listOf(
    "data_intervento" to "Data intervento *", "descrizione" to "Descrizione *",
    "km_intervento" to "Km intervento", "prossima_manutenzione_km" to "Prossima manutenzione (km)",
    "officina" to "Officina", "referente" to "Referente", "telefono_officina" to "Telefono officina",
    "costo_manodopera" to "Costo manodopera", "costo_ricambi" to "Costo ricambi",
    "costo_totale" to "Costo totale *", "numero_fattura" to "Numero fattura",
    "prossima_manutenzione_data" to "Data prossima manutenzione", "note" to "Note"
)

@Composable
internal fun VehicleMaintenanceForm(vehicleId: String, busy: Boolean, serverError: String?,
                                    onDismiss: () -> Unit, onSave: (JsonObject) -> Unit) {
    val id = rememberSaveable { UUID.randomUUID().toString() }
    val today = remember { LocalDate.now(ZoneId.of("Europe/Rome")).toString() }
    var type by rememberSaveable { mutableStateOf("tagliando") }
    var values by rememberSaveable {
        mutableStateOf(maintenanceFields.associate { (key, _) -> key to if (key == "data_intervento") today else "" })
    }
    var error by rememberSaveable { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text("Registra manutenzione") },
        text = {
            Column(Modifier.heightIn(max = 460.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                ChoiceField("Tipo", type, listOf("tagliando", "revisione", "riparazione", "pneumatici", "altro"), !busy) { type = it }
                Text("Date AAAA-MM-GG; costi in euro con punto decimale.")
                maintenanceFields.forEach { (key, label) ->
                    OutlinedTextField(values[key].orEmpty(), { values = values + (key to it) },
                        label = { Text(label) }, enabled = !busy, modifier = Modifier.fillMaxWidth(),
                        singleLine = key !in listOf("descrizione", "note"))
                }
                Text("Se la risposta si interrompe, aggiorna il dettaglio prima di registrare una nuova manutenzione.")
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = { TextButton(enabled = !busy, onClick = {
            error = if (values["descrizione"].isNullOrBlank() || values["costo_totale"].isNullOrBlank())
                "Descrizione e costo totale sono obbligatori." else null
            if (error == null) onSave(buildJsonObject {
                put("id", id); put("vehicle_id", vehicleId); put("tipo", type)
                maintenanceFields.forEach { (key, _) -> put(key, values[key].orEmpty()) }
            })
        }) { Text("Salva") } },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("Annulla") } }
    )
}
