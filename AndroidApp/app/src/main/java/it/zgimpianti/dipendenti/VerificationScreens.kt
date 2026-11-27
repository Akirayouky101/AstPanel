package it.zgimpianti.dipendenti

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.viewmodel.compose.viewModel
import it.zgimpianti.dipendenti.data.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

internal fun VerificationSheet.draftJson(): String = buildJsonObject {
    put("id", id); put("luogo", place); put("quadro", panel)
    put("data", date?.let(::JsonPrimitive) ?: JsonNull)
    put("gruppo", groupId?.let(::JsonPrimitive) ?: JsonNull)
    put("updatedAt", updatedAt); put("righe", JsonArray(rows.map { it.values }))
}.toString()

internal fun verificationDraft(json: String): VerificationSheet {
    val obj = Json.parseToJsonElement(json).jsonObject
    fun text(key: String) = obj.getValue(key).jsonPrimitive.contentOrNull
    return VerificationSheet(text("id")!!, text("luogo").orEmpty(), text("quadro").orEmpty(),
        text("data"), text("gruppo"), obj.getValue("righe").jsonArray.map { VerificationRow(it.jsonObject) }, text("updatedAt").orEmpty())
}

internal fun verificationGroupDescendants(id: String, groups: List<VerificationGroup>): Set<String> {
    val visited = mutableSetOf(id)
    var pending = listOf(id)
    while (pending.isNotEmpty()) {
        pending = groups.filter { it.parentId in pending && it.id !in visited }.map { it.id }
        visited.addAll(pending)
    }
    return visited
}

internal fun VerificationSheet.isComplete(): Boolean =
    rows.any { !it.divider } && rows.filterNot { it.divider }.all { it.text("esito") in setOf("OK", "NON OK") }

internal fun VerificationArchive.groupComplete(id: String): Boolean {
    val ids = verificationGroupDescendants(id, groups)
    val contained = sheets.filter { it.groupId in ids }
    return contained.isNotEmpty() && contained.all { it.isComplete() }
}

internal class VerificationDraftState : ViewModel() {
    var json by mutableStateOf<String?>(null)
    var savedJson by mutableStateOf<String?>(null)
}

private fun verificationCount(count: Int) = "$count ${if (count == 1) "verifica" else "verifiche"}"
private fun verificationDate(date: String?) = date?.let { LocalDate.parse(it).format(DateTimeFormatter.ofPattern("dd/MM/yyyy")) }.orEmpty()

