package it.zgimpianti.dipendenti

import android.content.Context
import android.Manifest
import android.util.Log
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.AlertDialog
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import it.zgimpianti.dipendenti.data.AttendanceEntry
import it.zgimpianti.dipendenti.data.EmployeeProfile
import it.zgimpianti.dipendenti.data.EmployeeVehicle
import it.zgimpianti.dipendenti.data.GpsCoordinates
import it.zgimpianti.dipendenti.data.SupabaseRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.JsonObject

@Composable
internal fun UnifiedClockReminderHost(
    employee: EmployeeProfile, revision: Int, onAttendanceChanged: () -> Unit,
    stateLoader: suspend () -> JsonObject = { SupabaseRepository.pushClientState() }
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val prefs = remember { context.getSharedPreferences("request-push", Context.MODE_PRIVATE) }
    var enabled by remember(employee.id) { mutableStateOf(prefs.getBoolean("unified", false)) }
    var loaded by remember(employee.id) { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var activeStage by remember { mutableStateOf<ClockReminderStage?>(null) }
    var assignedVehicleWarning by remember { mutableStateOf<List<EmployeeVehicle>>(emptyList()) }
    var pendingVehicleClockOutAction by remember { mutableStateOf<(() -> Unit)?>(null) }
    var attendance by remember { mutableStateOf<AttendanceEntry?>(null) }
    var saving by remember { mutableStateOf(false) }
    val target by RequestPushNotifications.clockTarget.collectAsState()
    val scope = rememberCoroutineScope()
    var pendingGps by remember { mutableStateOf<((GpsCoordinates?) -> Unit)?>(null) }
    val gpsPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { permissions ->
        val action = pendingGps
        pendingGps = null
        if (action != null) {
            if (permissions.values.any { it }) requestCurrentGps(context, action) else action(null)
        }
    }
    fun requestGps(action: (GpsCoordinates?) -> Unit) {
        val fine = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (fine || coarse) requestCurrentGps(context, action)
        else {
            pendingGps = action
            gpsPermission.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
        }
    }

    LaunchedEffect(employee.id, lifecycleOwner) {
        lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                try {
                    val state = stateLoader()
                    enabled = state["enabled"]?.jsonPrimitive?.booleanOrNull == true
                    RequestPushNotifications.unifiedEnabled.value = enabled
                    RequestPushNotifications.clockMuted.value = state["muted"]?.jsonPrimitive?.booleanOrNull == true
                    prefs.edit().putBoolean("unified", enabled).apply()
                    loaded = true
                    if (enabled) {
                        ClockReminderStage.entries.forEach { ClockReminderNotifications.cancel(context, employee.id, it) }
                        context.getSharedPreferences("clock-reminders", Context.MODE_PRIVATE).edit().clear().apply()
                    }
                    error = null
                } catch (failure: Exception) {
                    if (failure is CancellationException) throw failure
                    Log.e("ClockPush", "Verifica promemoria non riuscita (${failure.javaClass.simpleName})")
                    error = "Impossibile verificare i promemoria. Controlla la connessione o accedi nuovamente se il problema persiste."
                }
                delay(60_000)
            }
        }
    }
    LaunchedEffect(target, enabled, revision) {
        val current = target
        if (!enabled || current?.employeeId != employee.id ||
            current.day != java.time.LocalDate.now(java.time.ZoneId.of("Europe/Rome")).toString()) {
            activeStage = null
            return@LaunchedEffect
        }
        try {
            if (SupabaseRepository.loadCurrentCalendarAbsence(employee.id) != null) {
                activeStage = null
                attendance = null
                NotificationManagerCompat.from(context).cancel(current.requestId, 0)
                RequestPushNotifications.clockTarget.value = null
                return@LaunchedEffect
            }
            val stage = SupabaseRepository.currentClockPushStage()
            activeStage = ClockReminderStage.fromId(stage)?.takeIf { it.id == current.stage }
            attendance = SupabaseRepository.loadTodayAttendance(employee.id)
            if (activeStage == null) RequestPushNotifications.clockTarget.value = null
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            error = "Impossibile verificare le timbrature: ${failure.message.orEmpty()}"
        }
    }
    if (loaded && !enabled) {
        TimeClockReminderHost(employee, revision, onAttendanceChanged)
        return
    }
    error?.let { FeedbackCard(it) }
    activeStage?.let { stage ->
        fun perform(action: suspend () -> Unit) {
            saving = true
            error = null
            scope.launch {
                try {
                    action()
                    activeStage = null
                    RequestPushNotifications.clockTarget.value = null
                } catch (failure: Exception) {
                    if (failure is CancellationException) throw failure
                    error = failure.message ?: "Operazione non riuscita. Riprova."
                } finally { saving = false }
            }
        }
        ClockReminderDialog(
            stage, employee.firstName, employee.lunchBreakMinutes, attendance, saving, error,
            onClock = {
                val action: (GpsCoordinates?) -> Unit = { gps ->
                    perform {
                        check(SupabaseRepository.currentClockPushStage() == stage.id) {
                            "Promemoria non più attuale. Aggiorna le timbrature."
                        }
                        val latest = SupabaseRepository.loadTodayAttendance(employee.id)
                        when (stage) {
                            ClockReminderStage.ENTRY -> SupabaseRepository.clockIn(employee.id, gps)
                            ClockReminderStage.BREAK_START -> SupabaseRepository.startBreak(latest?.id ?: error("Ingresso non trovato."))
                            ClockReminderStage.BREAK_END -> SupabaseRepository.endBreak(latest?.id ?: error("Ingresso non trovato."))
                            ClockReminderStage.END_DAY -> SupabaseRepository.clockOut(latest?.id ?: error("Ingresso non trovato."), gps)
                        }
                        onAttendanceChanged()
                    }
                }
                if (stage == ClockReminderStage.END_DAY) {
                    saving = true
                    error = null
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
            onSnooze = { minutes -> perform { SupabaseRepository.clockPushAction("snooze", stage.id, minutes) } },
            onMuteToday = { perform { SupabaseRepository.clockPushAction("mute_today") } },
            onDismiss = { activeStage = null; RequestPushNotifications.clockTarget.value = null }
        )
        if (assignedVehicleWarning.isNotEmpty()) {
            AlertDialog(
                onDismissRequest = {
                    assignedVehicleWarning = emptyList()
                    pendingVehicleClockOutAction = null
                },
                title = { Text("Mezzo ancora in carico") },
                text = {
                    androidx.compose.foundation.layout.Column {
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
internal fun ClockPushMuteButton() {
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    val muted by RequestPushNotifications.clockMuted.collectAsState()
    TextButton(enabled = !saving && !muted, onClick = {
        saving = true
        scope.launch {
            try {
                SupabaseRepository.clockPushAction("mute_today")
                RequestPushNotifications.clockMuted.value = true
                RequestPushNotifications.clockTarget.value = null
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                error = failure.message ?: "Impossibile sospendere i promemoria."
            } finally { saving = false }
        }
    }) { Text(if (muted) "Promemoria sospesi per oggi" else "Non ricordare le timbrature per oggi") }
    error?.let { FeedbackCard(it) }
}
