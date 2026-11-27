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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.io.IOException

internal val reportClientFields = listOf(
    "cliente_nome" to "Ragione sociale / nominativo *", "cliente_indirizzo" to "Indirizzo",
    "cliente_citta" to "Citta", "cliente_cap" to "CAP", "cliente_provincia" to "Provincia",
    "cliente_telefono" to "Telefono", "cliente_email" to "Email", "cliente_partita_iva" to "Partita IVA",
    "cliente_codice_fiscale" to "Codice fiscale"
)
internal val reportInterventionFields = listOf(
    "luogo_intervento" to "Luogo intervento", "tecnico" to "Tecnico incaricato", "oggetto" to "Oggetto *",
    "descrizione" to "Situazione riscontrata / premessa", "intervento_eseguito" to "Lavorazioni e verifiche eseguite",
    "esito" to "Esito e dichiarazione conclusiva", "note" to "Note, prescrizioni e raccomandazioni"
)

internal fun reportApplyClient(draft: JsonObject, client: JsonObject): JsonObject {
    val source = mapOf("cliente_nome" to "ragione_sociale", "cliente_indirizzo" to "indirizzo",
        "cliente_citta" to "citta", "cliente_cap" to "cap", "cliente_provincia" to "provincia",
        "cliente_telefono" to "telefono", "cliente_email" to "email", "cliente_partita_iva" to "partita_iva",
        "cliente_codice_fiscale" to "codice_fiscale")
    var updated = draft.withText("cliente_id", client.text("id"))
    source.forEach { (target, key) -> updated = updated.withText(target, client.text(key)) }
    if (draft.text("luogo_intervento").isBlank()) {
        updated = updated.withText("luogo_intervento", listOf(client.text("indirizzo"), client.text("citta"))
            .filter { it.isNotBlank() }.joinToString(", "))
    }
    return updated
}

internal fun filterReports(reports: List<JsonObject>, query: String, type: String): List<JsonObject> =
    reports.filter { report ->
        listOf("numero", "cliente_nome", "oggetto", "luogo_intervento").joinToString(" ") { report.text(it) }
            .contains(query.trim(), ignoreCase = true) && (type.isBlank() || report.text("tipo_documento") == type)
    }

internal fun reportPrintLines(report: JsonObject): List<String> {
    val type = if (report.text("tipo_documento") == "dichiarazione_tecnica")
        "Dichiarazione tecnica dell'intervento" else "Relazione tecnica della lavorazione"
    val result = mutableListOf("Emessa il ${LocalDate.now()}", "Tipo documento: $type",
        "Data intervento: ${report.text("data_intervento")}", "", "DATI CLIENTE")
    (reportClientFields + listOf("" to "INTERVENTO") + reportInterventionFields).forEach { (key, label) ->
        if (key.isEmpty()) result.addAll(listOf("", label))
        else {
            result.add(label.removeSuffix(" *"))
            result.addAll(report.text(key).ifBlank { "-" }.lines())
            result.add("")
        }
    }
    result.addAll(listOf("", "___________________________                 ___________________________",
        "Firma del tecnico                                     Firma del cliente"))
    return result
}

