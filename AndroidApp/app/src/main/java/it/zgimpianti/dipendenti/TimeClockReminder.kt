package it.zgimpianti.dipendenti

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Login
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material.icons.filled.Coffee
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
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
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import it.zgimpianti.dipendenti.data.AttendanceEntry
import it.zgimpianti.dipendenti.data.EmployeeProfile
import it.zgimpianti.dipendenti.data.EmployeeVehicle
import it.zgimpianti.dipendenti.data.GpsCoordinates
import it.zgimpianti.dipendenti.data.SupabaseRepository
import kotlinx.coroutines.delay
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

internal data class ReminderPlan(val stage: ClockReminderStage, val dueAt: Long)

internal fun isWorkingDay(date: LocalDate): Boolean =
    date.dayOfWeek < DayOfWeek.SATURDAY

internal fun isWorkingDayAt(timestamp: Long): Boolean =
    isWorkingDay(Instant.ofEpochMilli(timestamp).atZone(ZoneId.systemDefault()).toLocalDate())

@Composable
internal fun TimeClockReminderHost(employee: EmployeeProfile, revision: Int, onAttendanceChanged: () -> Unit) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()
    var attendance by remember(employee.id) { mutableStateOf<AttendanceEntry?>(null) }
    var activeStage by remember(employee.id) { mutableStateOf<ClockReminderStage?>(null) }
    var assignedVehicleWarning by remember { mutableStateOf<List<EmployeeVehicle>>(emptyList()) }
    var pendingVehicleClockOutAction by remember { mutableStateOf<(() -> Unit)?>(null) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var pendingGpsAction by remember { mutableStateOf<((GpsCoordinates?) -> Unit)?>(null) }
    val locationPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { permissions ->
        val action = pendingGpsAction
        pendingGpsAction = null
        if (action != null) {
            if (permissions.values.any { it }) requestCurrentGps(context, action) else action(null)
        }
    }
    val notificationPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }

    fun requestNotificationPermissionAfterPrompt() {
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    suspend fun refreshReminder() {
        val prefs = context.getSharedPreferences("clock-reminders", Context.MODE_PRIVATE)
        val absence = try {
            SupabaseRepository.loadCurrentCalendarAbsence(employee.id)
        } catch (failure: Throwable) {
            if (failure is CancellationException) throw failure
            activeStage = null
            error = failure.message?.takeIf(String::isNotBlank)
                ?: "Impossibile verificare le assenze del calendario. Controlla la connessione."
            return
        }
        if (absence != null) {
            ClockReminderStage.entries.forEach { stage ->
                ClockReminderNotifications.cancel(context, employee.id, stage)
                prefs.edit().remove(snoozeKey(employee.id, stage)).apply()
            }
            activeStage = null
            error = null
            return
        }
        val latest = try {
            SupabaseRepository.loadTodayAttendance(employee.id)
        } catch (failure: Throwable) {
            activeStage = null
            error = failure.message?.takeIf(String::isNotBlank) ?: "Impossibile verificare le timbrature. Controlla la connessione."
            return
        }
        attendance = latest
        error = null
        val plan = nextReminderPlan(latest, employee.lunchBreakMinutes, System.currentTimeMillis())
        if (plan == null) {
            ClockReminderStage.entries.forEach { stage ->
                ClockReminderNotifications.cancel(context, employee.id, stage)
                prefs.edit().remove(snoozeKey(employee.id, stage)).apply()
            }
            activeStage = null
            return
        }

        ClockReminderStage.entries.filterNot { it == plan.stage }.forEach { completedStage ->
            ClockReminderNotifications.cancel(context, employee.id, completedStage)
            prefs.edit().remove(snoozeKey(employee.id, completedStage)).apply()
        }

        val snoozedUntil = prefs.getLong(snoozeKey(employee.id, plan.stage), 0L)
        if (snoozedUntil > System.currentTimeMillis()) {
            ClockReminderNotifications.schedule(context, employee.id, plan.stage, snoozedUntil)
            activeStage = null
            return
        }
        prefs.edit().remove(snoozeKey(employee.id, plan.stage)).apply()
        if (plan.dueAt > System.currentTimeMillis()) {
            ClockReminderNotifications.schedule(context, employee.id, plan.stage, plan.dueAt)
            activeStage = null
        } else {
            ClockReminderNotifications.cancel(context, employee.id, plan.stage)
            activeStage = plan.stage
        }
    }

    DisposableEffect(lifecycleOwner, employee.id) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                scope.launch { refreshReminder() }
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    LaunchedEffect(employee.id, revision) {
        while (true) {
            refreshReminder()
            delay(60_000)
        }
    }

    fun requestGps(action: (GpsCoordinates?) -> Unit) {
        val fine = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (fine || coarse) requestCurrentGps(context, action)
        else {
            pendingGpsAction = action
            locationPermissionLauncher.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
        }
    }

    activeStage?.let { stage ->
        ClockReminderDialog(
            stage = stage,
            employeeName = employee.firstName.ifBlank { employee.displayName },
            lunchMinutes = employee.lunchBreakMinutes,
            attendance = attendance,
            saving = saving,
            error = error,
            onClock = {
                error = null
                val action: (GpsCoordinates?) -> Unit = { gps ->
                    scope.launch {
                        runCatching {
                            when (stage) {
                                ClockReminderStage.ENTRY -> SupabaseRepository.clockIn(employee.id, gps)
                                ClockReminderStage.BREAK_START -> SupabaseRepository.startBreak(attendance?.id ?: error("Timbratura del giorno non trovata"))
                                ClockReminderStage.BREAK_END -> SupabaseRepository.endBreak(attendance?.id ?: error("Timbratura del giorno non trovata"))
                                ClockReminderStage.END_DAY -> SupabaseRepository.clockOut(attendance?.id ?: error("Timbratura del giorno non trovata"), gps)
                            }
                        }.onSuccess {
                            onAttendanceChanged()
                            refreshReminder()
                            requestNotificationPermissionAfterPrompt()
                        }.onFailure { error = it.reminderMessage() }
                        saving = false
                    }
                }
                if (stage == ClockReminderStage.END_DAY) {
                    saving = true
                    scope.launch {
                        try {
                            val assigned = SupabaseRepository.loadVehicles(employee.id).filter {
                                it.assignmentId != null && it.assignedUserId == employee.id
                            }
                            if (assigned.isNotEmpty()) {
                                assignedVehicleWarning = assigned
                                pendingVehicleClockOutAction = {
                                    saving = true
                                    requestGps(action)
                                }
                                saving = false
                            } else {
                                requestGps(action)
                            }
                        } catch (failure: Exception) {
                            if (failure is CancellationException) throw failure
                            saving = false
                            error = failure.message ?: "Impossibile verificare il mezzo assegnato. Riprova."
                        }
                    }
                } else {
                    saving = true
                    if (stage == ClockReminderStage.ENTRY) requestGps(action) else action(null)
                }
            },
            onSnooze = { minutes ->
                val until = System.currentTimeMillis() + minutes * 60_000L
                context.getSharedPreferences("clock-reminders", Context.MODE_PRIVATE).edit()
                    .putLong(snoozeKey(employee.id, stage), until)
                    .apply()
                ClockReminderNotifications.schedule(context, employee.id, stage, until)
                activeStage = null
                requestNotificationPermissionAfterPrompt()
            }
        )
        if (assignedVehicleWarning.isNotEmpty()) {
            AlertDialog(
                onDismissRequest = {
                    assignedVehicleWarning = emptyList()
                    pendingVehicleClockOutAction = null
                },
                title = { Text("Mezzo ancora in carico") },
                text = {
                    Column {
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
                        val proceed = pendingVehicleClockOutAction
                        pendingVehicleClockOutAction = null
                        proceed?.invoke()
                    }) { Text("Timbra comunque") }
                },
                dismissButton = {
                    TextButton(onClick = {
                        assignedVehicleWarning = emptyList()
                        pendingVehicleClockOutAction = null
                    }) { Text("Annulla") }
                }
            )
        }
    }
}

