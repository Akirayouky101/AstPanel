package it.zgimpianti.amministratori

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
internal fun ReservationsScreen(state: AdminState, model: AdminViewModel) {
    var search by rememberSaveable { mutableStateOf("") }
    var type by rememberSaveable { mutableStateOf("") }
    var status by rememberSaveable { mutableStateOf("attivo") }
    var expanded by rememberSaveable { mutableStateOf(listOf<String>()) }
    val stats = remember(state.reservations) { reservationStats(state.reservations) }
    val groups = remember(state.reservations, search, type, status) {
        filterReservations(state.reservations, search, type, status).groupBy { it.groupKey }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { AdminHeading("Impegni", "Prenotazioni di prodotti per preventivi, lavorazioni e kit") }
        item {
            Card(colors = CardDefaults.cardColors(containerColor = Color.White), border = BorderStroke(1.dp, AdminColors.Line)) {
                Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Situazione complessiva", fontWeight = FontWeight.Bold)
                    Text("Impegni attivi: ${stats.active}")
                    Text("Da preventivi: ${stats.quotations}")
                    Text("Da lavorazioni: ${stats.tasks}")
                    Text("Prodotti impegnati: ${stats.products}")
                }
            }
        }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(search, { search = it }, label = { Text("Cerca prodotto o codice") },
                    singleLine = true, leadingIcon = { Icon(Icons.Default.Search, null) },
                    shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth())
                ReservationFilter("Tipo impegno", type,
                    listOf("" to "Tutti", "preventivo" to "Preventivi", "lavorazione" to "Lavorazioni", "kit" to "Kit"),
                    !state.busy) { type = it }
                ReservationFilter("Stato impegno", status,
                    listOf("attivo" to "Attivi", "" to "Tutti", "completato" to "Completati", "annullato" to "Annullati"),
                    !state.busy) { status = it }
                OutlinedButton(onClick = model::openReservations, enabled = !state.busy,
                    modifier = Modifier.fillMaxWidth()) { Text("Aggiorna impegni") }
            }
        }
        if (groups.isEmpty()) item { AdminFeedback("Nessun impegno trovato.", error = false) }
        for ((key, records) in groups) {
            item(key = "group_$key") {
                val first = records.first()
                val statuses = records.map { it.status }.distinct()
                Card(onClick = { expanded = if (key in expanded) expanded - key else expanded + key },
                    modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp),
                    colors = CardDefaults.cardColors(containerColor = Color.White), border = BorderStroke(1.dp, AdminColors.Line)) {
                    Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                            Text(first.groupTitle, fontWeight = FontWeight.Bold)
                            Text("${records.size} componenti", color = AdminColors.Primary)
                            Text(reservationDate(first.createdAt), color = AdminColors.Muted)
                            Text(if (statuses.size == 1) reservationStatus(statuses.single()) else "Stati diversi",
                                color = AdminColors.Muted)
                        }
                        Icon(if (key in expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
                            if (key in expanded) "Comprimi gruppo" else "Espandi gruppo", tint = AdminColors.Primary)
                    }
                }
            }
            if (key in expanded) items(records, key = { "reservation_${it.id}" }) { record ->
                Card(Modifier.fillMaxWidth().padding(start = 12.dp), shape = RoundedCornerShape(16.dp),
                    colors = CardDefaults.cardColors(containerColor = Color.White), border = BorderStroke(1.dp, AdminColors.Line)) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(record.productName, fontWeight = FontWeight.Bold)
                        record.product?.codice?.takeIf { it.isNotBlank() }?.let { Text("Codice: $it", color = AdminColors.Muted) }
                        Text("${reservationQuantity(record.quantity)} ${record.product?.unit?.takeIf { it.isNotBlank() } ?: "pz"}",
                            color = AdminColors.Primary, fontWeight = FontWeight.Bold)
                        Text("${reservationType(record.type)} - ${reservationStatus(record.status)}")
                        record.quotation?.clientName?.takeIf { it.isNotBlank() }?.let { Text("Cliente: $it", color = AdminColors.Muted) }
                        record.note?.takeIf { it.isNotBlank() }?.let { Text(it) }
                        Text("Creato: ${reservationDate(record.createdAt)}", color = AdminColors.Muted)
                        record.completedAt?.let { Text("Chiuso: ${reservationDate(it)}", color = AdminColors.Muted) }
                        if (record.status == "attivo") OutlinedButton(
                            onClick = { model.confirmReservationRelease(record) }, enabled = !state.busy) { Text("Libera impegno") }
                    }
                }
            }
        }
    }
    state.reservationToRelease?.let { record ->
        AlertDialog(onDismissRequest = model::dismissReservationRelease,
            title = { Text("Liberare impegno?") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(record.productName, fontWeight = FontWeight.Bold)
                    Text("${reservationQuantity(record.quantity)} ${record.product?.unit ?: "pz"} - ${record.groupTitle}")
                    Text("L'impegno verra annullato e la quantita non sara piu riservata. La giacenza fisica non cambia.")
                    if (record.kitId != null) Text("Il prodotto verra rimosso anche dal kit in preparazione.")
                    if (state.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                    state.error?.let { AdminFeedback(it) }
                }
            },
            confirmButton = { TextButton(onClick = model::releaseReservation, enabled = !state.busy) { Text("Libera") } },
            dismissButton = { TextButton(onClick = model::dismissReservationRelease, enabled = !state.busy) { Text("Annulla") } })
    }
}

@Composable
private fun ReservationFilter(label: String, value: String, options: List<Pair<String, String>>, enabled: Boolean, onChange: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxWidth()) {
        OutlinedButton(onClick = { expanded = true }, enabled = enabled, modifier = Modifier.fillMaxWidth()) {
            Text("$label: ${options.first { it.first == value }.second}")
        }
        DropdownMenu(expanded, { expanded = false }) {
            options.forEach { (id, name) ->
                DropdownMenuItem(text = { Text(name) }, onClick = { expanded = false; onChange(id) })
            }
        }
    }
}