@Composable
internal fun VerificationScreen(
    employeeId: String,
    onExit: () -> Unit,
    registerBack: ((() -> Unit)?) -> Unit,
    archiveLoader: suspend () -> VerificationArchive = { VerificationRepository.load() },
    accessLoader: suspend () -> Boolean = { VerificationRepository.allowed() },
    sheetSaver: suspend (VerificationSheet) -> VerificationSheet = { VerificationRepository.save(it) }
) {
    val scope = rememberCoroutineScope()
    val draftState: VerificationDraftState = viewModel(key = "verification-draft-$employeeId")
    var draftJson by draftState::json
    var savedJson by draftState::savedJson
    var archive by remember { mutableStateOf<VerificationArchive?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var info by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var denied by remember { mutableStateOf(false) }
    var currentGroup by rememberSaveable { mutableStateOf<String?>(null) }
    var search by rememberSaveable { mutableStateOf("") }
    var discard by remember { mutableStateOf(false) }
    var rowIndex by remember { mutableStateOf<Int?>(null) }
    var rowsPage by rememberSaveable { mutableStateOf(0) }
    var completedNotice by remember { mutableStateOf<String?>(null) }
    val draft = draftJson?.let(::verificationDraft)
    val dirty = draftJson != savedJson

    fun report(exception: Exception) {
        if (exception is CancellationException) throw exception
        error = exception.message ?: "Operazione non riuscita. Riprova."
    }
    suspend fun reload() {
        val loaded = archiveLoader()
        archive = loaded
        if (currentGroup == null || loaded.groups.none { it.id == currentGroup }) currentGroup = loaded.activeRoundId
        if (draftJson?.let(::verificationDraft)?.let { old -> loaded.sheets.none { it.id == old.id } } == true) {
            draftJson = null; savedJson = null; rowIndex = null
            info = "La tornata attiva e' cambiata. Apri le nuove verifiche."
        }
    }
    fun perform(block: suspend () -> Unit) {
        if (busy) return
        busy = true; error = null; info = null
        scope.launch {
            try { block() } catch (e: Exception) { report(e) } finally { busy = false }
        }
    }
    suspend fun checkAccess() {
        try {
            val wasDenied = denied
            denied = !accessLoader()
            if (denied) {
                archive = null; draftJson = null; savedJson = null; rowIndex = null
                error = "Accesso Verifiche revocato. Contatta l'ufficio."
            } else if (wasDenied) {
                error = null
                reload()
            } else if (archive != null && !busy) reload()
        } catch (e: Exception) {
            report(e); denied = true; archive = null; rowIndex = null
        }
    }
    fun edit(sheet: VerificationSheet) {
        draftJson = sheet.draftJson(); savedJson = draftJson
        rowsPage = 0; error = null; info = null
    }
    fun leave() {
        if (busy) return
        if (draft != null) {
            if (dirty) discard = true else { draftJson = null; savedJson = null }
        } else if (currentGroup != null && currentGroup != archive?.activeRoundId) currentGroup = archive?.groups?.find { it.id == currentGroup }?.parentId
        else onExit()
    }
    val latestLeave by rememberUpdatedState(newValue = { leave() })
    DisposableEffect(Unit) {
        registerBack { latestLeave() }
        onDispose { registerBack(null) }
    }
    BackHandler { leave() }
    LaunchedEffect(Unit) {
        perform { checkAccess(); if (!denied) reload() }
        while (true) { delay(30000); checkAccess() }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { scope.launch { checkAccess() } }

    SectionHeading("Verifiche", if (draft != null) "Controlla i dati, scegli gli esiti e premi Salva." else "Scegli la sede e apri la scheda da compilare.")
    if (error != null) FeedbackCard(error!!, onRetry = { perform { checkAccess(); if (!denied) reload() } })
    if (info != null) FeedbackCard(info!!, isError = false)
    if (busy) LinearProgressIndicator(Modifier.fillMaxWidth().padding(vertical = 8.dp))
    if (denied || archive == null) return
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (draft != null) {
            Button(enabled = !busy && dirty, onClick = { perform {
                val before = archive!!
                val saved = sheetSaver(draft)
                draftJson = saved.draftJson(); savedJson = draftJson
                archive = before.copy(sheets = before.sheets.map { if (it.id == saved.id) saved else it })
                info = "Scheda salvata."; reload()
                val after = archive!!
                val completed = after.groups.filter { group ->
                    saved.groupId in verificationGroupDescendants(group.id, after.groups) &&
                        !before.groupComplete(group.id) && after.groupComplete(group.id)
                }.sortedBy { verificationGroupDescendants(it.id, after.groups).size }
                completedNotice = completed.takeIf { it.isNotEmpty() }?.joinToString("\n") { "Hai completato ${it.name}." }
            } }, modifier = Modifier.fillMaxWidth()) { Text(if (dirty) "Salva scheda" else "Scheda salvata") }
            VerificationField("Luogo", draft.place, !busy) { draftJson = draft.copy(place = it).draftJson() }
            VerificationField("Quadro / pannello", draft.panel, !busy) { draftJson = draft.copy(panel = it).draftJson() }
            if (draft.date != null) Text("Tornata del ${verificationDate(draft.date)}")
            val pending = draft.rows.count { !it.divider && it.text("esito").isBlank() }
            Text("${verificationCount(draft.rows.count { !it.divider })} · $pending da verificare · ${draft.rows.count { !it.divider && it.text("esito") == "NON OK" }} NON OK", fontWeight = FontWeight.Bold)
            draft.rows.withIndex().drop(rowsPage * 25).take(25).forEach { (index, row) ->
                if (row.divider) {
                    Text(row.text("testo"), color = EmployeeColors.Primary, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 12.dp))
                } else VerificationRowCard(row, draft.rows.take(index + 1).count { !it.divider }, !busy) { rowIndex = index }
            }
            if (draft.rows.isEmpty()) Text("La scheda non contiene verifiche. Contatta l'ufficio.")
            if (draft.rows.size > 25) Row {
                TextButton(enabled = !busy && rowsPage > 0, onClick = { rowsPage-- }) { Text("Precedenti") }
                Text("${rowsPage + 1} / ${(draft.rows.size + 24) / 25}", Modifier.padding(top = 12.dp))
                TextButton(enabled = !busy && (rowsPage + 1) * 25 < draft.rows.size, onClick = { rowsPage++ }) { Text("Successive") }
            }
            TextButton(enabled = !busy, onClick = { leave() }) { Text("Torna alle cartelle") }
        } else {
            VerificationArchiveBrowser(archive!!, currentGroup, search, !busy,
                onGroup = { currentGroup = it; search = "" },
                onSearch = { search = it }, onSheet = ::edit)
            TextButton(enabled = !busy, onClick = { perform { reload(); info = "Archivio aggiornato." } }) { Text("Aggiorna archivio") }
        }
    }
    rowIndex?.let { index ->
        draft?.rows?.getOrNull(index)?.let { row ->
            VerificationRowDialog(row, onDismiss = { rowIndex = null }, onSave = { value ->
                draftJson = draft.copy(rows = draft.rows.toMutableList().apply { set(index, value) }).draftJson()
                rowIndex = null
            })
        }
    }
    if (discard) AlertDialog(containerColor = Color.White, onDismissRequest = { discard = false },
        title = { Text("Modifiche non salvate") }, text = { Text("Salva la scheda prima di uscire, oppure scarta le modifiche.") },
        confirmButton = { TextButton(onClick = { draftJson = null; savedJson = null; discard = false }) { Text("Scarta modifiche") } },
        dismissButton = { TextButton(onClick = { discard = false }) { Text("Continua a compilare") } })
    if (completedNotice != null) AlertDialog(onDismissRequest = { completedNotice = null },
        icon = { Icon(Icons.Default.CheckCircle, null, tint = EmployeeColors.Success) },
        title = { Text("Verifiche completate") }, text = { Text(completedNotice!!) },
        confirmButton = { TextButton(onClick = { completedNotice = null; draftJson = null; savedJson = null }) { Text("Continua") } })
}

