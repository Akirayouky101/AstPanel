package it.zgimpianti.dipendenti

import android.app.Activity
import android.app.DatePickerDialog
import android.Manifest
import android.content.pm.PackageManager
import android.content.Context
import android.net.Uri
import android.graphics.Bitmap
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Paint as AndroidPaint
import android.graphics.Path as AndroidPath
import android.graphics.pdf.PdfDocument
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import it.zgimpianti.attendance.AttendanceHoursRow
import it.zgimpianti.attendance.AttendanceHoursBreakdown
import it.zgimpianti.attendance.attendanceHoursBreakdown
import it.zgimpianti.dipendenti.data.AttendanceEntry
import it.zgimpianti.dipendenti.data.EmployeeCommunication
import it.zgimpianti.dipendenti.data.EmployeeProfile
import it.zgimpianti.dipendenti.data.EmployeeRequest
import it.zgimpianti.dipendenti.data.EmployeeTask
import it.zgimpianti.dipendenti.data.TaskIntervention
import it.zgimpianti.dipendenti.data.TaskSchedule
import it.zgimpianti.dipendenti.data.EmployeeVehicle
import it.zgimpianti.dipendenti.data.EmployeeKit
import it.zgimpianti.dipendenti.data.KitComponent
import it.zgimpianti.dipendenti.data.InventoryComponent
import it.zgimpianti.dipendenti.data.GpsCoordinates
import it.zgimpianti.dipendenti.data.SupabaseRepository
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import it.zgimpianti.dipendenti.data.taskInterventionLabel
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.DirectionsCar
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.MoreVert
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import coil.compose.AsyncImage
import android.content.Intent
import java.io.ByteArrayOutputStream
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.util.Locale

private val ScreenInk = EmployeeColors.Ink
private val ScreenMuted = EmployeeColors.Muted
private val ScreenGreen = EmployeeColors.Primary
private val ScreenLine = EmployeeColors.Line

internal data class TaskInterventionPresentationState(
    val interventions: List<TaskIntervention> = emptyList(),
    val loading: Boolean = false,
    val error: String? = null,
    val onRetry: () -> Unit = {}
)

