package it.zgimpianti.dipendenti

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import it.zgimpianti.dipendenti.data.AttendanceEntry
import it.zgimpianti.dipendenti.data.CalendarAbsence
import it.zgimpianti.dipendenti.data.EmployeeProfile
import it.zgimpianti.dipendenti.data.EmployeeVehicle
import it.zgimpianti.dipendenti.data.GpsCoordinates
import it.zgimpianti.dipendenti.data.SupabaseRepository
import kotlinx.coroutines.delay
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.time.LocalDateTime
import java.time.LocalDate
import java.time.LocalTime
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

internal enum class AttendancePhase(val title: String, val action: String) {
    NOT_STARTED("Il tuo turno", "Timbra ingresso"),
    WORKING("Sei al lavoro", "Timbra uscita"),
    ON_BREAK("Sei in pausa", "Termina pausa"),
    FINISHED("Turno concluso", "Timbra ingresso")
}

internal fun attendanceTime(value: String?): String = value.orEmpty().take(5)

internal fun attendancePhase(entry: AttendanceEntry?): AttendancePhase = when {
    entry == null || entry.checkIn.isBlank() -> AttendancePhase.NOT_STARTED
    entry.checkOut.isNotBlank() -> AttendancePhase.FINISHED
    entry.breakStart.isNotBlank() && entry.breakEnd.isBlank() -> AttendancePhase.ON_BREAK
    else -> AttendancePhase.WORKING
}

internal fun selectedOpenAttendance(entries: List<AttendanceEntry>, selectedId: String?): AttendanceEntry? =
    entries.find { it.id == selectedId } ?: entries.firstOrNull()

internal fun attendanceNeedsReview(entry: AttendanceEntry?, now: Instant): Boolean {
    if (entry == null || entry.checkIn.isBlank() || entry.checkOut.isNotBlank()) return false
    val start = if (entry.startedAt.isNotBlank()) Instant.parse(entry.startedAt)
        else LocalDate.parse(entry.shiftDate).atTime(LocalTime.parse(entry.checkIn.take(8)))
            .atZone(ZoneId.of("Europe/Rome")).toInstant()
    return Duration.between(start, now).toHours() >= 20 || start.isAfter(now)
}

internal fun workedMinutes(entry: AttendanceEntry, now: Instant): Long {
    if (entry.checkOut.isNotBlank()) return (entry.workedHours * 60).toLong().coerceAtLeast(0)
    val zone = ZoneId.of("Europe/Rome")
    val start = if (entry.startedAt.isNotBlank()) Instant.parse(entry.startedAt)
        else LocalDate.parse(entry.shiftDate).atTime(LocalTime.parse(entry.checkIn.take(8))).atZone(zone).toInstant()
    val elapsed = Duration.between(start, now).seconds.coerceAtLeast(0)
    val breakSeconds = if (entry.breakStartedAt.isNotBlank()) {
        val end = if (entry.breakEndedAt.isNotBlank()) Instant.parse(entry.breakEndedAt) else now
        Duration.between(Instant.parse(entry.breakStartedAt), end).seconds
    } else when {
        entry.breakEnd.isNotBlank() -> entry.breakMinutes.toLong() * 60
        entry.breakStart.isNotBlank() -> {
            var pause = LocalDate.parse(entry.shiftDate).atTime(LocalTime.parse(entry.breakStart.take(8))).atZone(zone)
            if (pause.toInstant().isBefore(start)) pause = pause.plusDays(1)
            Duration.between(pause.toInstant(), now).seconds
        }
        else -> 0L
    }
    return (elapsed - breakSeconds.coerceAtLeast(0)).coerceAtLeast(0) / 60
}