@Composable
internal fun VerificationArchiveBrowser(
    archive: VerificationArchive,
    currentGroup: String?,
    search: String,
    enabled: Boolean,
    onGroup: (String?) -> Unit,
    onSearch: (String) -> Unit,
    onSheet: (VerificationSheet) -> Unit
) {
    var pendingGroup by remember { mutableStateOf<VerificationGroup?>(null) }
    var pendingSheet by remember { mutableStateOf<VerificationSheet?>(null) }
    var approvedGroup by remember { mutableStateOf<String?>(null) }
    fun openGroup(group: VerificationGroup) {
        if (archive.groupComplete(group.id)) pendingGroup = group else onGroup(group.id)
    }
    fun openSheet(sheet: VerificationSheet) {
        if (approvedGroup != null && approvedGroup == currentGroup && search.isBlank()) { onSheet(sheet); return }
        val completedParent = archive.groups.firstOrNull { group ->
            sheet.groupId in verificationGroupDescendants(group.id, archive.groups) && archive.groupComplete(group.id)
        }
        if (sheet.isComplete() || completedParent != null) pendingSheet = sheet else onSheet(sheet)
    }
    val current = archive.groups.find { it.id == currentGroup }
    val groups = archive.groups.filter {
        if (search.isBlank()) it.parentId == currentGroup else it.name.contains(search, true)
    }.sortedBy { it.name }
    val sheets = archive.sheets.filter {
        if (search.isBlank()) it.groupId == currentGroup else "${it.place} ${it.panel}".contains(search, true)
    }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (current != null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (current.id != archive.activeRoundId) IconButton(enabled = enabled, onClick = { onGroup(current.parentId) }) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, "Livello precedente")
                }
                Text(current.name, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                if (current.id != archive.activeRoundId) TextButton(enabled = enabled, onClick = { onGroup(archive.activeRoundId) }) { Text(if (archive.activeRoundId == null) "Archivio" else "Tornata") }
            }
        }
        OutlinedTextField(
            value = search, onValueChange = onSearch, enabled = enabled,
            label = { Text("Cerca") },
            leadingIcon = { Icon(Icons.Default.Search, null) },
            trailingIcon = {
                if (search.isNotEmpty()) IconButton(enabled = enabled, onClick = { onSearch("") }) {
                    Icon(Icons.Default.Close, "Cancella ricerca")
                }
            },
            singleLine = true, shape = RoundedCornerShape(16.dp), modifier = Modifier.fillMaxWidth()
        )
        if (search.isNotBlank()) Text(if (archive.activeRoundId == null) "Risultati nell'intero archivio" else "Risultati nella tornata attiva", style = MaterialTheme.typography.bodySmall, color = EmployeeColors.Muted)
        if (groups.isNotEmpty()) {
            Text(if (archive.activeRoundId != null) "Sedi" else if (search.isBlank()) "Sedi e tornate" else "Sedi e tornate trovate",
                style = MaterialTheme.typography.labelLarge, color = EmployeeColors.Muted)
            Surface(shape = RoundedCornerShape(16.dp), color = Color.White, border = BorderStroke(1.dp, EmployeeColors.Line)) {
                Column {
                    groups.forEachIndexed { index, group ->
                        if (index > 0) HorizontalDivider(color = EmployeeColors.Line, modifier = Modifier.padding(horizontal = 16.dp))
                        Surface(onClick = { openGroup(group) }, enabled = enabled, color = Color.White) {
                            Row(Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(horizontal = 16.dp, vertical = 14.dp),
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Icon(Icons.Default.FolderOpen, null, tint = EmployeeColors.Primary, modifier = Modifier.size(24.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(group.name, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold)
                                    if (archive.groupComplete(group.id)) Text("Completata", color = EmployeeColors.Success, style = MaterialTheme.typography.labelMedium)
                                }
                                if (archive.groupComplete(group.id)) Icon(Icons.Default.CheckCircle, "Cartella completata", tint = EmployeeColors.Success)
                                Icon(Icons.Default.ChevronRight, null, tint = EmployeeColors.Muted)
                            }
                        }
                    }
                }
            }
        }
        if (sheets.isNotEmpty()) Text("Schede", style = MaterialTheme.typography.labelLarge, color = EmployeeColors.Muted)
        sheets.forEach { sheet ->
            Surface(onClick = { openSheet(sheet) }, enabled = enabled, modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(16.dp), color = Color.White, border = BorderStroke(1.dp, EmployeeColors.Line)) {
                Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("${sheet.place.ifBlank { "Senza luogo" }}\n${sheet.panel}", fontWeight = FontWeight.SemiBold)
                        if (sheet.date != null) Text(verificationDate(sheet.date), style = MaterialTheme.typography.bodySmall, color = EmployeeColors.Muted)
                        Text("${verificationCount(sheet.rows.count { !it.divider })} · ${sheet.rows.count { !it.divider && it.text("esito").isBlank() }} da verificare",
                            style = MaterialTheme.typography.bodySmall, color = EmployeeColors.Muted)
                    }
                    if (sheet.isComplete()) Icon(Icons.Default.CheckCircle, "Scheda completata", tint = EmployeeColors.Success)
                    Icon(Icons.Default.ChevronRight, null, tint = EmployeeColors.Muted)
                }
            }
        }
        if (groups.isEmpty() && sheets.isEmpty()) Text(
            if (search.isNotBlank()) "Nessun risultato. Prova con un altro nome." else if (archive.groups.isEmpty()) "Nessuna tornata attiva. Chiedi all'ufficio di attivarla dal web." else "Nessuna scheda in questa cartella.",
            color = EmployeeColors.Muted
        )
    }
    if (pendingGroup != null || pendingSheet != null) AlertDialog(
        onDismissRequest = { pendingGroup = null; pendingSheet = null },
        title = { Text("Verifiche gia completate") },
        text = { Text(if (pendingGroup != null) "Questa cartella ${pendingGroup!!.name} e' gia stata completata. Vuoi modificare?"
            else "Questa scheda ${pendingSheet!!.place} e' gia stata completata. Vuoi modificare?") },
        confirmButton = { TextButton(enabled = enabled, onClick = {
            pendingGroup?.let { approvedGroup = it.id; onGroup(it.id) }; pendingSheet?.let(onSheet)
            pendingGroup = null; pendingSheet = null
        }) { Text("Si, modifica") } },
        dismissButton = { TextButton(onClick = { pendingGroup = null; pendingSheet = null }) { Text("No") } })
}