@Composable
internal fun TaskUpdateDialog(
    task: EmployeeTask,
    saving: Boolean,
    error: String?,
    onDismiss: () -> Unit,
    onManageComponents: () -> Unit,
    workClockContent: @Composable () -> Unit = {},
    interventionState: TaskInterventionPresentationState = TaskInterventionPresentationState(),
    onSave: (String, String, String) -> Unit
) {
    val context = LocalContext.current
    var notes by remember(task.id) { mutableStateOf(task.progressNotes) }
    var startTime by remember(task.id) { mutableStateOf(task.startTime) }
    var endTime by remember(task.id) { mutableStateOf(task.endTime) }
    var showDetails by rememberSaveable(task.id) { mutableStateOf(false) }
    var mapError by remember { mutableStateOf<String?>(null) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier.widthIn(max = 560.dp).fillMaxWidth().padding(horizontal = 12.dp, vertical = 24.dp).heightIn(max = 760.dp),
            shape = RoundedCornerShape(20.dp),
            color = Color.White,
            shadowElevation = 0.dp
        ) {
            Column {
                Row(
                    Modifier.fillMaxWidth().background(ScreenInk).padding(start = 20.dp, end = 8.dp, top = 16.dp, bottom = 16.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text("Dettaglio lavorazione", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        Text(task.title, color = EmployeeColors.PrimarySoft, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    IconButton(onClick = onDismiss, enabled = !saving) { Icon(Icons.Default.Close, contentDescription = "Chiudi", tint = Color.White) }
                }

                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 14.dp)) {
                    workClockContent()
                    Text("Date e orari", color = ScreenInk, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    val schedules = task.schedules.ifEmpty {
                        task.calendarDates.map { date ->
                            TaskSchedule(date, task.startTime.take(5), task.endTime.take(5))
                        }
                    }
                    if (schedules.isEmpty()) {
                        Text("Nessun intervento programmato", color = ScreenMuted, fontSize = 13.sp)
                    } else {
                        schedules.groupBy(TaskSchedule::date).toSortedMap().forEach { (date, daySchedules) ->
                            val times = daySchedules.map { schedule ->
                                listOf(schedule.startTime, schedule.endTime).filter(String::isNotBlank)
                                    .joinToString(" - ").ifBlank { if (schedule.allDay) "Tutto il giorno" else "Orario da definire" }
                            }.distinct().joinToString(", ")
                            Text(
                                "${displayDate(date)} · $times",
                                color = ScreenInk, fontSize = 14.sp, modifier = Modifier.padding(top = 5.dp)
                            )
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    Text("Assegnatari", color = ScreenInk, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    val assignees = task.assigneeNames.ifEmpty { listOfNotNull(task.assigneeName.takeIf(String::isNotBlank)) }
                    Text(assignees.joinToString().ifBlank { "Nessun assegnatario indicato" }, color = ScreenMuted, fontSize = 13.sp)
                    task.teamName.takeIf(String::isNotBlank)?.let {
                        Text("Squadra · $it", color = ScreenMuted, fontSize = 13.sp)
                    }
                    Spacer(Modifier.height(12.dp))
                    Text("Note lavorazione", color = ScreenInk, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    task.description.takeIf(String::isNotBlank)?.let {
                        Text(it, color = ScreenInk, fontSize = 14.sp, modifier = Modifier.padding(top = 5.dp, bottom = 8.dp))
                    }
                    Text("Stato e avanzamento sono gestiti solo dall'amministrazione.", color = ScreenMuted, fontSize = 13.sp)
                    Row(Modifier.fillMaxWidth().padding(bottom = 6.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Stato: ${task.status.replace('_', ' ').replace('-', ' ')}", color = ScreenMuted, fontSize = 13.sp)
                        Text("${task.progress.coerceIn(0, 100)}%", color = ScreenGreen, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                    }
                    Text("Annota il lavoro svolto", color = ScreenMuted, fontSize = 13.sp)
                    OutlinedTextField(value = notes, onValueChange = { notes = it }, modifier = Modifier.fillMaxWidth(), label = { Text("Cosa hai fatto?") }, placeholder = { Text("Aggiungi una nota, se serve") }, minLines = 2, enabled = !saving)
                    Spacer(Modifier.height(12.dp))
                    Text("Storico rientri e manutenzioni", color = ScreenInk, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    when {
                        interventionState.loading -> CircularProgressIndicator(
                            color = ScreenGreen, modifier = Modifier.padding(12.dp).size(22.dp), strokeWidth = 2.dp
                        )
                        interventionState.error != null -> Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(interventionState.error.orEmpty(), color = ScreenMuted, fontSize = 13.sp, modifier = Modifier.weight(1f))
                            TextButton(onClick = interventionState.onRetry) { Text("Riprova") }
                        }
                        interventionState.interventions.isEmpty() -> Text("Nessun rientro o intervento di manutenzione registrato.", color = ScreenMuted, fontSize = 13.sp)
                        else -> interventionState.interventions.forEach { intervention ->
                            Surface(
                                Modifier.fillMaxWidth().padding(top = 8.dp),
                                shape = RoundedCornerShape(12.dp), color = EmployeeColors.Canvas
                            ) {
                                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(taskInterventionLabel(intervention.visitKind, intervention.title), color = ScreenGreen, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                                    Text(intervention.title, color = ScreenInk, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                    Text("Stato · ${intervention.status.replace('_', ' ').replace('-', ' ')}", color = ScreenMuted, fontSize = 12.sp)
                                    intervention.schedules.groupBy(TaskSchedule::date).toSortedMap().forEach { (date, daySchedules) ->
                                        val times = daySchedules.map { schedule ->
                                            listOf(schedule.startTime, schedule.endTime).filter(String::isNotBlank)
                                                .joinToString(" - ").ifBlank { if (schedule.allDay) "Tutto il giorno" else "Orario da definire" }
                                        }.distinct().joinToString(", ")
                                        Text("${displayDate(date)} · $times", color = ScreenInk, fontSize = 12.sp)
                                    }
                                    intervention.assigneeNames.takeIf { it.isNotEmpty() }?.let {
                                        Text("Assegnatari · ${it.joinToString()}", color = ScreenMuted, fontSize = 12.sp)
                                    }
                                    intervention.note.takeIf(String::isNotBlank)?.let {
                                        Text("Nota · $it", color = ScreenInk, fontSize = 12.sp)
                                    }
                                }
                            }
                        }
                    }
                    TextButton(onClick = { showDetails = !showDetails }, modifier = Modifier.fillMaxWidth()) {
                        Text(if (showDetails) "Nascondi dettagli" else "Cliente, componenti e orari")
                        Icon(if (showDetails) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null)
                    }
                    if (showDetails) {
                    if (task.description.isNotBlank()) Text(task.description, color = ScreenInk, fontSize = 14.sp, modifier = Modifier.padding(bottom = 12.dp))
                    if (task.clientName.isNotBlank() || task.teamName.isNotBlank()) {
                        Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(12.dp), color = EmployeeColors.Canvas) {
                            Column(Modifier.padding(12.dp)) {
                                if (task.clientName.isNotBlank()) Text("Cliente · ${task.clientName}", color = ScreenInk, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                val clientLocation = listOf(task.clientAddress, task.clientCity).filter(String::isNotBlank).joinToString(", ")
                                if (clientLocation.isNotBlank()) {
                                    Text(clientLocation, color = ScreenMuted, fontSize = 12.sp)
                                    TextButton(onClick = {
                                        val mapUrl = "https://www.google.com/maps/search/?api=1&query=${Uri.encode(clientLocation)}"
                                        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(mapUrl))) }.onFailure { mapError = "Impossibile aprire le mappe." }
                                    }) { Text("Apri in Google Maps", color = ScreenGreen) }
                                }
                                if (task.teamName.isNotBlank()) Text("Squadra · ${task.teamName}", color = ScreenMuted, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                                if (task.assigneeName.isNotBlank()) Text("Assegnato a · ${task.assigneeName}", color = ScreenMuted, fontSize = 12.sp)
                            }
                        }
                    }
                    Spacer(Modifier.height(10.dp))
                    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(12.dp), color = EmployeeColors.Canvas) {
                        Column(Modifier.fillMaxWidth().padding(12.dp)) {
                            Text("Componenti utilizzati", color = ScreenInk, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                            if (task.components.isEmpty()) {
                                Text("Nessun componente aggiunto", color = ScreenMuted, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp))
                            } else {
                                task.components.forEach { component -> Text("${component.name} × ${component.quantity} ${component.unit}", color = ScreenInk, fontSize = 12.sp, modifier = Modifier.padding(top = 4.dp)) }
                            }
                            TextButton(onClick = onManageComponents, enabled = !saving) {
                                Text("Gestisci componenti", color = ScreenGreen)
                            }
                        }
                    }

                    Spacer(Modifier.height(12.dp))
                    Text("ORARI PIANIFICATI", color = ScreenMuted, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(4.dp))
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                        OutlinedTextField(startTime, { startTime = it }, modifier = Modifier.weight(1f), label = { Text("Inizio") }, placeholder = { Text("08:00") }, singleLine = true, enabled = !saving)
                        OutlinedTextField(endTime, { endTime = it }, modifier = Modifier.weight(1f), label = { Text("Fine") }, placeholder = { Text("17:30") }, singleLine = true, enabled = !saving)
                    }

                    }
                    if (!error.isNullOrBlank()) {
                        Spacer(Modifier.height(8.dp))
                        Text(error, color = Color(0xFFB42318), fontSize = 13.sp)
                    }
                    if (mapError != null) FeedbackCard(mapError.orEmpty())
                }

                Row(Modifier.fillMaxWidth().background(Color(0xFFF8FAFC)).padding(horizontal = 16.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                    TextButton(onClick = onDismiss, enabled = !saving, modifier = Modifier.weight(1f)) { Text("Annulla") }
                    Button(onClick = { onSave(notes, startTime, endTime) }, enabled = !saving, modifier = Modifier.weight(1f).heightIn(min = 52.dp)) {
                        if (saving) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = Color.White)
                        else Text("Salva")
                    }
                }
            }
        }
    }
}

@Composable
internal fun TaskComponentsDialog(
    task: EmployeeTask,
    inventory: List<InventoryComponent>,
    loading: Boolean,
    saving: Boolean,
    error: String?,
    onDismiss: () -> Unit,
    onSave: (String?, String, Int) -> Unit,
    onRemove: (String) -> Unit
) {
    var search by rememberSaveable(task.id) { mutableStateOf("") }
    val quantities = remember(task.id) { mutableStateMapOf<String, String>() }
    val query = search.trim().lowercase()
    val filtered = inventory.filter { component ->
        query.isBlank() || listOf(component.name, component.code, component.description, component.category)
            .any { it.lowercase().contains(query) }
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp).widthIn(max = 480.dp).heightIn(max = 760.dp),
            shape = RoundedCornerShape(18.dp),
            color = Color.White,
            shadowElevation = 16.dp
        ) {
            Column(Modifier.fillMaxWidth().padding(16.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Componenti lavorazione", color = ScreenInk, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        Text(task.title, color = ScreenMuted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    TextButton(onClick = onDismiss, enabled = !saving) { Text("Chiudi") }
                }
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = search,
                    onValueChange = { search = it },
                    modifier = Modifier.fillMaxWidth(),
                    label = { Text("Cerca in magazzino") },
                    singleLine = true
                )
                if (!error.isNullOrBlank()) {
                    Text(error, color = Color(0xFFB42318), fontSize = 12.sp, modifier = Modifier.padding(top = 7.dp))
                }
                Spacer(Modifier.height(8.dp))
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    when {
                        loading -> CircularProgressIndicator(color = ScreenGreen, modifier = Modifier.size(24.dp))
                        filtered.isEmpty() -> Text("Nessun componente trovato", color = ScreenMuted, fontSize = 13.sp)
                        else -> filtered.forEach { component ->
                            val current = task.components.firstOrNull { it.componentId == component.id }
                            val quantity = quantities[component.id] ?: current?.quantity?.toString() ?: "1"
                            Surface(
                                modifier = Modifier.fillMaxWidth(),
                                shape = RoundedCornerShape(12.dp),
                                color = if (current != null) Color(0xFFF0FDF4) else Color(0xFFF8FAF9),
                                border = BorderStroke(1.dp, if (current != null) Color(0xFFBBF7D0) else ScreenLine)
                            ) {
                                Column(Modifier.padding(11.dp)) {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Column(Modifier.weight(1f)) {
                                            Text(component.name, color = ScreenInk, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                            Text(listOf(component.code, component.category).filter(String::isNotBlank).joinToString(" · "), color = ScreenMuted, fontSize = 11.sp)
                                        }
                                        if (current != null) Text("In uso", color = EmployeeColors.Success, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                                    }
                                    if (component.description.isNotBlank()) {
                                        Text(component.description, color = ScreenMuted, fontSize = 11.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 3.dp))
                                    }
                                    Text(
                                        "Disponibili ${component.availableStock} ${component.unit}" +
                                            if (component.minimumStock > 0.0) " · Minimo ${component.minimumStock}" else "",
                                        color = if (component.availableStock <= component.minimumStock) Color(0xFFB42318) else ScreenMuted,
                                        fontSize = 11.sp,
                                        modifier = Modifier.padding(top = 5.dp)
                                    )
                                    Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        OutlinedTextField(
                                            value = quantity,
                                            onValueChange = { value -> quantities[component.id] = value.filter(Char::isDigit).take(5) },
                                            modifier = Modifier.weight(1f),
                                            label = { Text("Quantità (${component.unit})") },
                                            singleLine = true,
                                            enabled = !saving,
                                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number)
                                        )
                                        Button(
                                            onClick = { onSave(current?.rowId, component.id, quantity.toIntOrNull() ?: 0) },
                                            enabled = !saving && component.availableStock > 0.0 && quantity.toIntOrNull() != null
                                        ) {
                                            Text(if (current == null) "Aggiungi" else "Salva")
                                        }
                                        if (current != null) {
                                            TextButton(onClick = { onRemove(current.rowId) }, enabled = !saving) { Text("Rimuovi", color = Color(0xFFB42318)) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if (saving) {
                    Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.Center) {
                        CircularProgressIndicator(color = ScreenGreen, modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                    }
                }
            }
        }
    }
}

@Composable
internal fun SignatureDialog(
    task: EmployeeTask,
    saving: Boolean,
    error: String?,
    onDismiss: () -> Unit,
    onSave: (String) -> Unit
) {
    var strokes by remember(task.id) { mutableStateOf<List<List<Offset>>>(emptyList()) }
    var currentStroke by remember(task.id) { mutableStateOf<List<Offset>>(emptyList()) }
    var canvasSize by remember(task.id) { mutableStateOf(IntSize.Zero) }
    val allStrokes = strokes + listOfNotNull(currentStroke.takeIf { it.isNotEmpty() })

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Firma cliente") },
        text = {
            Column {
                Text(task.title, color = ScreenMuted, fontSize = 13.sp)
                Spacer(Modifier.height(10.dp))
                Canvas(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(210.dp)
                        .onSizeChanged { canvasSize = it }
                        .pointerInput(task.id) {
                            detectDragGestures(
                                onDragStart = { currentStroke = listOf(it) },
                                onDrag = { change, _ ->
                                    change.consume()
                                    currentStroke = currentStroke + change.position
                                },
                                onDragEnd = {
                                    if (currentStroke.size > 1) strokes = strokes + listOf(currentStroke)
                                    currentStroke = emptyList()
                                },
                                onDragCancel = { currentStroke = emptyList() }
                            )
                        }
                ) {
                    drawRect(Color.White)
                    drawRect(Color(0xFFD5DED9), style = androidx.compose.ui.graphics.drawscope.Stroke(width = 1.dp.toPx()))
                    allStrokes.forEach { stroke ->
                        stroke.zipWithNext().forEach { (start, end) ->
                            drawLine(ScreenGreen, start, end, strokeWidth = 4.dp.toPx(), cap = StrokeCap.Round)
                        }
                    }
                }
                TextButton(onClick = { strokes = emptyList(); currentStroke = emptyList() }, enabled = !saving) { Text("Cancella firma") }
                Text("La firma verrà salvata nel report della lavorazione.", color = ScreenMuted, fontSize = 11.sp)
                if (error != null) FeedbackCard(error)
            }
        },
        confirmButton = {
            Button(
                onClick = {
                    val data = createSignatureDataUrl(allStrokes, canvasSize)
                    if (data != null) onSave(data)
                },
                enabled = !saving && strokes.isNotEmpty() && canvasSize.width > 0
            ) {
                if (saving) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = Color.White)
                else Text("Salva e genera PDF")
            }
        },
        dismissButton = { TextButton(onClick = onDismiss, enabled = !saving) { Text("Annulla") } }
    )
}

private fun createSignatureDataUrl(strokes: List<List<Offset>>, size: IntSize): String? {
    if (strokes.isEmpty() || size.width <= 0 || size.height <= 0) return null
    val bitmap = Bitmap.createBitmap(size.width, size.height, Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(bitmap)
    canvas.drawColor(android.graphics.Color.WHITE)
    val paint = AndroidPaint(AndroidPaint.ANTI_ALIAS_FLAG).apply {
        color = android.graphics.Color.rgb(18, 45, 117)
        style = AndroidPaint.Style.STROKE
        strokeWidth = 5f
        strokeCap = AndroidPaint.Cap.ROUND
        strokeJoin = AndroidPaint.Join.ROUND
    }
    strokes.forEach { points ->
        if (points.size == 1) {
            canvas.drawPoint(points.first().x, points.first().y, paint)
        } else {
            val path = AndroidPath().apply {
                moveTo(points.first().x, points.first().y)
                points.drop(1).forEach { lineTo(it.x, it.y) }
            }
            canvas.drawPath(path, paint)
        }
    }
    val output = ByteArrayOutputStream()
    bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)
    bitmap.recycle()
    return "data:image/png;base64,${Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP)}"
}

@Composable
internal fun CalendarScreen(
    tasks: List<EmployeeTask>,
    loading: Boolean = false,
    error: String? = null,
    onRetry: () -> Unit = {},
    onOpenTask: (EmployeeTask) -> Unit
) {
    var monthText by rememberSaveable { mutableStateOf(YearMonth.now(java.time.ZoneId.of("Europe/Rome")).toString()) }
    val month = runCatching { YearMonth.parse(monthText) }.getOrDefault(YearMonth.now(java.time.ZoneId.of("Europe/Rome")))
    var selectedDate by rememberSaveable { mutableStateOf(LocalDate.now().toString()) }
    val monthTasks = tasks.filter { task -> task.calendarDates.any { it.take(7) == month.toString() } }
    val dayTasks = monthTasks.filter { selectedDate in it.calendarDates }

    SectionHeading("Calendario", "Scegli un giorno e apri il lavoro.")
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = { val previous = month.minusMonths(1); monthText = previous.toString(); selectedDate = previous.atDay(1).toString() }) { Icon(Icons.Default.ChevronLeft, "Mese precedente") }
        Text(month.atDay(1).format(DateTimeFormatter.ofPattern("MMMM yyyy", Locale.ITALIAN)).replaceFirstChar { it.titlecase(Locale.ITALIAN) }, color = ScreenInk, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        IconButton(onClick = { val next = month.plusMonths(1); monthText = next.toString(); selectedDate = next.atDay(1).toString() }) { Icon(Icons.Default.ChevronRight, "Mese successivo") }
    }
    TextButton(onClick = { monthText = YearMonth.now().toString(); selectedDate = LocalDate.now().toString() }) { Text("Torna a oggi") }
    val offset = month.atDay(1).dayOfWeek.value - 1
    val days = List<LocalDate?>(offset) { null } + (1..month.lengthOfMonth()).map { month.atDay(it) }
    Surface(color = Color.White, shape = RoundedCornerShape(20.dp), border = BorderStroke(1.dp, ScreenLine)) {
    Column(Modifier.padding(8.dp)) {
        Row(Modifier.fillMaxWidth()) {
            listOf("L", "M", "M", "G", "V", "S", "D").forEach { day ->
                Text(day, color = ScreenMuted, fontSize = 12.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center, modifier = Modifier.weight(1f).padding(vertical = 8.dp))
            }
        }
        days.chunked(7).forEach { week ->
            Row(Modifier.fillMaxWidth()) {
                week.forEach { date ->
                    if (date == null) Spacer(Modifier.weight(1f))
                    else {
                        val dayHasTasks = monthTasks.any { date.toString() in it.calendarDates }
                        Surface(
                            onClick = { selectedDate = date.toString() },
                            modifier = Modifier.weight(1f).semantics {
                                contentDescription = date.format(DateTimeFormatter.ofPattern("EEEE d MMMM yyyy", Locale.ITALIAN)) + if (dayHasTasks) ", lavori pianificati" else ""
                                selected = selectedDate == date.toString()
                            },
                            shape = RoundedCornerShape(12.dp),
                            color = if (selectedDate == date.toString()) ScreenGreen else Color.Transparent
                        ) {
                            Column(Modifier.heightIn(min = 52.dp).padding(vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                Text(date.dayOfMonth.toString(), color = if (selectedDate == date.toString()) Color.White else ScreenInk, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                if (dayHasTasks) Box(Modifier.padding(top = 4.dp).size(4.dp).background(if (selectedDate == date.toString()) Color.White else ScreenGreen, CircleShape))
                            }
                        }
                    }
                }
                repeat(7 - week.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
    }
    Spacer(Modifier.height(18.dp))
    Text(LocalDate.parse(selectedDate).format(DateTimeFormatter.ofPattern("EEEE d MMMM", Locale.ITALIAN)).replaceFirstChar { it.titlecase(Locale.ITALIAN) }, color = ScreenInk, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
    Spacer(Modifier.height(10.dp))
    when {
        loading -> LoadingMark()
        error != null -> FeedbackCard(error, onRetry)
        dayTasks.isEmpty() -> FeedbackCard("Nessun lavoro pianificato per questo giorno.", isError = false)
        else -> dayTasks.forEach { task -> TaskCard(task, onClick = { onOpenTask(task) }) }
    }
}

@Composable
internal fun RequestsScreen(employee: EmployeeProfile) {
    var requests by remember { mutableStateOf<List<EmployeeRequest>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var showForm by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    fun reload() {
        scope.launch {
            loading = true
            runCatching { SupabaseRepository.loadRequests(employee.id) }
                .onSuccess { requests = it; error = null }
                .onFailure { error = it.screenMessage() }
            loading = false
        }
    }
    LaunchedEffect(employee.id) { reload() }

    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Le tue richieste", color = ScreenInk, fontSize = 26.sp, fontWeight = FontWeight.Bold)
        Text("Controlla lo stato e le risposte dell'ufficio.", color = ScreenMuted, fontSize = 14.sp)
        Button(
            onClick = { error = null; showForm = true },
            modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
            shape = RoundedCornerShape(12.dp)
        ) { Text("Nuova richiesta") }
        TextButton(onClick = ::reload, enabled = !loading && !saving) { Text("Aggiorna richieste") }
    }
    Spacer(Modifier.height(14.dp))
    when {
        loading -> LoadingMark()
        error != null && !showForm -> FeedbackCard(error.orEmpty(), onRetry = ::reload)
        requests.isEmpty() -> FeedbackCard("Non hai ancora inviato richieste.", isError = false)
        else -> requests.forEach { RequestCard(it) }
    }
    if (showForm) {
        NewRequestDialog(
            saving = saving,
            error = error,
            onDismiss = { if (!saving) showForm = false },
            onCreate = { type, title, description, startDate, endDate ->
                scope.launch {
                    saving = true
                    error = null
                    runCatching { SupabaseRepository.createRequest(employee.id, type, title, description, startDate, endDate) }
                        .onSuccess { showForm = false; reload() }
                        .onFailure { error = it.screenMessage() }
                    saving = false
                }
            }
        )
    }
}

@Composable
internal fun NewRequestDialog(
    saving: Boolean,
    error: String?,
    onDismiss: () -> Unit,
    onCreate: (String, String, String, String, String) -> Unit
) {
    val context = LocalContext.current
    var type by rememberSaveable { mutableStateOf("ferie") }
    var title by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    var startDate by rememberSaveable { mutableStateOf("") }
    var endDate by rememberSaveable { mutableStateOf("") }
    val validDates = startDate.isBlank() || endDate.isBlank() || endDate >= startDate
    Dialog(
        onDismissRequest = { if (!saving) onDismiss() },
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier.widthIn(max = 560.dp).fillMaxWidth()
                .imePadding().padding(horizontal = 12.dp, vertical = 16.dp).heightIn(max = 760.dp),
            shape = RoundedCornerShape(24.dp),
            color = Color.White
        ) {
            Column {
                Row(
                    Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 12.dp, bottom = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text("Nuova richiesta", color = ScreenInk, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                        Text("Invia i dettagli all'ufficio.", color = ScreenMuted, fontSize = 14.sp)
                    }
                    IconButton(onClick = onDismiss, enabled = !saving) {
                        Icon(Icons.Default.Close, contentDescription = "Chiudi richiesta", tint = ScreenMuted)
                    }
                }
                HorizontalDivider(color = ScreenLine)
                Column(
                    Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())
                        .padding(horizontal = 20.dp, vertical = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Text("Di cosa hai bisogno?", color = ScreenInk, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        listOf("ferie", "permessi", "materiali", "veicoli", "straordinari").chunked(2).forEach { items ->
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                items.forEach { item ->
                                    FilterChip(
                                        selected = type == item,
                                        onClick = { type = item },
                                        enabled = !saving,
                                        modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                                        shape = RoundedCornerShape(12.dp),
                                        label = { Text(item.replaceFirstChar { it.titlecase(Locale.ITALIAN) }) }
                                    )
                                }
                                if (items.size == 1) Spacer(Modifier.weight(1f))
                            }
                        }
                    }
                    Text("Dettagli", color = ScreenInk, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                    OutlinedTextField(
                        title, { title = it }, modifier = Modifier.fillMaxWidth(),
                        label = { Text("Titolo") }, singleLine = true, enabled = !saving,
                        shape = RoundedCornerShape(12.dp)
                    )
                    OutlinedTextField(
                        description, { description = it }, modifier = Modifier.fillMaxWidth(),
                        label = { Text("Descrizione") }, minLines = 3, maxLines = 5,
                        enabled = !saving, shape = RoundedCornerShape(12.dp)
                    )
                    Text("Periodo", color = ScreenInk, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                    Text("Le date sono facoltative.", color = ScreenMuted, fontSize = 13.sp)
                    OutlinedButton(
                        onClick = {
                            val initial = startDate.takeIf(String::isNotBlank)?.let(LocalDate::parse) ?: LocalDate.now()
                            DatePickerDialog(context, { _, year, month, day ->
                                startDate = LocalDate.of(year, month + 1, day).toString()
                            }, initial.year, initial.monthValue - 1, initial.dayOfMonth).show()
                        },
                        enabled = !saving,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
                        shape = RoundedCornerShape(12.dp)
                    ) { Text(if (startDate.isBlank()) "Scegli data inizio" else "Dal ${displayDate(startDate)}") }
                    OutlinedButton(
                        onClick = {
                            val initial = (endDate.ifBlank { startDate }).takeIf(String::isNotBlank)?.let(LocalDate::parse) ?: LocalDate.now()
                            DatePickerDialog(context, { _, year, month, day ->
                                endDate = LocalDate.of(year, month + 1, day).toString()
                            }, initial.year, initial.monthValue - 1, initial.dayOfMonth).show()
                        },
                        enabled = !saving,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
                        shape = RoundedCornerShape(12.dp)
                    ) { Text(if (endDate.isBlank()) "Scegli data fine" else "Al ${displayDate(endDate)}") }
                    if (startDate.isNotBlank() || endDate.isNotBlank()) {
                        TextButton(onClick = { startDate = ""; endDate = "" }, enabled = !saving) { Text("Rimuovi date") }
                    }
                    if (!validDates) Text("La data di fine deve essere successiva o uguale all'inizio.", color = EmployeeColors.Error)
                    if (error != null) FeedbackCard(error)
                }
                HorizontalDivider(color = ScreenLine)
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Button(
                        onClick = { onCreate(type, title.trim(), description.trim(), startDate, endDate) },
                        enabled = !saving && title.isNotBlank() && description.isNotBlank() && validDates,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
                        shape = RoundedCornerShape(12.dp)
                    ) { Text(if (saving) "Invio in corso..." else "Invia richiesta") }
                    TextButton(onClick = onDismiss, enabled = !saving, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                        Text("Annulla")
                    }
                }
            }
        }
    }
}

@Composable
internal fun RequestCard(request: EmployeeRequest) {
    val statusColor = request.status.statusColor()
    Surface(
        Modifier.fillMaxWidth().padding(bottom = 16.dp),
        shape = RoundedCornerShape(20.dp),
        color = Color.White,
        border = BorderStroke(1.dp, ScreenLine)
    ) {
        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    request.type.replaceFirstChar { it.titlecase(Locale.ITALIAN) },
                    color = ScreenMuted, fontSize = 13.sp, fontWeight = FontWeight.Medium
                )
                Text(request.title, color = ScreenInk, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                Surface(shape = RoundedCornerShape(8.dp), color = statusColor.copy(alpha = 0.12f)) {
                    Text(
                        if (request.status == "pendente") "In attesa di risposta"
                        else request.status.replaceFirstChar { it.titlecase(Locale.ITALIAN) },
                        color = statusColor, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp)
                    )
                }
            }
            if (request.startDate != null || request.endDate != null) {
                HorizontalDivider(color = ScreenLine)
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("Periodo richiesto", color = ScreenMuted, fontSize = 12.sp)
                    request.startDate?.let { Text("Dal ${displayDate(it)}", color = ScreenInk, fontSize = 14.sp) }
                    request.endDate?.let { Text("Al ${displayDate(it)}", color = ScreenInk, fontSize = 14.sp) }
                }
            }
            if (request.description.isNotBlank()) {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("La tua richiesta", color = ScreenMuted, fontSize = 12.sp)
                    Text(request.description, color = ScreenInk, fontSize = 15.sp)
                }
            }
            if (request.response.isNotBlank()) {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(12.dp),
                    color = EmployeeColors.PrimarySoft
                ) {
                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("Risposta dell'ufficio", color = ScreenGreen, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                        Text(request.response, color = ScreenInk, fontSize = 15.sp)
                    }
                }
            }
        }
    }
}

@Composable
internal fun CommunicationsScreen(employee: EmployeeProfile) {
    var messages by remember { mutableStateOf<List<EmployeeCommunication>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var filter by rememberSaveable { mutableStateOf("Tutte") }
    val scope = rememberCoroutineScope()
    fun reload() {
        scope.launch {
            loading = true
            runCatching { SupabaseRepository.loadCommunications(employee) }
                .onSuccess { messages = it; error = null }
                .onFailure { error = it.screenMessage() }
            loading = false
        }
    }
    LaunchedEffect(employee.id) { reload() }

    SectionHeading("Avvisi", "Le comunicazioni della tua azienda.")
    TextButton(onClick = ::reload, enabled = !loading) { Text("Aggiorna avvisi") }
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        listOf("Tutte", "Da leggere", "Lette", "Archiviate", "Eliminate").forEach { value ->
            FilterChip(selected = filter == value, onClick = { filter = value }, label = { Text(value, fontSize = 12.sp) })
        }
    }
    Spacer(Modifier.height(10.dp))
    val visible = messages.filter {
        when (filter) {
            "Da leggere" -> !it.isRead && !it.isDeleted
            "Lette" -> it.isRead && !it.isDeleted
            "Archiviate" -> it.isArchived && !it.isDeleted
            "Eliminate" -> it.isDeleted
            else -> !it.isDeleted
        }
    }
    when {
        loading -> LoadingMark()
        error != null -> FeedbackCard(error.orEmpty(), onRetry = ::reload)
        visible.isEmpty() -> FeedbackCard("Nessun avviso in questa vista.", isError = false)
        else -> visible.forEach { message ->
            CommunicationCard(
                message = message,
                onRead = { setMessageState(message, employee, "read", scope, ::reload) { error = it } },
                onUnread = { setMessageState(message, employee, "unread", scope, ::reload) { error = it } },
                onArchive = { setMessageState(message, employee, "archive", scope, ::reload) { error = it } },
                onDelete = { setMessageState(message, employee, "delete", scope, ::reload) { error = it } }
            )
        }
    }
}

@Composable
private fun CommunicationCard(
    message: EmployeeCommunication,
    onRead: () -> Unit,
    onUnread: () -> Unit,
    onArchive: () -> Unit,
    onDelete: () -> Unit
) {
    var expanded by rememberSaveable(message.id) { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var attachmentError by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val accent = if (message.isRead) ScreenLine else ScreenGreen
    Surface(Modifier.fillMaxWidth().padding(bottom = 12.dp), shape = RoundedCornerShape(20.dp), color = Color.White, border = BorderStroke(1.dp, accent)) {
        Column(Modifier.padding(18.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(38.dp).clip(RoundedCornerShape(10.dp)).background(EmployeeColors.PrimarySoft), contentAlignment = Alignment.Center) {
                        Icon(Icons.Default.Notifications, null, tint = ScreenGreen, modifier = Modifier.size(22.dp))
                    }
                    Spacer(Modifier.width(10.dp))
                    Text(message.title, color = ScreenInk, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                Box {
                    IconButton(onClick = { menuOpen = true }) { Icon(Icons.Default.MoreVert, "Azioni avviso") }
                    DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                        if (message.isRead && !message.isArchived && !message.isDeleted) DropdownMenuItem(text = { Text("Segna da leggere") }, onClick = { menuOpen = false; onUnread() })
                        if (!message.isDeleted) {
                            DropdownMenuItem(text = { Text(if (message.isArchived) "Ripristina" else "Archivia") }, onClick = { menuOpen = false; onArchive() })
                            DropdownMenuItem(text = { Text("Elimina", color = EmployeeColors.Error) }, onClick = { menuOpen = false; confirmDelete = true })
                        }
                    }
                }
            }
            Spacer(Modifier.height(4.dp))
            Text("${if (message.isRead) "Letto" else "Da leggere"} · ${displayDate(message.date)} · ${message.priority}", color = ScreenMuted, fontSize = 12.sp)
            Spacer(Modifier.height(7.dp))
            Text(message.content.stripHtml(), color = ScreenInk, fontSize = 14.sp, maxLines = if (expanded) Int.MAX_VALUE else 3)
            if (expanded) message.attachments.forEach { attachment ->
                if (!attachment.url.isNullOrBlank()) {
                    TextButton(onClick = {
                        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(attachment.url))) }.onFailure { attachmentError = "Impossibile aprire l'allegato." }
                    }) { Text("Allegato: ${attachment.name}", color = ScreenGreen) }
                } else Text(attachment.name, color = ScreenMuted, fontSize = 12.sp)
            }
            TextButton(onClick = { expanded = !expanded; if (expanded && !message.isRead) onRead() }, modifier = Modifier.fillMaxWidth()) { Text(if (expanded) "Chiudi avviso" else "Leggi avviso") }
            if (attachmentError != null) FeedbackCard(attachmentError.orEmpty())
        }
    }
    if (confirmDelete) AlertDialog(
        onDismissRequest = { confirmDelete = false },
        title = { Text("Eliminare questo avviso?") },
        text = { Text(message.title) },
        confirmButton = { TextButton(onClick = { confirmDelete = false; onDelete() }) { Text("Elimina") } },
        dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Annulla") } }
    )
}