@Composable
internal fun TodayAttendanceCard(employee: EmployeeProfile, revision: Int, onChanged: () -> Unit) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()
    val mutex = remember(employee.id) { Mutex() }
    var entry by remember(employee.id) { mutableStateOf<AttendanceEntry?>(null) }
    var absence by remember(employee.id) { mutableStateOf<CalendarAbsence?>(null) }
    var openEntries by remember(employee.id) { mutableStateOf(emptyList<AttendanceEntry>()) }
    var loading by remember { mutableStateOf(true) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var confirmation by remember { mutableStateOf<String?>(null) }
    var confirmExit by remember { mutableStateOf(false) }
    var assignedVehicleWarning by remember { mutableStateOf<List<EmployeeVehicle>>(emptyList()) }
    var pendingGpsAction by remember { mutableStateOf<((GpsCoordinates?) -> Unit)?>(null) }
    var now by remember { mutableStateOf(LocalDateTime.now(ZoneId.of("Europe/Rome"))) }

    suspend fun refresh() = mutex.withLock {
        runCatching {
            val currentAbsence = SupabaseRepository.loadCurrentCalendarAbsence(employee.id)
            currentAbsence to if (currentAbsence == null) {
                SupabaseRepository.loadOpenAttendance(employee.id)
            } else {
                emptyList()
            }
        }
            .onSuccess {
                absence = it.first
                openEntries = it.second
                entry = selectedOpenAttendance(it.second, entry?.id)
                error = null
            }
            .onFailure {
                absence = null
                error = it.message ?: "Impossibile caricare il turno. Riprova."
            }
        loading = false
    }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { permissions ->
        val action = pendingGpsAction
        pendingGpsAction = null
        if (action != null) {
            if (permissions.values.any { it }) requestCurrentGps(context, action) else action(null)
        }
    }
    LaunchedEffect(employee.id, revision) { refresh() }
    LaunchedEffect(employee.id) {
        while (true) {
            delay(30_000)
            if (!saving && !confirmExit) refresh()
        }
    }
    LaunchedEffect(Unit) {
        while (true) { now = LocalDateTime.now(ZoneId.of("Europe/Rome")); delay(1_000) }
    }
    DisposableEffect(lifecycleOwner, employee.id) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) scope.launch { refresh() }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    fun perform(action: AttendancePhase, startBreak: Boolean = false) {
        if (saving || loading || error != null) return
        saving = true
        confirmation = null
        val record = entry
        val save: (GpsCoordinates?) -> Unit = { gps ->
            scope.launch {
                mutex.withLock {
                    runCatching {
                        when {
                            startBreak -> SupabaseRepository.startBreak(requireNotNull(record).id)
                            action == AttendancePhase.NOT_STARTED || action == AttendancePhase.FINISHED -> SupabaseRepository.clockIn(employee.id, gps)
                            action == AttendancePhase.ON_BREAK -> SupabaseRepository.endBreak(requireNotNull(record).id)
                            action == AttendancePhase.WORKING -> SupabaseRepository.clockOut(requireNotNull(record).id, gps)
                        }
                    }.onSuccess {
                        confirmation = when {
                            startBreak -> "Inizio pausa registrato"
                            action == AttendancePhase.NOT_STARTED || action == AttendancePhase.FINISHED -> "Ingresso registrato"
                            action == AttendancePhase.ON_BREAK -> "Fine pausa registrata"
                            else -> "Uscita registrata"
                        }
                        onChanged()
                    }.onFailure { error = it.message ?: "Timbratura non riuscita. Riprova." }
                }
                if (error == null) refresh()
                saving = false
            }
        }
        if (startBreak || action == AttendancePhase.ON_BREAK) save(null)
        else {
            val hasLocation = listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
                .any { ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED }
            if (hasLocation) requestCurrentGps(context, save)
            else {
                pendingGpsAction = save
                permissionLauncher.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
            }
        }
    }

    fun checkAssignedVehicleBeforeClockOut() {
        confirmExit = false
        if (saving) return
        saving = true
        error = null
        scope.launch {
            try {
                val assigned = SupabaseRepository.loadVehicles(employee.id).filter {
                    it.assignmentId != null && it.assignedUserId == employee.id
                }
                saving = false
                if (assigned.isNotEmpty()) assignedVehicleWarning = assigned
                else perform(AttendancePhase.WORKING)
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                saving = false
                error = failure.message ?: "Impossibile verificare il mezzo assegnato. Riprova."
            }
        }
    }

    if (absence == null && openEntries.size > 1) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                "${openEntries.size} turni aperti. Seleziona quello da visualizzare e chiudere. Nessun turno viene chiuso automaticamente.",
                color = EmployeeColors.Muted, fontSize = 14.sp
            )
            openEntries.forEach { openEntry ->
                OutlinedButton(
                    onClick = { entry = openEntry },
                    enabled = !saving && !loading && !confirmExit && error == null,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("${if (entry?.id == openEntry.id) "Selezionato: " else ""}${displayDate(openEntry.shiftDate)} · ${attendanceTime(openEntry.checkIn)}")
                }
            }
        }
    }
    AttendanceClockPanel(
        entry = entry,
        absence = absence,
        loading = loading,
        saving = saving,
        available = error == null,
        now = now,
        lunchMinutes = employee.lunchBreakMinutes,
        onPrimary = {
            if (attendancePhase(entry) == AttendancePhase.WORKING) confirmExit = true
            else perform(attendancePhase(entry))
        },
        onBreak = { perform(AttendancePhase.WORKING, startBreak = true) }
    )
    if (error != null) FeedbackCard(error.orEmpty(), onRetry = { scope.launch { refresh() } })
    else if (confirmation != null) FeedbackCard(confirmation.orEmpty(), isError = false)
    if (confirmExit) ClockOutConfirmationDialog(
        now = now,
        entry = entry,
        onConfirm = ::checkAssignedVehicleBeforeClockOut,
        onDismiss = { confirmExit = false }
    )
    if (assignedVehicleWarning.isNotEmpty()) {
        AlertDialog(
            onDismissRequest = { assignedVehicleWarning = emptyList() },
            title = { Text("Mezzo ancora in carico") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Prima di timbrare l'uscita, ricorda di chiudere l'assegnazione:")
                    assignedVehicleWarning.forEach { vehicle ->
                        Text("• ${vehicle.name} · ${vehicle.plate}")
                    }
                    Text("Puoi chiuderla dalla sezione Mezzi.")
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    assignedVehicleWarning = emptyList()
                    perform(AttendancePhase.WORKING)
                }) { Text("Timbra comunque") }
            },
            dismissButton = {
                TextButton(onClick = { assignedVehicleWarning = emptyList() }) { Text("Annulla") }
            }
        )
    }
}