@Composable
internal fun VerificationField(label: String, value: String, enabled: Boolean = true, onChange: (String) -> Unit) {
    OutlinedTextField(value, onChange, enabled = enabled, label = { Text(label) }, modifier = Modifier.fillMaxWidth())
}

@Composable
internal fun VerificationRowCard(row: VerificationRow, number: Int, enabled: Boolean = true, onClick: () -> Unit) {
    Surface(onClick = onClick, enabled = enabled, color = Color.White,
        shape = androidx.compose.foundation.shape.RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("$number. ${row.text("ubicazione").ifBlank { "Verifica" }}", fontWeight = FontWeight.Bold)
            Text(listOf(row.text("marca"), row.text("npoli").takeIf { it.isNotBlank() }?.let { "$it poli" }.orEmpty(), row.text("codice")).filter { it.isNotBlank() }.joinToString(" · "))
            Text(row.text("esito").ifBlank { "Da verificare" }, color = when (row.text("esito")) {
                "NON OK" -> EmployeeColors.Error
                "OK" -> EmployeeColors.Success
                else -> EmployeeColors.Muted
            }, fontWeight = FontWeight.Bold)
            Text("Tocca per modificare")
        }
    }
}

internal val VerificationBrands = listOf("ABB", "AVE", "BTicino", "Came", "Chint", "Eaton", "Finder",
    "Gewiss", "Hager", "Legrand", "Merlin Gerin", "MKS", "Nice", "SACE", "Sarel", "Schneider", "Siemens", "Urmet", "Vimar")

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun VerificationRowDialog(row: VerificationRow, onDismiss: () -> Unit, onSave: (VerificationRow) -> Unit) {
    var value by remember(row) { mutableStateOf(row) }
    var error by remember { mutableStateOf<String?>(null) }
    var brandMenu by remember { mutableStateOf(false) }
    var customBrand by remember(row) { mutableStateOf(row.text("marca").isNotBlank() && row.text("marca") !in VerificationBrands) }
    AlertDialog(containerColor = Color.White, onDismissRequest = onDismiss, title = { Text("Modifica verifica") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                VerificationField("Ubicazione", value.text("ubicazione")) { value = value.with("ubicazione", it.uppercase(Locale.ITALIAN)) }
                ExposedDropdownMenuBox(expanded = brandMenu, onExpandedChange = { brandMenu = it }) {
                    OutlinedTextField(
                        value = if (customBrand) "Altro" else value.text("marca"), onValueChange = {}, readOnly = true,
                        label = { Text("Marca") }, trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(brandMenu) },
                        modifier = Modifier.menuAnchor(MenuAnchorType.PrimaryNotEditable).fillMaxWidth()
                    )
                    ExposedDropdownMenu(expanded = brandMenu, onDismissRequest = { brandMenu = false }) {
                        (listOf("") + VerificationBrands + "Altro").forEach { brand ->
                            DropdownMenuItem(text = { Text(brand.ifBlank { "Non specificata" }) }, onClick = {
                                customBrand = brand == "Altro"
                                value = value.with("marca", if (customBrand) "" else brand)
                                brandMenu = false
                            })
                        }
                    }
                }
                if (customBrand) VerificationField("Specifica marca", value.text("marca")) { value = value.with("marca", it) }
                VerificationField("Numero poli (1-6)", value.text("npoli")) { value = value.with("npoli", it) }
                VerificationField("Codice", value.text("codice")) { value = value.with("codice", it.uppercase(Locale.ITALIAN)) }
                Text("Esito", fontWeight = FontWeight.Bold)
                if (value.text("esito").isBlank()) Text("Da verificare: scegli OK oppure NON OK.")
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    FilterChip(value.text("esito") == "OK", { value = value.with("esito", "OK") }, label = { Text("OK") })
                    FilterChip(value.text("esito") == "NON OK", { value = value.with("esito", "NON OK") }, label = { Text("NON OK") })
                }
                if (value.text("esito").isNotBlank()) TextButton(onClick = { value = value.with("esito", "") }) { Text("Annulla esito") }
                if (error != null) Text(error!!, color = EmployeeColors.Error)
            }
        }, confirmButton = { TextButton(onClick = {
            val poles = value.text("npoli")
            if (customBrand && value.text("marca").isBlank()) error = "Specifica la marca oppure scegli una voce dall'elenco."
            else if (poles.isNotBlank() && poles.toIntOrNull() !in 1..6) error = "Numero poli: inserisci un valore da 1 a 6."
            else onSave(value)
        }) { Text("Applica riga") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Annulla") } })
}