private fun setMessageState(
    message: EmployeeCommunication,
    employee: EmployeeProfile,
    action: String,
    scope: kotlinx.coroutines.CoroutineScope,
    reload: () -> Unit,
    onError: (String) -> Unit
) {
    scope.launch {
        runCatching {
            when (action) {
                "read" -> SupabaseRepository.setCommunicationRead(message.id, employee.id, true)
                "unread" -> SupabaseRepository.setCommunicationRead(message.id, employee.id, false)
                "archive" -> SupabaseRepository.setCommunicationArchived(message.id, employee.id, !message.isArchived)
                "delete" -> SupabaseRepository.deleteCommunicationForEmployee(message.id, employee.id)
            }
        }.onSuccess { reload() }.onFailure { onError(it.screenMessage()) }
    }
}

@Composable
internal fun AttendanceScreen(employee: EmployeeProfile, revision: Int, onChanged: () -> Unit, proposals: AttendanceProposalsState) {
    val lifecycleOwner = LocalLifecycleOwner.current
    val context = LocalContext.current
    var monthText by rememberSaveable { mutableStateOf(YearMonth.now().toString()) }
    val month = runCatching { YearMonth.parse(monthText) }.getOrDefault(YearMonth.now())
    var entries by remember { mutableStateOf<List<AttendanceEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var reportError by remember { mutableStateOf<String?>(null) }
    var reportSaving by remember { mutableStateOf(false) }
    var reportMonth by remember { mutableStateOf(month) }
    var correctionEntry by remember { mutableStateOf<AttendanceEntry?>(null) }
    val scope = rememberCoroutineScope()
    val reportPicker = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/pdf")) { uri ->
        if (uri != null) {
            val selectedMonth = reportMonth
            scope.launch {
                reportSaving = true
                reportError = null
                try {
                    val records = SupabaseRepository.loadAttendance(employee.id, selectedMonth.atDay(1).toString())
                    val pdf = attendanceReportPdf(employee.displayName, selectedMonth, records)
                    val output = context.contentResolver.openOutputStream(uri)
                        ?: error("Impossibile aprire il file selezionato.")
                    output.use { it.write(pdf) }
                } catch (e: Exception) {
                    if (e is kotlinx.coroutines.CancellationException) throw e
                    reportError = "Impossibile salvare il PDF: ${e.screenMessage()}"
                } finally {
                    reportSaving = false
                }
            }
        }
    }
    fun reload() {
        scope.launch {
            loading = true
            runCatching { SupabaseRepository.loadAttendance(employee.id, month.atDay(1).toString()) }
                .onSuccess { entries = it; error = null }
                .onFailure { entries = emptyList(); error = it.screenMessage() }
            loading = false
        }
    }
    LaunchedEffect(employee.id, monthText, revision) {
        while (true) {
            reload()
            delay(30_000)
        }
    }
    DisposableEffect(lifecycleOwner, employee.id, monthText) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) reload()
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    val monthApproved = entries.filter { it.approvalStatus in setOf("approved", "approvato") }
    val hoursBreakdown = attendanceHoursBreakdown(monthApproved.map { entry ->
        AttendanceHoursRow(
            userId = employee.id,
            day = entry.date,
            shiftDay = entry.shiftDate,
            entry = entry.checkIn,
            exit = entry.checkOut,
            exitDay = entry.exitDate,
            startedAt = entry.startedAt,
            endedAt = entry.endedAt,
            breakStart = entry.breakStart,
            breakEnd = entry.breakEnd,
            breakMinutes = entry.breakMinutes,
            breakStartedAt = entry.breakStartedAt,
            breakEndedAt = entry.breakEndedAt,
            calculationVersion = entry.calculationVersion,
            hours = entry.workedHours
        )
    })
    val leaveDays = monthApproved.count { it.type in setOf("ferie", "permesso") }
    SectionHeading("Orari e timbrature", "Il turno di oggi e il tuo storico.")
    TodayAttendanceCard(employee, revision, onChanged)
    Spacer(Modifier.height(24.dp))
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = { monthText = month.minusMonths(1).toString() }) { Icon(Icons.Default.ChevronLeft, "Mese precedente") }
        Text(month.atDay(1).format(DateTimeFormatter.ofPattern("MMMM yyyy", Locale.ITALIAN)).replaceFirstChar { it.titlecase(Locale.ITALIAN) }, color = ScreenInk, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        IconButton(onClick = { monthText = month.plusMonths(1).toString() }) { Icon(Icons.Default.ChevronRight, "Mese successivo") }
    }
    OutlinedButton(enabled = !reportSaving, onClick = {
        reportMonth = month
        reportPicker.launch("orari_${month}.pdf")
    }, modifier = Modifier.fillMaxWidth()) {
        Text(if (reportSaving) "Preparazione PDF..." else "Scarica report PDF")
    }
    reportError?.let { FeedbackCard(it) }
    if (error != null) FeedbackCard(error.orEmpty(), onRetry = ::reload)
    if (!loading && error == null) {
    AttendanceMonthSummary(hoursBreakdown, leaveDays)
    }
    Spacer(Modifier.height(16.dp))
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        Column {
            Text("Dettaglio mensile", color = ScreenInk, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            Text("Registro timbrature approvate e in attesa", color = ScreenMuted, fontSize = 12.sp)
        }
        Text("${entries.size}", color = ScreenGreen, fontSize = 20.sp, fontWeight = FontWeight.Bold)
    }
    Spacer(Modifier.height(9.dp))
    when {
        loading -> LoadingMark()
        error != null -> Unit
        entries.isEmpty() -> FeedbackCard("Nessuna timbratura questo mese.", isError = false)
        else -> entries.forEach {
            AttendanceCard(it)
            TextButton(onClick = { correctionEntry = it }) { Text("Richiedi correzione") }
        }
    }
    correctionEntry?.let { entry ->
        AttendanceCorrectionDialog(entry.id, null, attendanceCorrectionInitial(entry),
            onDismiss = { correctionEntry = null },
            onSaved = { correctionEntry = null; scope.launch { proposals.refresh() } })
    }
}