@Composable
internal fun ClockOutConfirmationDialog(
    now: LocalDateTime,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    entry: AttendanceEntry? = null
) {
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.padding(24.dp).widthIn(max = 400.dp).fillMaxWidth(),
            shape = RoundedCornerShape(28.dp),
            color = Color.White
        ) {
            Column(
                Modifier.verticalScroll(rememberScrollState()).padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                Surface(shape = RoundedCornerShape(20.dp), color = EmployeeColors.PrimarySoft) {
                    Icon(
                        Icons.AutoMirrored.Filled.Logout, null,
                        modifier = Modifier.padding(16.dp).size(28.dp),
                        tint = EmployeeColors.Primary
                    )
                }
                Text("Termini il turno?", color = EmployeeColors.Ink, fontSize = 24.sp, lineHeight = 30.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                Text("Registra l'uscita solo quando termini il turno. Per la pausa usa Inizio pausa e Termina pausa.", color = EmployeeColors.Muted, fontSize = 15.sp, lineHeight = 22.sp, textAlign = TextAlign.Center)
                if (entry != null) {
                    Text("Turno selezionato: ${displayDate(entry.shiftDate)} alle ${attendanceTime(entry.checkIn)}", color = EmployeeColors.Ink, textAlign = TextAlign.Center)
                }
                Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = EmployeeColors.Canvas) {
                    Column(Modifier.padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("Ora attuale", color = EmployeeColors.Muted, fontSize = 13.sp)
                        Text(now.format(DateTimeFormatter.ofPattern("HH:mm")), color = EmployeeColors.Ink, fontSize = 36.sp, fontWeight = FontWeight.Bold)
                    }
                }
                Text("L'uscita verrà registrata al momento della conferma.", color = EmployeeColors.Muted, fontSize = 13.sp, lineHeight = 19.sp, textAlign = TextAlign.Center)
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Button(
                        onClick = onConfirm,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp),
                        shape = RoundedCornerShape(14.dp)
                    ) { Text("Conferma uscita", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center) }
                    OutlinedButton(
                        onClick = onDismiss,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
                        shape = RoundedCornerShape(14.dp)
                    ) { Text("Continuo a lavorare", fontSize = 16.sp, textAlign = TextAlign.Center) }
                }
            }
        }
    }
}