@Composable
internal fun ClockReminderDialog(
    stage: ClockReminderStage,
    employeeName: String,
    lunchMinutes: Int,
    attendance: AttendanceEntry?,
    saving: Boolean,
    error: String?,
    onClock: () -> Unit,
    onSnooze: (Int) -> Unit,
    onMuteToday: (() -> Unit)? = null,
    onDismiss: (() -> Unit)? = null
) {
    val (subtitle, icon) = when (stage) {
        ClockReminderStage.ENTRY -> "Non risulta ancora il tuo ingresso di oggi." to Icons.AutoMirrored.Filled.Login
        ClockReminderStage.BREAK_START -> "Sono trascorse circa 4 ore dall'ingresso. Quando inizi la pausa, registrala qui." to Icons.Default.Coffee
        ClockReminderStage.BREAK_END -> "La pausa è aperta da ${attendanceTime(attendance?.breakStart)}. Puoi riprendere prima o dopo i $lunchMinutes minuti previsti." to Icons.Default.PlayArrow
        ClockReminderStage.END_DAY -> "Hai raggiunto circa 8 ore di lavoro. Quando termini il turno, registra l'uscita." to Icons.AutoMirrored.Filled.Logout
    }
    AlertDialog(
        onDismissRequest = { if (!saving) { if (onDismiss != null) onDismiss() else onSnooze(15) } },
        title = null,
        text = {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(18.dp), color = Color.Transparent) {
                    Column(Modifier.background(EmployeeColors.Ink).padding(vertical = 22.dp, horizontal = 18.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Surface(shape = RoundedCornerShape(30.dp), color = Color.White.copy(alpha = 0.2f)) {
                            Row(Modifier.padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Default.NotificationsActive, contentDescription = null, tint = Color(0xFFA4E3D0), modifier = Modifier.size(19.dp))
                                Text("  Promemoria turno", color = Color.White, fontSize = 14.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold)
                            }
                        }
                        Text(stage.title, color = Color.White, fontSize = 23.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, modifier = Modifier.padding(top = 16.dp))
                        Text(subtitle, color = Color.White.copy(alpha = 0.93f), fontSize = 14.sp, modifier = Modifier.padding(top = 8.dp))
                        Text(employeeName, color = Color.White.copy(alpha = 0.8f), fontSize = 12.sp, modifier = Modifier.padding(top = 6.dp))
                        Button(
                            onClick = onClock,
                            enabled = !saving,
                            modifier = Modifier.fillMaxWidth().padding(top = 18.dp).height(60.dp),
                            shape = RoundedCornerShape(14.dp),
                            colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFA4E3D0), contentColor = EmployeeColors.Ink)
                        ) {
                            if (saving) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp, color = EmployeeColors.Ink)
                            else {
                                Icon(icon, contentDescription = null)
                                Text("  ${stage.title}", fontSize = 16.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold)
                            }
                        }
                    }
                }
                if (!error.isNullOrBlank()) Text(error, color = Color(0xFFB42318), fontSize = 12.sp, modifier = Modifier.padding(top = 8.dp))
                Text("Non è il momento? Rimanda", color = Color(0xFF64748B), fontSize = 12.sp, modifier = Modifier.padding(top = 13.dp))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    listOf(15, 30, 60).forEach { minutes ->
                        TextButton(onClick = { onSnooze(minutes) }, enabled = !saving) { Text("${minutes} min") }
                    }
                    if (onMuteToday != null) TextButton(onClick = onMuteToday, enabled = !saving) {
                        Text("Non ricordare più per oggi")
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = {}
    )
}

internal fun nextReminderPlan(attendance: AttendanceEntry?, lunchMinutes: Int, now: Long): ReminderPlan? {
    if (attendance == null || attendance.checkIn.isBlank()) return null
    if (attendance.checkOut.isNotBlank()) return null
    if (attendance.breakStart.isNotBlank() && attendance.breakEnd.isBlank()) return null
    val start = if (attendance.startedAt.isNotBlank()) Instant.parse(attendance.startedAt)
        else LocalDate.parse(attendance.date).atTime(LocalTime.parse(attendance.checkIn))
            .atZone(ZoneId.of("Europe/Rome")).toInstant()
    return ReminderPlan(ClockReminderStage.END_DAY, start.plusSeconds(8 * 3600).toEpochMilli())
}

private fun parseReminderTime(value: String): LocalTime? = runCatching {
    val time = value.trim().take(8)
    LocalTime.parse(if (time.length == 5) "$time:00" else time)
}.getOrNull()

private fun snoozeKey(employeeId: String, stage: ClockReminderStage) = "${employeeId}_${stage.id}_until"

private fun Throwable.reminderMessage(): String = message?.takeIf(String::isNotBlank) ?: "Timbratura non riuscita. Riprova."