private fun attendanceReportPdf(name: String, month: YearMonth, entries: List<AttendanceEntry>): ByteArray {
    val breakdown = attendanceHoursBreakdown(entries.filter {
        it.approvalStatus.lowercase() in setOf("approved", "approvato")
    }.map { entry ->
        AttendanceHoursRow(userId = "", day = entry.date, shiftDay = entry.shiftDate,
            entry = entry.checkIn, exit = entry.checkOut, exitDay = entry.exitDate,
            startedAt = entry.startedAt, endedAt = entry.endedAt, breakStart = entry.breakStart,
            breakEnd = entry.breakEnd, breakMinutes = entry.breakMinutes,
            breakStartedAt = entry.breakStartedAt, breakEndedAt = entry.breakEndedAt,
            calculationVersion = entry.calculationVersion, hours = entry.workedHours)
    })
    val document = PdfDocument()
    val paint = AndroidPaint(AndroidPaint.ANTI_ALIAS_FLAG).apply { textSize = 11f }
    var page: PdfDocument.Page? = null
    var y = 0f
    var pageNumber = 0
    fun startPage() {
        page?.let(document::finishPage)
        pageNumber++
        page = document.startPage(PdfDocument.PageInfo.Builder(595, 842, pageNumber).create())
        y = 40f
    }
    fun line(value: String, bold: Boolean = false) {
        paint.typeface = if (bold) android.graphics.Typeface.DEFAULT_BOLD else android.graphics.Typeface.DEFAULT
        var remaining = value
        do {
            if (page == null || y > 800f) startPage()
            val count = if (remaining.isEmpty()) 0 else paint.breakText(remaining, true, 515f, null).coerceAtLeast(1)
            page!!.canvas.drawText(remaining.substring(0, count), 40f, y, paint)
            remaining = remaining.substring(count)
            y += 17f
        } while (remaining.isNotEmpty())
    }
    fun hours(value: Double) = String.format(Locale.ITALIAN, "%.2f h", value)
    try {
        line("Report orari - ${month.format(DateTimeFormatter.ofPattern("MMMM yyyy", Locale.ITALIAN))}", true)
        line("Dipendente: $name")
        line("Riepilogo delle timbrature approvate", true)
        line("Ordinarie ${hours(breakdown.ordinary)}   Straordinarie ${hours(breakdown.overtime)}   Festive ${hours(breakdown.festive)}")
        line("Notturne ${hours(breakdown.night)} (di cui festive ${hours(breakdown.festiveNight)})   Totale ${hours(breakdown.total)}")
        if (breakdown.unverifiedRows > 0) line("Da verificare: ${breakdown.unverifiedRows} intervalli, ${hours(breakdown.unverifiedHours)} non ripartite.")
        line("Dettaglio mensile", true)
        if (entries.isEmpty()) line("Nessuna timbratura nel mese.")
        entries.forEach { entry ->
            line("${entry.date} - ${entry.type} - ${entry.approvalStatus}", true)
            line("Turno: ${entry.shiftDate} ${entry.checkIn.ifBlank { "--:--" }}  -  ${entry.exitDate.ifBlank { entry.shiftDate }} ${entry.checkOut.ifBlank { "--:--" }}")
            val dailyHours = if (entry.checkIn.isNotBlank() && entry.checkOut.isBlank()) "In corso" else hours(entry.workedHours)
            line("Pausa: ${entry.breakStart.ifBlank { "--:--" }} - ${entry.breakEnd.ifBlank { "--:--" }} (${entry.breakMinutes} min)   Ore del giorno: $dailyHours")
        }
        page?.let(document::finishPage)
        val output = ByteArrayOutputStream()
        document.writeTo(output)
        return output.toByteArray()
    } finally {
        document.close()
    }
}