@Composable
internal fun AttendanceClockPanel(
    entry: AttendanceEntry?,
    loading: Boolean,
    saving: Boolean,
    available: Boolean,
    now: LocalDateTime,
    lunchMinutes: Int,
    onPrimary: () -> Unit,
    onBreak: () -> Unit,
    absence: CalendarAbsence? = null
) {
    val phase = attendancePhase(entry)
    val needsReview = attendanceNeedsReview(entry, now.atZone(ZoneId.of("Europe/Rome")).toInstant())
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(24.dp), color = EmployeeColors.Ink) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Schedule, null, tint = Color(0xFFFFA145), modifier = Modifier.size(20.dp))
                Text(
                    absence?.type ?: if (loading) "Caricamento turno..." else if (!available) "Turno non disponibile" else if (needsReview) "Turno aperto da verificare" else phase.title,
                    color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.padding(start = 8.dp).weight(1f)
                )
                Text(now.format(DateTimeFormatter.ofPattern("HH:mm")), color = Color.White, fontSize = 16.sp)
            }
            if (absence != null) {
                Text(
                    "Non devi timbrare durante questo periodo.",
                    color = Color.White, fontSize = 20.sp, lineHeight = 26.sp, fontWeight = FontWeight.Bold
                )
                Text(
                    "Valida fino al ${displayDate(absence.endDate)}",
                    color = Color(0xFFCCDADF), fontSize = 14.sp
                )
            } else if (loading) {
                CircularProgressIndicator(Modifier.size(26.dp), color = Color.White, strokeWidth = 2.dp)
            } else if (available) {
                Text(
                    when (phase) {
                        AttendancePhase.NOT_STARTED -> "Buon lavoro.\nInizia da qui."
                        AttendancePhase.WORKING -> "Ingresso ${entry?.date} alle ${attendanceTime(entry?.checkIn)}"
                        AttendancePhase.ON_BREAK -> "Pausa dalle ${attendanceTime(entry?.breakStart)}"
                        AttendancePhase.FINISHED -> "A presto!"
                    },
                    color = Color.White, fontSize = 27.sp, lineHeight = 33.sp, fontWeight = FontWeight.Bold
                )
                Text(
                    when (phase) {
                        AttendancePhase.NOT_STARTED -> "Registra l'ingresso quando inizi il turno."
                        AttendancePhase.WORKING -> "Timbra inizio e fine pausa quando la fai. Nessuna pausa automatica."
                        AttendancePhase.ON_BREAK -> "Premi qui quando riprendi il lavoro."
                        AttendancePhase.FINISHED -> "Ingresso ${attendanceTime(entry?.checkIn)} · Uscita ${attendanceTime(entry?.checkOut)}"
                    }, color = Color(0xFFCCDADF), fontSize = 14.sp
                )
                if (entry != null && phase != AttendancePhase.NOT_STARTED) {
                    if (entry.breakEnd.isNotBlank()) {
                        Text(
                            "Pausa ${attendanceTime(entry.breakStart)} – ${attendanceTime(entry.breakEnd)} · ${entry.breakMinutes} min",
                            color = Color(0xFFCCDADF), fontSize = 13.sp
                        )
                    }
                    val minutes = runCatching { workedMinutes(entry, Instant.now()) }
                    Text(
                        minutes.fold(
                            onSuccess = {
                                if (needsReview) "Ore da verificare: uscita non registrata."
                                else "${if (phase == AttendancePhase.FINISHED) "Ore nette" else "Stima ore nette"} · ${it / 60}h ${it % 60}m"
                            },
                            onFailure = { "Ore non disponibili: formato orario non valido" }
                        ),
                        color = Color(0xFFCCDADF), fontSize = 13.sp
                    )
                    if (minutes.getOrNull()?.let { it >= 20 * 60 } == true && entry.checkOut.isBlank()) {
                        Text("Turno aperto da oltre 20 ore: verifica con l'ufficio una eventuale uscita dimenticata.", color = Color(0xFFFFA145), fontSize = 13.sp)
                    }
                }
                run {
                    if (phase == AttendancePhase.WORKING && entry?.breakStart.isNullOrBlank()) {
                        OutlinedButton(
                            onClick = onBreak, enabled = !saving,
                            modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)
                        ) {
                            Text("Inizio pausa", color = Color.White, fontWeight = FontWeight.Bold)
                        }
                    }
                    Button(
                        onClick = onPrimary, enabled = !saving,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFFFA145), contentColor = EmployeeColors.Ink),
                        shape = RoundedCornerShape(14.dp)
                    ) {
                        if (saving) { CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp); Spacer(Modifier.size(8.dp)) }
                        Text(if (saving) "Registrazione..." else phase.action, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                    }
                }
            }
        }
    }
}
