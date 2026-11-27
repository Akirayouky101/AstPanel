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
import kotlinx.serialization.json.*

internal fun filterVehicles(vehicles: List<JsonObject>, query: String, ownership: String, status: String): List<JsonObject> =
    vehicles.filter { vehicle ->
        "${vehicle.text("nome")} ${vehicle.text("targa")} ${vehicle.text("marca")} ${vehicle.text("modello")}"
            .contains(query.trim(), ignoreCase = true) &&
            (ownership.isBlank() || vehicle.text("proprieta") == ownership) &&
            (status.isBlank() || vehicle.text("stato") == status)
    }

@Composable
internal fun AdminVehiclesScreen(data: JsonObject, busy: Boolean, serverError: String?, refresh: () -> Unit,
                                  detail: (String, (JsonObject) -> Unit) -> Unit,
                                  complete: (JsonObject, () -> Unit) -> Unit,
                                  save: (JsonObject, () -> Unit) -> Unit,
                                  editAssignment: (JsonObject, () -> Unit) -> Unit,
                                  addMaintenance: (JsonObject, (JsonObject) -> Unit, (JsonObject) -> Unit) -> Unit,
                                  openDocument: (String, String) -> Unit) {
    val vehicles = data.wkRows("vehicles")
    val assignments = data.wkRows("assignments")
    val users = data.wkRows("users")
    var query by rememberSaveable { mutableStateOf("") }
    var ownership by rememberSaveable { mutableStateOf("") }
    var status by rememberSaveable { mutableStateOf("") }
    var assignmentStatus by rememberSaveable { mutableStateOf("attiva") }
    var selected by remember { mutableStateOf<JsonObject?>(null) }
    var details by remember { mutableStateOf<JsonObject?>(null) }
    var toComplete by remember { mutableStateOf<JsonObject?>(null) }
    var editingId by rememberSaveable { mutableStateOf<String?>(null) }
    var editingAssignmentId by rememberSaveable { mutableStateOf<String?>(null) }
    var creating by rememberSaveable { mutableStateOf(false) }
    var maintenanceFor by rememberSaveable { mutableStateOf<String?>(null) }
    val visible = filterVehicles(vehicles, query, ownership, status)
    val vehicleMap = vehicles.associateBy { it.text("id") }
    val filteredAssignments = assignments.filter {
        (assignmentStatus.isBlank() || it.text("stato") == assignmentStatus) &&
            (query.isBlank() || listOf(
                vehicleMap[it.text("vehicle_id")]?.text("nome").orEmpty(),
                vehicleMap[it.text("vehicle_id")]?.text("targa").orEmpty(),
                hoursEmployeeName(it.text("user_id"), users)
            ).any { value -> value.contains(query.trim(), ignoreCase = true) })
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            AdminHeading("Mezzi", "Flotta, utilizzi e scadenze.")
            Text("Funzioni parziali: eliminazione mezzi, caricamento ed eliminazione documenti non ancora disponibili.")
            Text("${vehicles.size} mezzi · ${assignments.count { it.text("stato") == "attiva" }} assegnazioni attive")
            TextButton(onClick = refresh, enabled = !busy) { Text("Aggiorna") }
            TextButton(onClick = { creating = true }, enabled = !busy) { Text("Nuovo mezzo") }
            OutlinedTextField(query, { query = it }, label = { Text("Cerca mezzo, targa o dipendente") },
                enabled = !busy, singleLine = true, modifier = Modifier.fillMaxWidth())
            ChoiceField("Proprieta", ownership, listOf("", "aziendale", "noleggio"), !busy) { ownership = it }
            ChoiceField("Stato mezzo", status, listOf("", "disponibile", "in_uso", "manutenzione", "restituito"), !busy) { status = it }
            Text("Flotta · ${visible.size}", fontWeight = FontWeight.Bold)
        }
        if (visible.isEmpty()) item { Text("Nessun mezzo trovato.") }
        items(visible, key = { "vehicle-${it.text("id")}" }) { vehicle ->
            Surface(Modifier.fillMaxWidth().clickable(enabled = !busy) {
                detail(vehicle.text("id")) { loaded -> selected = vehicle; details = loaded }
            }, tonalElevation = 2.dp) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("${vehicle.text("nome")} · ${vehicle.text("targa")}", fontWeight = FontWeight.Bold)
                    Text("${vehicle.text("proprieta")} · ${vehicle.text("stato").replace('_', ' ')}")
                    val active = assignments.filter { it.text("vehicle_id") == vehicle.text("id") && it.text("stato") == "attiva" }
                    active.forEach { Text("Assegnato a ${hoursEmployeeName(it.text("user_id"), users)}") }
                }
            }
        }
        item {
            Text("Utilizzi e assegnazioni", fontWeight = FontWeight.Bold)
            ChoiceField("Stato assegnazione", assignmentStatus, listOf("", "attiva", "completata", "annullata"), !busy) { assignmentStatus = it }
        }
        if (filteredAssignments.isEmpty()) item { Text("Nessuna assegnazione trovata.") }
        items(filteredAssignments, key = { "assignment-${it.text("id")}" }) { assignment ->
            val vehicle = vehicleMap[assignment.text("vehicle_id")]
            Surface(Modifier.fillMaxWidth(), tonalElevation = 2.dp) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("${vehicle?.text("nome").orEmpty().ifBlank { "Mezzo non disponibile" }} · ${vehicle?.text("targa").orEmpty()}", fontWeight = FontWeight.Bold)
                    Text("${hoursEmployeeName(assignment.text("user_id"), users)} · ${assignment.text("stato")}")
                    Text("Dal ${assignment.text("data_inizio")} ${assignment.text("ora_inizio").take(5)} al ${assignment.text("data_fine").ifBlank { "in corso" }} ${assignment.text("ora_fine").take(5)}")
                    if (assignment.text("destinazione").isNotBlank()) Text("Destinazione: ${assignment.text("destinazione")}")
                    if (assignment.text("note").isNotBlank()) Text("Note: ${assignment.text("note")}")
                    TextButton(onClick = { editingAssignmentId = assignment.text("id") }, enabled = !busy) { Text("Modifica assegnazione") }
                    if (assignment.text("stato") == "attiva")
                        TextButton(onClick = { toComplete = assignment }, enabled = !busy) { Text("Completa assegnazione") }
                }
            }
        }
    }
    selected?.let { vehicle ->
        val extra = details
        if (extra != null) AlertDialog(onDismissRequest = { selected = null; details = null },
            title = { Text("${vehicle.text("nome")} · ${vehicle.text("targa")}") },
            text = { Column(Modifier.heightIn(max = 480.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("${vehicle.text("tipo")} · ${vehicle.text("marca")} ${vehicle.text("modello")}")
                listOf("km_attuali" to "Km", "data_scadenza_assicurazione" to "Assicurazione",
                    "data_scadenza_revisione" to "Revisione", "data_scadenza_bollo" to "Bollo",
                    "data_inizio_noleggio" to "Inizio noleggio", "data_fine_noleggio" to "Fine noleggio",
                    "azienda_noleggio" to "Noleggiatore", "costo_giornaliero" to "Costo giornaliero",
                    "note_noleggio" to "Note noleggio").forEach { (key, label) ->
                    if (vehicle.text(key).isNotBlank()) Text("$label: ${vehicle.text(key)}")
                }
                Text("Scadenze prossime", fontWeight = FontWeight.Bold)
                val deadlines = extra.wkRows("deadlines")
                if (deadlines.isEmpty()) Text("Nessuna scadenza prossima.")
                deadlines.forEach { Text("${it.text("tipo_scadenza")} · ${it.text("data_scadenza")} · ${it.text("priorita")}") }
                Text("Manutenzioni", fontWeight = FontWeight.Bold)
                TextButton(enabled = !busy, onClick = {
                    maintenanceFor = vehicle.text("id")
                }) { Text("Registra manutenzione") }
                val maintenance = extra.wkRows("maintenance")
                if (maintenance.isEmpty()) Text("Nessuna manutenzione registrata.")
                maintenance.forEach {
                    Text("${it.text("data_intervento")} · ${it.text("tipo")} · ${it.text("descrizione")}")
                    if (it.text("costo_totale").isNotBlank()) Text("Costo: € ${it.text("costo_totale")}")
                    if (it.text("officina").isNotBlank()) Text("Officina: ${it.text("officina")}")
                }
                Text("Documenti", fontWeight = FontWeight.Bold)
                val documents = extra.wkRows("documents")
                if (documents.isEmpty()) Text("Nessun documento.")
                documents.forEach {
                    Text("${it.text("nome_file")} · ${it.text("tipo_documento")} ${it.text("data_scadenza")}")
                    TextButton(enabled = !busy, onClick = { openDocument(vehicle.text("id"), it.text("id")) }) { Text("Apri documento") }
                }
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            } },
            confirmButton = { TextButton(enabled = !busy, onClick = {
                editingId = vehicle.text("id"); selected = null; details = null
            }) { Text("Modifica mezzo") } },
            dismissButton = { TextButton(onClick = { selected = null; details = null }) { Text("Chiudi") } })
    }
    toComplete?.let { assignment ->
        AlertDialog(onDismissRequest = { if (!busy) toComplete = null },
            title = { Text("Completare l'assegnazione?") },
            text = { Column {
                Text("${vehicleMap[assignment.text("vehicle_id")]?.text("nome").orEmpty()} · ${hoursEmployeeName(assignment.text("user_id"), users)}")
                Text("La data di fine sara impostata alla data odierna.")
                serverError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            } },
            confirmButton = { TextButton(enabled = !busy, onClick = { complete(assignment) { toComplete = null } }) { Text("Completa") } },
            dismissButton = { TextButton(enabled = !busy, onClick = { toComplete = null }) { Text("Annulla") } })
    }
    val editing = vehicles.find { it.text("id") == editingId }
    if (creating || editing != null) {
        VehicleForm(editing, busy, serverError, onDismiss = { creating = false; editingId = null }) { fields ->
            save(fields) { creating = false; editingId = null }
        }
    }
    assignments.find { it.text("id") == editingAssignmentId }?.let { assignment ->
        VehicleAssignmentForm(assignment, busy, serverError, onDismiss = { editingAssignmentId = null }) { fields ->
            editAssignment(fields) { editingAssignmentId = null }
        }
    }
    maintenanceFor?.let { id ->
        VehicleMaintenanceForm(id, busy, serverError, onDismiss = { maintenanceFor = null }) { fields ->
            addMaintenance(fields, { saved ->
                details = details?.let { current ->
                    JsonObject(current + ("maintenance" to JsonArray(listOf(saved) + current.wkRows("maintenance"))))
                }
                maintenanceFor = null
            }, { refreshed -> details = refreshed })
        }
    }
}