@Composable
private fun AttendanceMonthSummary(breakdown: AttendanceHoursBreakdown, leaveDays: Int) {
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(20.dp), color = Color.White, border = BorderStroke(1.dp, ScreenLine)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Riepilogo approvato", color = ScreenInk, fontSize = 16.sp, fontWeight = FontWeight.Bold)
            AttendanceSummaryLine("Ore ordinarie", "${"%.1f".format(Locale.ITALIAN, breakdown.ordinary)} h", ScreenGreen)
            AttendanceSummaryLine("Ore straordinarie", "${"%.1f".format(Locale.ITALIAN, breakdown.overtime)} h", ScreenGreen)
            AttendanceSummaryLine("Ore festive", "${"%.1f".format(Locale.ITALIAN, breakdown.festive)} h", ScreenGreen)
            AttendanceSummaryLine("Ore notturne · 22:00–06:00", "${"%.1f".format(Locale.ITALIAN, breakdown.night)} h", ScreenGreen)
            Text(
                "Di cui notturne festive: ${"%.1f".format(Locale.ITALIAN, breakdown.festiveNight)} h, già comprese nelle festive.",
                color = ScreenMuted, fontSize = 12.sp
            )
            if (breakdown.unverifiedRows > 0) {
                Text(
                    "${breakdown.unverifiedRows} intervalli da verificare: ${"%.1f".format(Locale.ITALIAN, breakdown.unverifiedHours)} h non ripartite per fascia.",
                    color = Color(0xFF9A6700), fontSize = 12.sp
                )
            }
            AttendanceSummaryLine("Permessi / ferie", "$leaveDays gg", ScreenGreen)
            AttendanceSummaryLine("Totale ore", "${"%.1f".format(Locale.ITALIAN, breakdown.total)} h", ScreenInk)
        }
    }
}