@Composable
internal fun AdminReportsScreen(data: JsonObject, busy: Boolean, error: String?, refresh: () -> Unit,
    save: (JsonObject, JsonObject?, (JsonObject) -> Unit) -> Unit,
    delete: (JsonObject, () -> Unit) -> Unit,
    createClient: (JsonObject, (JsonObject) -> Unit) -> Unit) {
    val reports = data.wkRows("reports")
    val clients = data.wkRows("clients")
    var query by rememberSaveable { mutableStateOf("") }
    var type by rememberSaveable { mutableStateOf("") }
    var editing by remember { mutableStateOf(false) }
    var original by remember { mutableStateOf<JsonObject?>(null) }
    var draft by remember { mutableStateOf(buildJsonObject {}) }
    var deleteTarget by remember { mutableStateOf<JsonObject?>(null) }
    var choosingClient by remember { mutableStateOf(false) }
    var clientQuery by rememberSaveable { mutableStateOf("") }
    var creatingClient by remember { mutableStateOf(false) }
    var clientDraft by remember { mutableStateOf(buildJsonObject {}) }
    var printError by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current

    fun print(record: JsonObject) {
        val number = record.text("numero").ifBlank { "bozza" }
        try {
            warehousePrint(context, "Relazione tecnica $number", reportPrintLines(record))
        } catch (error: IOException) {
            printError = "Stampa non disponibile: ${error.message}"
        } catch (error: SecurityException) {
            printError = "Stampa non autorizzata: ${error.message}"
        }
    }

    fun edit(record: JsonObject?) {
        original = record
        draft = record ?: buildJsonObject {
            put("tipo_documento", "relazione_lavorazione")
            put("data_intervento", LocalDate.now().toString())
        }
        editing = true
    }

    if (!editing) {
        val visible = filterReports(reports, query, type)
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                AdminHeading("Relazioni tecniche", "Relazioni di lavorazione e dichiarazioni tecniche.")
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { edit(null) }, enabled = !busy) { Text("Nuova relazione") }
                    TextButton(onClick = refresh, enabled = !busy) { Text("Aggiorna") }
                }
                OutlinedTextField(query, { query = it }, label = { Text("Cerca cliente, oggetto, luogo o numero") },
                    singleLine = true, enabled = !busy, modifier = Modifier.fillMaxWidth())
                val types = listOf("", "relazione_lavorazione", "dichiarazione_tecnica")
                val labels = listOf("", "Relazione di lavorazione", "Dichiarazione tecnica")
                ChoiceField("Documento", labels[types.indexOf(type).coerceAtLeast(0)], labels, !busy) {
                    type = types[labels.indexOf(it).coerceAtLeast(0)]
                }
            }
            if (visible.isEmpty()) item { Text("Nessuna relazione trovata.") }
            items(visible, key = { it.text("id") }) { report ->
                Surface(Modifier.fillMaxWidth().clickable(enabled = !busy) { edit(report) }, tonalElevation = 2.dp) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Text("N. ${report.text("numero").padStart(4, '0')} · ${report.text("data_intervento")}")
                        Text(report.text("cliente_nome"), fontWeight = FontWeight.Bold)
                        Text(report.text("oggetto"))
                        Text(if (report.text("tipo_documento") == "dichiarazione_tecnica") "Dichiarazione tecnica" else "Relazione di lavorazione")
                        Row {
                            TextButton(onClick = { print(report) }, enabled = !busy) { Text("Stampa / PDF") }
                            TextButton(onClick = { deleteTarget = report }, enabled = !busy) { Text("Elimina") }
                        }
                    }
                }
            }
        }
    } else {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            item {
                AdminHeading("Relazione tecnica", "N. ${original?.text("numero").orEmpty().ifBlank { "da assegnare" }}")
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(onClick = { editing = false }, enabled = !busy) { Text("Torna alla lista") }
                    Button(onClick = { save(draft, original) { original = it; draft = it } }, enabled = !busy) { Text("Salva") }
                }
                TextButton(onClick = { print(draft) }, enabled = !busy) { Text("Stampa / PDF") }
                ChoiceField("Tipo", if (draft.text("tipo_documento") == "dichiarazione_tecnica") "Dichiarazione tecnica" else "Relazione di lavorazione",
                    listOf("Relazione di lavorazione", "Dichiarazione tecnica"), !busy) {
                    draft = draft.withText("tipo_documento", if (it == "Dichiarazione tecnica") "dichiarazione_tecnica" else "relazione_lavorazione")
                }
                printError?.let { error ->
                    AlertDialog(onDismissRequest = { printError = null }, title = { Text("Stampa / PDF") },
                        text = { Text(error) }, confirmButton = { TextButton(onClick = { printError = null }) { Text("Chiudi") } })
                }
                OutlinedTextField(draft.text("data_intervento"), { draft = draft.withText("data_intervento", it) },
                    label = { Text("Data intervento * (AAAA-MM-GG)") }, enabled = !busy, singleLine = true, modifier = Modifier.fillMaxWidth())
                TextButton(onClick = { clientQuery = ""; choosingClient = true }, enabled = !busy) {
                    Text(if (draft.text("cliente_id").isBlank()) "Seleziona cliente" else "Cambia cliente collegato")
                }
                if (draft.text("cliente_id").isNotBlank())
                    TextButton(onClick = { draft = draft.withText("cliente_id", "") }, enabled = !busy) { Text("Rimuovi collegamento cliente") }
                Text("Dati cliente", fontWeight = FontWeight.Bold)
            }
            items(reportClientFields) { (key, label) ->
                OutlinedTextField(draft.text(key), { draft = draft.withText(key, it) }, label = { Text(label) },
                    enabled = !busy, modifier = Modifier.fillMaxWidth())
            }
            item { Text("Intervento", fontWeight = FontWeight.Bold) }
            items(reportInterventionFields) { (key, label) ->
                OutlinedTextField(draft.text(key), { draft = draft.withText(key, it) }, label = { Text(label) },
                    enabled = !busy, minLines = if (key in listOf("descrizione", "intervento_eseguito", "esito", "note")) 3 else 1,
                    modifier = Modifier.fillMaxWidth())
            }
        }
    }
    deleteTarget?.let { record ->
        AlertDialog(onDismissRequest = { if (!busy) deleteTarget = null }, title = { Text("Eliminare la relazione?") },
            text = {
                Column {
                    Text("La relazione n. ${record.text("numero")} sara eliminata.")
                    error?.let { AdminFeedback(it) }
                }
            },
            confirmButton = { TextButton(onClick = { delete(record) { deleteTarget = null } }, enabled = !busy) { Text("Elimina") } },
            dismissButton = { TextButton(onClick = { deleteTarget = null }, enabled = !busy) { Text("Annulla") } })
    }
    if (choosingClient) {
        val filtered = clients.filter { client ->
            listOf(client.displayName(), client.text("citta"), client.text("email"), client.text("telefono"))
                .joinToString(" ").contains(clientQuery.trim(), true)
        }
        AlertDialog(onDismissRequest = { if (!busy) choosingClient = false }, title = { Text("Seleziona cliente") },
            text = {
                Column {
                    OutlinedTextField(clientQuery, { clientQuery = it }, label = { Text("Cerca cliente") }, modifier = Modifier.fillMaxWidth())
                    TextButton(onClick = {
                        clientDraft = buildJsonObject { put("tipo_cliente", "azienda") }
                        choosingClient = false; creatingClient = true
                    }, enabled = !busy) { Text("Nuovo cliente") }
                    LazyColumn(Modifier.heightIn(max = 300.dp)) {
                        items(filtered, key = { it.text("id") }) { client ->
                            Text(client.displayName().ifBlank { "Senza nome" }, Modifier.fillMaxWidth().clickable {
                                draft = reportApplyClient(draft, client); choosingClient = false
                            }.padding(12.dp))
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { choosingClient = false }) { Text("Chiudi") } })
    }
    if (creatingClient) {
        val fields = listOf("ragione_sociale" to "Ragione sociale *", "indirizzo" to "Indirizzo", "citta" to "Citta",
            "cap" to "CAP", "provincia" to "Provincia", "telefono" to "Telefono", "email" to "Email",
            "partita_iva" to "Partita IVA", "codice_fiscale" to "Codice fiscale")
        AlertDialog(onDismissRequest = { if (!busy) creatingClient = false }, title = { Text("Nuovo cliente") },
            text = {
                Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState())) {
                    error?.let { AdminFeedback(it) }
                    fields.forEach { (key, label) ->
                        OutlinedTextField(clientDraft.text(key), { clientDraft = clientDraft.withText(key, it) },
                            label = { Text(label) }, enabled = !busy, modifier = Modifier.fillMaxWidth())
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { createClient(clientDraft) { draft = reportApplyClient(draft, it); creatingClient = false } },
                    enabled = !busy) { Text("Crea e collega") }
            },
            dismissButton = { TextButton(onClick = { creatingClient = false }, enabled = !busy) { Text("Annulla") } })
    }
}