@Composable
private fun AttendanceSummaryLine(label: String, value: String, accent: Color) {
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(10.dp), color = accent.copy(alpha = 0.06f), border = BorderStroke(1.dp, accent.copy(alpha = 0.16f))) {
        Row(Modifier.padding(horizontal = 12.dp, vertical = 10.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Text(label, color = ScreenInk, fontSize = 13.sp, fontWeight = FontWeight.Medium)
            Text(value, color = accent, fontSize = 17.sp, fontWeight = FontWeight.Bold)
        }
    }
}

internal fun requestCurrentGps(context: Context, onResult: (GpsCoordinates?) -> Unit) {
    if (ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED &&
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
        onResult(null)
        return
    }
    runCatching {
        val token = CancellationTokenSource()
        LocationServices.getFusedLocationProviderClient(context)
            .getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, token.token)
            .addOnSuccessListener { location ->
                onResult(location?.let { GpsCoordinates(it.latitude, it.longitude, it.accuracy) })
            }
            .addOnFailureListener { onResult(null) }
    }.onFailure { onResult(null) }
}

@Composable
private fun AttendanceCard(entry: AttendanceEntry) {
    val stateColor = when (entry.approvalStatus.lowercase()) {
        "approved", "approvato" -> Color(0xFF16A34A)
        "rejected", "rifiutato" -> Color(0xFFDC2626)
        else -> Color(0xFFD97706)
    }
    Surface(Modifier.fillMaxWidth().padding(bottom = 8.dp), shape = RoundedCornerShape(16.dp), color = Color.White, border = BorderStroke(1.dp, ScreenLine)) {
        Row(Modifier.fillMaxWidth().padding(13.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Column {
                Text(displayDate(entry.date), color = ScreenInk, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Text(entry.type.replaceFirstChar { it.titlecase(Locale.ITALIAN) }, color = ScreenMuted, fontSize = 11.sp)
                Text(if (entry.breakEnd.isNotBlank()) "Pausa ${entry.breakMinutes} min" else "Nessuna pausa automatica", color = ScreenMuted, fontSize = 11.sp)
                if (entry.shiftDate != entry.date) Text("Turno iniziato il ${displayDate(entry.shiftDate)}", color = ScreenMuted, fontSize = 11.sp)
                if (entry.breakStart.isNotBlank()) Text("${attendanceTime(entry.breakStart)}${entry.breakEnd.takeIf(String::isNotBlank)?.let { " - ${attendanceTime(it)}" }.orEmpty()}", color = Color(0xFFB7791F), fontSize = 10.sp)
            }
            Column(horizontalAlignment = Alignment.End) {
                Text("${attendanceTime(entry.checkIn).ifBlank { "--:--" }} - ${attendanceTime(entry.checkOut).ifBlank { "--:--" }}", color = ScreenInk, fontSize = 13.sp)
                if (entry.exitDate.isNotBlank() && entry.exitDate != entry.shiftDate) Text("Uscita ${displayDate(entry.exitDate)}", color = ScreenMuted, fontSize = 11.sp)
                Text(if (entry.workedHours > 0) "${"%.2f".format(Locale.ITALIAN, entry.workedHours)} h" else "", color = ScreenGreen, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Text(when (entry.approvalStatus.lowercase()) { "approved", "approvato" -> "Approvata"; "rejected", "rifiutato" -> "Rifiutata"; else -> "In attesa" }, color = stateColor, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
        }
    }
}

@Composable
internal fun VehiclesScreen(employee: EmployeeProfile) {
    var vehicles by remember { mutableStateOf<List<EmployeeVehicle>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var pendingVehicleAction by remember { mutableStateOf<Pair<EmployeeVehicle, String>?>(null) }
    var vehicleNote by rememberSaveable { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    fun reload() {
        scope.launch {
            loading = true
            runCatching { SupabaseRepository.loadVehicles(employee.id) }
                .onSuccess { vehicles = it; error = null }
                .onFailure { error = it.screenMessage() }
            loading = false
        }
    }
    LaunchedEffect(employee.id) { reload() }
    SectionHeading("Mezzi", "Separati tra aziendali e a noleggio, con assegnatario e disponibilità indicati.")
    TextButton(onClick = ::reload, enabled = !loading) { Text("Aggiorna mezzi") }
    when {
        loading -> LoadingMark()
        error != null -> Text(error.orEmpty(), color = Color(0xFFB42318), fontSize = 14.sp)
        vehicles.isEmpty() -> FeedbackCard("Nessun mezzo configurato.", isError = false)
        else -> listOf("aziendale", "noleggio").forEach { ownership ->
            val categoryVehicles = vehicles
                .filter { (if (it.ownership == "noleggio") "noleggio" else "aziendale") == ownership }
            if (categoryVehicles.isNotEmpty()) {
                SectionHeading(
                    if (ownership == "noleggio") "Mezzi a noleggio" else "Mezzi aziendali",
                    "${categoryVehicles.size} ${if (categoryVehicles.size == 1) "mezzo" else "mezzi"}"
                )
                categoryVehicles
                    .sortedBy { if (it.assignedUserId == employee.id) 0 else 1 }
                    .forEach { vehicle ->
                        val mine = vehicle.assignmentId != null && vehicle.assignedUserId == employee.id
                        VehicleCard(
                            vehicle = vehicle,
                            mine = mine,
                            onTake = { vehicleNote = ""; pendingVehicleAction = vehicle to "take" },
                            onFinish = { runVehicleAction(scope, { SupabaseRepository.finishVehicle(vehicle.assignmentId.orEmpty(), vehicle.id) }, ::reload, { error = it }) },
                            onChange = { pendingVehicleAction = vehicle to "change" }
                        )
                    }
            }
        }
    }
    pendingVehicleAction?.let { (vehicle, action) ->
        AlertDialog(
            onDismissRequest = { pendingVehicleAction = null },
            title = { Text(if (action == "take") "Prendere questo mezzo?" else "Confermare cambio autista?") },
            text = {
                Column {
                    Text(if (action == "take") "${if (vehicle.ownership == "noleggio") "Mezzo a noleggio" else "Mezzo aziendale"}: ${vehicle.name} · ${vehicle.plate}. Un eventuale mezzo già in tuo possesso verrà chiuso." else "Il mezzo ${vehicle.name} (${vehicle.plate}), ${if (vehicle.ownership == "noleggio") "a noleggio" else "aziendale"}, verrà assegnato a te e l'assegnazione attuale sarà chiusa.")
                    if (action == "take") {
                        Spacer(Modifier.height(10.dp))
                        OutlinedTextField(vehicleNote, { vehicleNote = it }, label = { Text("Note (facoltative)") }, minLines = 2)
                    }
                    if (!error.isNullOrBlank()) Text(error.orEmpty(), color = Color(0xFFB42318), fontSize = 12.sp)
                }
            },
            confirmButton = {
                Button(onClick = {
                    pendingVehicleAction = null
                    if (action == "take") runVehicleAction(scope, { SupabaseRepository.takeVehicle(vehicle.id, employee.id, vehicleNote.trim()) }, ::reload, { error = it })
                    else runVehicleAction(scope, { SupabaseRepository.changeVehicleDriver(vehicle.id, vehicle.assignmentId.orEmpty(), employee.id) }, ::reload, { error = it })
                }, enabled = !loading) { Text("Conferma") }
            },
            dismissButton = { TextButton(onClick = { pendingVehicleAction = null }) { Text("Annulla") } }
        )
    }
}

@Composable
private fun VehicleCard(vehicle: EmployeeVehicle, mine: Boolean, onTake: () -> Unit, onFinish: () -> Unit, onChange: () -> Unit) {
    val accent = when {
        mine -> EmployeeColors.Success
        vehicle.status == "disponibile" -> EmployeeColors.Success
        else -> ScreenMuted
    }
    Surface(Modifier.fillMaxWidth().padding(bottom = 12.dp), shape = RoundedCornerShape(20.dp), color = Color.White, border = BorderStroke(1.dp, ScreenLine)) {
        Column {
            Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(if (mine) "IL TUO MEZZO" else if (vehicle.status == "disponibile") "DISPONIBILE" else "IN USO", color = accent, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.DirectionsCar, null, tint = accent, modifier = Modifier.size(28.dp))
                    Spacer(Modifier.width(12.dp))
                    Column {
                        Text(vehicle.name, color = ScreenInk, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                        Text("${vehicle.plate} · ${vehicle.type}", color = ScreenMuted, fontSize = 14.sp)
                    }
                }
            }
            Column(Modifier.padding(14.dp)) {
                if (vehicle.brand.isNotBlank()) Text("${vehicle.brand} ${vehicle.model}".trim(), color = ScreenMuted, fontSize = 12.sp)
                Text(
                    if (vehicle.ownership == "noleggio") "MEZZO A NOLEGGIO" else "MEZZO AZIENDALE",
                    color = if (vehicle.ownership == "noleggio") Color(0xFF7E22CE) else Color(0xFF15803D),
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(top = 6.dp)
                )
                Spacer(Modifier.height(8.dp))
            when {
                mine -> OutlinedButton(onClick = onFinish, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Text("Restituisci mezzo") }
                vehicle.status == "disponibile" -> Button(onClick = onTake, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Text("Prendi mezzo") }
                vehicle.assignmentId != null -> {
                    Text("In uso${vehicle.assignedUserName?.let { " · $it" }.orEmpty()}", color = ScreenMuted, fontSize = 12.sp)
                    OutlinedButton(onClick = onChange, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Text("Diventa autista") }
                }
            }
            }
        }
    }
}

private fun runVehicleAction(scope: kotlinx.coroutines.CoroutineScope, action: suspend () -> Unit, reload: () -> Unit, onError: (String) -> Unit) {
    scope.launch { runCatching { action() }.onSuccess { reload() }.onFailure { onError(it.screenMessage()) } }
}

@Composable
internal fun ProfileScreen(
    employee: EmployeeProfile,
    tasks: List<EmployeeTask>,
    onSignOut: () -> Unit,
    onPhotoChanged: (String) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var uploadingPhoto by remember { mutableStateOf(false) }
    var photoError by remember { mutableStateOf<String?>(null) }
    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) {
            scope.launch {
                uploadingPhoto = true
                photoError = null
                runCatching {
                    val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: error("Impossibile leggere l'immagine selezionata")
                    val extension = context.contentResolver.getType(uri)?.substringAfter('/')?.substringBefore('+') ?: "jpg"
                    SupabaseRepository.uploadProfilePhoto(employee.id, extension, bytes)
                }.onSuccess(onPhotoChanged).onFailure { photoError = it.screenMessage() }
                uploadingPhoto = false
            }
        }
    }
    val completed = tasks.count { it.status == "completato" || it.status == "completata" }
    SectionHeading("Il tuo profilo", "I dati del tuo account aziendale.")
    OutlinedButton(
        onClick = onSignOut,
        modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
        border = BorderStroke(1.dp, EmployeeColors.Error),
        colors = androidx.compose.material3.ButtonDefaults.outlinedButtonColors(contentColor = EmployeeColors.Error)
    ) { Text("Esci dall'account", fontWeight = FontWeight.SemiBold) }
    Text("Torna al login per accedere con un altro account.", color = ScreenMuted, style = androidx.compose.material3.MaterialTheme.typography.bodySmall,
        modifier = Modifier.padding(top = 6.dp, bottom = 16.dp))
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(24.dp), color = Color.White, border = BorderStroke(1.dp, ScreenLine)) {
        Column(Modifier.fillMaxWidth().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (employee.photoUrl.isNotBlank()) AsyncImage(model = employee.photoUrl, contentDescription = "Foto profilo", modifier = Modifier.size(88.dp).clip(CircleShape), contentScale = ContentScale.Crop)
            else Box(Modifier.size(88.dp).clip(CircleShape).background(EmployeeColors.PrimarySoft), contentAlignment = Alignment.Center) { Text(employee.displayName.take(2).uppercase(), color = ScreenGreen, fontSize = 28.sp, fontWeight = FontWeight.Bold) }
            Text(employee.displayName, color = ScreenInk, fontSize = 24.sp, fontWeight = FontWeight.Bold)
            Text(employee.role, color = ScreenMuted, fontSize = 14.sp)
            OutlinedButton(onClick = { photoPicker.launch("image/*") }, enabled = !uploadingPhoto) {
                Text(if (uploadingPhoto) "Caricamento..." else "Cambia foto")
            }
            if (photoError != null) FeedbackCard(photoError.orEmpty())
        }
    }
    Spacer(Modifier.height(16.dp))
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(20.dp), color = Color.White, border = BorderStroke(1.dp, ScreenLine)) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            ProfileLine("Email", employee.email.ifBlank { "Non impostata" })
            ProfileLine("Telefono", employee.phone.ifBlank { "Non impostato" })
            ProfileLine("Pausa", "Timbra inizio e fine pausa")
        }
    }
    Spacer(Modifier.height(16.dp))
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        SummaryTile("Lavori assegnati", tasks.size.toString(), Modifier.weight(1f))
        SummaryTile("Completati", completed.toString(), Modifier.weight(1f))
    }
}

@Composable
internal fun DeliveryScreen(employee: EmployeeProfile) {
    val context = LocalContext.current
    val activity = context as? Activity
    val scope = rememberCoroutineScope()
    var code by rememberSaveable { mutableStateOf("") }
    var kit by remember { mutableStateOf<EmployeeKit?>(null) }
    var components by remember { mutableStateOf<List<KitComponent>>(emptyList()) }
    var verified by remember { mutableStateOf<List<Int>>(emptyList()) }
    var deliveredSerials by remember { mutableStateOf<Map<Int, String>>(emptyMap()) }
    var loading by remember { mutableStateOf(false) }
    var completed by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var deliveredBy by rememberSaveable(employee.id) { mutableStateOf(employee.displayName) }
    var pendingDeliveryAction by remember { mutableStateOf<((GpsCoordinates?) -> Unit)?>(null) }
    val locationPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { permissions ->
        val action = pendingDeliveryAction
        pendingDeliveryAction = null
        if (action != null) {
            if (permissions.values.any { it }) requestCurrentGps(context, action) else action(null)
        }
    }

    fun findKit(value: String) {
        code = value.trim()
        if (code.isBlank()) return
        scope.launch {
            loading = true
            error = null
            runCatching { SupabaseRepository.findKit(code) }
                .onSuccess { found ->
                    if (found == null) {
                        kit = null
                        error = "Codice kit non riconosciuto"
                    } else if (found.status == "consegnato") {
                        kit = null
                        error = "Questo kit risulta già consegnato"
                    } else {
                        kit = found
                        verified = emptyList()
                    }
                }
                .onFailure { error = it.screenMessage() }
            loading = false
        }
    }

    LaunchedEffect(kit?.id) {
        val selectedKit = kit ?: return@LaunchedEffect
        runCatching { SupabaseRepository.loadKitComponents(selectedKit.id) }
            .onSuccess { components = it; verified = List(it.size) { 0 } }
            .onFailure { error = it.screenMessage() }
    }

    fun scan(onCode: (String) -> Unit) {
        if (activity == null) {
            error = "Fotocamera non disponibile: inserisci il codice manualmente"
            return
        }
        GmsBarcodeScanning.getClient(activity).startScan()
            .addOnSuccessListener { result -> result.rawValue?.let(onCode) }
            .addOnFailureListener { error = "Scansione non disponibile. Inserisci il codice manualmente." }
    }

    fun confirmDelivery(gps: GpsCoordinates?) {
        val selectedKit = kit ?: return
        scope.launch {
            loading = true
            runCatching { SupabaseRepository.confirmKitDelivery(selectedKit.id, employee.id, deliveredBy.trim(), gps) }
                .onSuccess { completed = true; error = null }
                .onFailure { error = it.screenMessage() }
            loading = false
        }
    }

    fun requestDeliveryConfirmation() {
        val fine = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (fine || coarse) requestCurrentGps(context, ::confirmDelivery)
        else {
            pendingDeliveryAction = ::confirmDelivery
            locationPermissionLauncher.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
        }
    }

    SectionHeading("Consegne kit", when { completed -> "Consegna registrata."; kit != null -> "2. Verifica i componenti e conferma."; else -> "1. Scansiona il QR del kit per iniziare." })

    if (kit == null && !completed) {
        Button(onClick = { scan(::findKit) }, enabled = !loading, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) { Text("Scansiona QR del kit") }
        Text("Oppure inserisci il codice", color = ScreenMuted, modifier = Modifier.padding(vertical = 16.dp))
        OutlinedTextField(
            value = code,
            onValueChange = { code = it },
            modifier = Modifier.fillMaxWidth(),
            label = { Text("Codice kit o QR consegna") },
            singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii)
        )
        Spacer(Modifier.height(9.dp))
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { findKit(code) }, enabled = !loading && code.isNotBlank(), modifier = Modifier.weight(1f).heightIn(min = 52.dp)) {
                Text(if (loading) "Ricerca..." else "Cerca kit")
            }
        }
    }

    if (completed) {
        Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(14.dp), color = Color(0xFFE8F5EC)) {
            Column(Modifier.padding(18.dp)) {
                Text("Consegna confermata", color = EmployeeColors.Success, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                Text(kit?.name.orEmpty(), color = ScreenInk, modifier = Modifier.padding(top = 6.dp))
                Text("Consegnato da ${deliveredBy.trim()}", color = ScreenMuted, fontSize = 13.sp)
                TextButton(onClick = { completed = false; kit = null; code = ""; components = emptyList(); verified = emptyList() }) { Text("Nuova consegna") }
            }
        }
    }

    kit?.takeUnless { completed }?.let { selectedKit ->
        Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(14.dp), color = Color.White) {
            Column(Modifier.padding(16.dp)) {
                Text(selectedKit.name, color = ScreenInk, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                if (selectedKit.code.isNotBlank()) Text("Codice ${selectedKit.code}", color = ScreenMuted, fontSize = 12.sp)
                Text("Destinatario: ${selectedKit.recipientName.ifBlank { "Non specificato" }}", color = ScreenInk, fontSize = 13.sp, modifier = Modifier.padding(top = 6.dp))
                Text("Stato: ${selectedKit.status.ifBlank { "In preparazione" }}", color = ScreenMuted, fontSize = 12.sp)
            }
        }
        Spacer(Modifier.height(12.dp))
        Text("Verifica componenti · ${verified.countIndexed { index, count -> count >= components.getOrNull(index)?.quantity ?: Int.MAX_VALUE }}/${components.size}", color = ScreenInk, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(8.dp))
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(
                value = code,
                onValueChange = { code = it },
                modifier = Modifier.weight(1f),
                label = { Text("Barcode o codice") },
                singleLine = true
            )
            TextButton(onClick = { scan { scanned -> verifyKitBarcode(scanned, components, verified, { verified = it }, { error = it }) } }) { Text("Scansiona") }
        }
        Button(
            onClick = { verifyKitBarcode(code, components, verified, { verified = it }, { error = it }); code = "" },
            enabled = code.isNotBlank(),
            modifier = Modifier.fillMaxWidth()
        ) { Text("Verifica codice") }
        Spacer(Modifier.height(8.dp))
        components.forEachIndexed { index, component ->
            val count = verified.getOrElse(index) { 0 }
            Surface(Modifier.fillMaxWidth().padding(bottom = 7.dp), shape = RoundedCornerShape(10.dp), color = if (count >= component.quantity) Color(0xFFE8F5EC) else Color.White) {
                Row(Modifier.padding(12.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(component.name, color = ScreenInk, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                        Text(listOf(component.code, component.barcode).filter(String::isNotBlank).joinToString(" · ").ifBlank { "Nessun codice associato" }, color = ScreenMuted, fontSize = 11.sp)
                            if (component.expectedSerials.isNotEmpty()) Text("Attesi: ${component.expectedSerials.joinToString()}", color = Color(0xFFB7791F), fontSize = 11.sp)
                            if (component.serialRequired && count > 0) {
                                OutlinedTextField(
                                    value = deliveredSerials[index].orEmpty(),
                                    onValueChange = { value -> deliveredSerials = deliveredSerials + (index to value) },
                                    modifier = Modifier.fillMaxWidth(),
                                    label = { Text("Seriale consegnato") },
                                    singleLine = true
                                )
                            }
                    }
                    Text("$count/${component.quantity}", color = if (count >= component.quantity) EmployeeColors.Success else ScreenMuted, fontWeight = FontWeight.Bold)
                    TextButton(onClick = {
                        verified = verified.toMutableList().also { values -> values[index] = if (count >= component.quantity) 0 else component.quantity }
                    }) { Text(if (count >= component.quantity) "Annulla" else "Conferma") }
                }
            }
        }
        Spacer(Modifier.height(8.dp))
        OutlinedTextField(deliveredBy, { deliveredBy = it }, modifier = Modifier.fillMaxWidth(), label = { Text("Consegnato da") }, singleLine = true)
        val allVerified = components.isNotEmpty() && components.indices.all { verified.getOrElse(it) { 0 } >= components[it].quantity }
        Button(
            onClick = { requestDeliveryConfirmation() },
            modifier = Modifier.fillMaxWidth(),
            enabled = allVerified && deliveredBy.isNotBlank() && !loading
        ) { Text(if (loading) "Salvataggio..." else "Conferma consegna") }
    }
    if (!error.isNullOrBlank()) Text(error.orEmpty(), color = Color(0xFFB42318), fontSize = 13.sp, modifier = Modifier.padding(top = 8.dp))
}

private fun verifyKitBarcode(
    scanned: String,
    components: List<KitComponent>,
    current: List<Int>,
    update: (List<Int>) -> Unit,
    onError: (String) -> Unit
) {
    val index = components.indexOfFirst { component ->
        scanned.equals(component.barcode, ignoreCase = true) || scanned.equals(component.code, ignoreCase = true)
    }
    if (index < 0) {
        onError("Barcode non presente nel kit")
        return
    }
    val component = components[index]
    val count = current.getOrElse(index) { 0 }
    if (count >= component.quantity) {
        onError("${component.name} è già stato verificato completamente")
        return
    }
    update(current.toMutableList().also { it[index] = count + 1 })
    onError("")
}

private inline fun <T> List<T>.countIndexed(predicate: (Int, T) -> Boolean): Int =
    indices.count { index -> predicate(index, this[index]) }

@Composable
private fun ProfileLine(label: String, value: String) {
    Column {
        Text(label, color = ScreenMuted, fontSize = 12.sp)
        Text(value, color = ScreenInk, fontSize = 15.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun LoadingMark() {
    Row(Modifier.fillMaxWidth().padding(vertical = 20.dp), horizontalArrangement = Arrangement.Center) {
        CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp, color = ScreenGreen)
    }
}

private fun String.statusColor(): Color = when (lowercase()) {
    "approvata", "approved", "completato" -> EmployeeColors.Success
    "rifiutata", "rejected" -> Color(0xFFB42318)
    else -> Color(0xFFB7791F)
}

private fun String.stripHtml(): String = replace(Regex("<[^>]*>"), " ").replace("&nbsp;", " ").replace("&amp;", "&").trim()

private fun Throwable.screenMessage(): String = message?.takeIf(String::isNotBlank) ?: "Operazione non riuscita. Riprova."
