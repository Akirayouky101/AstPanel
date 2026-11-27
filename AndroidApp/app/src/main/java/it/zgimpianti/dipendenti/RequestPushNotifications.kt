package it.zgimpianti.dipendenti

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import it.zgimpianti.dipendenti.data.SupabaseRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.tasks.await
import java.util.UUID
import java.time.Instant
import java.util.concurrent.TimeUnit

internal data class RequestPushTarget(
    val employeeId: String, val requestId: String,
    val type: String = "request_response", val stage: String? = null, val day: String? = null,
    val reason: String? = null
)

internal fun requestPushTarget(data: Map<String, String>): RequestPushTarget? {
    val type = data["type"] ?: return null
    if (type !in setOf("request_response", "task", "communication", "clock_reminder", "approval")) return null
    val employeeId = data["employee_id"] ?: return null
    val requestId = data["request_id"] ?: data["entity_id"] ?: return null
    if (listOf(employeeId, requestId).any { value ->
        runCatching { UUID.fromString(value).toString() != value.lowercase() }.getOrDefault(true)
    }) return null
    if (type == "clock_reminder" && (ClockReminderStage.fromId(data["stage"]) == null ||
        runCatching { java.time.LocalDate.parse(data["day"]) }.isFailure)) return null
    return RequestPushTarget(employeeId, requestId, type,
        data["stage"].takeIf { type == "clock_reminder" }, data["day"].takeIf { type == "clock_reminder" },
        data["reason"].takeIf { type == "communication" && it == "internal_thread" })
}

@Composable
internal fun RequestPushSetup(employeeId: String) {
    val context = LocalContext.current
    var error by remember(employeeId) { mutableStateOf<String?>(null) }
    var attempt by remember { mutableStateOf(0) }
    val unified by RequestPushNotifications.unifiedEnabled.collectAsState()
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) error = "Notifiche disattivate. Puoi abilitarle nelle impostazioni Android dell'app."
    }
    LaunchedEffect(employeeId, attempt) {
        RequestPushNotifications.ensureChannel(context)
        val prefs = context.getSharedPreferences("request-push-permission", Context.MODE_PRIVATE)
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            !prefs.getBoolean("asked", false)
        ) {
            prefs.edit().putBoolean("asked", true).apply()
            permission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        try {
            RequestPushNotifications.register(context)
            RequestPushNotifications.unifiedEnabled.value = SupabaseRepository.pushClientState()["enabled"]?.toString() == "true"
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            Log.e("RequestPush", "Registrazione notifiche non riuscita (${failure.javaClass.simpleName})")
            error = "Impossibile attivare le notifiche. Riprova o contatta l'ufficio."
            RequestPushNotifications.scheduleRegistration(context)
        }
    }
    error?.let { message ->
        FeedbackCard(message, onRetry = { error = null; attempt++ })
    }
    if (unified) ClockPushMuteButton()
}

internal object RequestPushNotifications {
    const val CHANNEL = "request-responses"
    const val EMPLOYEE_EXTRA = "request_push_employee"
    const val REQUEST_EXTRA = "request_push_id"
    private const val TYPE_EXTRA = "zg_push_type"
    private const val STAGE_EXTRA = "zg_push_stage"
    private const val DAY_EXTRA = "zg_push_day"
    private const val REASON_EXTRA = "zg_push_reason"
    private const val WORK_NAME = "register-request-push"
    private const val PREFS = "request-push"
    private const val EMPLOYEE = "employee"
    private const val TOKEN = "token"
    val registrationMutex = Mutex()
    val clockTarget = kotlinx.coroutines.flow.MutableStateFlow<RequestPushTarget?>(null)
    val clockMuted = kotlinx.coroutines.flow.MutableStateFlow(false)
    val unifiedEnabled = kotlinx.coroutines.flow.MutableStateFlow(false)

    fun ensureChannel(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "Risposte alle richieste", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Risposte dell'ufficio alle tue richieste"
            }
        )
        manager.createNotificationChannel(NotificationChannel(
            "zg-updates", "Lavori, avvisi e promemoria", NotificationManager.IMPORTANCE_HIGH
        ))
    }

    fun scheduleRegistration(context: Context) {
        WorkManager.getInstance(context).enqueueUniqueWork(
            WORK_NAME,
            ExistingWorkPolicy.APPEND_OR_REPLACE,
            OneTimeWorkRequestBuilder<RegisterPushWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .build()
        )
    }

    suspend fun register(context: Context) = registrationMutex.withLock {
        val employee = SupabaseRepository.currentEmployee() ?: return@withLock
        val token = FirebaseMessaging.getInstance().token.await()
        SupabaseRepository.registerPushToken(token)
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(EMPLOYEE, employee.id).putString(TOKEN, token).apply()
    }

    suspend fun signOut(context: Context) = registrationMutex.withLock {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val employeeId = prefs.getString(EMPLOYEE, null)
        // Unregister before ending the session, while the owner can still revoke the token.
        prefs.getString(TOKEN, null)?.let { SupabaseRepository.unregisterPushToken(it) }
        SupabaseRepository.signOut()
        prefs.edit().clear().apply()
        clockTarget.value = null
        clockMuted.value = false
        unifiedEnabled.value = false
        ClockReminderStage.entries.forEach { stage ->
            employeeId?.let { ClockReminderNotifications.cancel(context, it, stage) }
        }
        val manager = NotificationManagerCompat.from(context)
        manager.activeNotifications.filter { it.notification.channelId in setOf(CHANNEL, "zg-updates", "timeclock-reminders") }
            .forEach { manager.cancel(it.tag, it.id) }
    }

    fun show(context: Context, data: Map<String, String>) {
        val target = requestPushTarget(data) ?: return
        data["expires_at"]?.let { expires ->
            if (runCatching { Instant.parse(expires).toEpochMilli() <= System.currentTimeMillis() }.getOrDefault(true)) return
        }
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getString(EMPLOYEE, null) != target.employeeId) return
        val eventId = data["event_id"]
        val seen = prefs.getStringSet("seen-events", emptySet()).orEmpty()
        if (eventId != null && eventId in seen) return
        if (target.type == "clock_reminder") clockTarget.value = target
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(
                context, Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED) return
        ensureChannel(context)
        val open = PendingIntent.getActivity(
            context, target.requestId.hashCode(),
            (if (target.type == "approval") Intent(Intent.ACTION_VIEW,
                android.net.Uri.parse("https://ast-panel.vercel.app/Admin/richiesta-preventivi-fornitori.html"))
            else Intent(context, MainActivity::class.java)).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(EMPLOYEE_EXTRA, target.employeeId)
                putExtra(REQUEST_EXTRA, target.requestId)
                putExtra(TYPE_EXTRA, target.type)
                putExtra(STAGE_EXTRA, target.stage)
                putExtra(DAY_EXTRA, target.day)
                putExtra(REASON_EXTRA, target.reason)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val (title, text) = when (target.type) {
            "task" -> "Aggiornamento lavorazioni" to "Controlla le lavorazioni assegnate."
            "communication" -> if (target.reason == "internal_thread")
                (data["notification_title"] ?: "Comunicazione interna") to
                    (data["notification_body"] ?: "Hai un nuovo messaggio nelle Comunicazioni Interne.")
                else "Nuova comunicazione" to "Hai una nuova comunicazione da leggere."
            "approval" -> "Aggiornamento preventivo" to "Apri il pannello web per consultare il preventivo."
            "clock_reminder" -> {
                val stage = ClockReminderStage.fromId(target.stage) ?: return
                stage.title to stage.message
            }
            else -> "Risposta alla tua richiesta" to "L'ufficio ha aggiornato una tua richiesta. Tocca per leggerla."
        }
        try {
            NotificationManagerCompat.from(context).notify(
                target.requestId, 0,
                NotificationCompat.Builder(context, if (target.type == "request_response") CHANNEL else "zg-updates")
                    .setSmallIcon(R.drawable.ic_request_notification)
                    .setContentTitle(title)
                    .setContentText(text)
                    .setStyle(NotificationCompat.BigTextStyle().bigText(text).setBigContentTitle(title))
                    .setContentIntent(open).setAutoCancel(true)
                    .setOnlyAlertOnce(true)
                    .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                    .setPriority(NotificationCompat.PRIORITY_HIGH).build()
            )
            if (eventId != null) prefs.edit().putStringSet("seen-events", (seen.toList().takeLast(127) + eventId).toSet()).apply()
        } catch (failure: SecurityException) {
            Log.w("RequestPush", "Permesso notifiche non disponibile", failure)
        }
    }

    fun targetFromIntent(intent: Intent): RequestPushTarget? = requestPushTarget(
        mapOf(
            "type" to (intent.getStringExtra(TYPE_EXTRA) ?: "request_response"),
            "employee_id" to intent.getStringExtra(EMPLOYEE_EXTRA).orEmpty(),
            "request_id" to intent.getStringExtra(REQUEST_EXTRA).orEmpty(),
            "stage" to intent.getStringExtra(STAGE_EXTRA).orEmpty(),
            "day" to intent.getStringExtra(DAY_EXTRA).orEmpty(),
            "reason" to intent.getStringExtra(REASON_EXTRA).orEmpty()
        )
    )
}

class RegisterPushWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result = try {
        RequestPushNotifications.register(applicationContext)
        Result.success()
    } catch (failure: Exception) {
        if (failure is CancellationException) throw failure
        Log.e("RequestPush", "Registrazione notifiche non riuscita: nuovo tentativo pianificato (${failure.javaClass.simpleName})")
        Result.retry()
    }
}

class RequestMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        RequestPushNotifications.scheduleRegistration(this)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        val target = requestPushTarget(data)
        if (target?.type != "clock_reminder") {
            RequestPushNotifications.show(this, data)
            return
        }
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            try {
                if (SupabaseRepository.loadCurrentCalendarAbsence(target.employeeId) != null) {
                    if (RequestPushNotifications.clockTarget.value?.requestId == target.requestId) {
                        RequestPushNotifications.clockTarget.value = null
                    }
                    return@launch
                }
            } catch (failure: Exception) {
                if (failure is CancellationException) throw failure
                Log.w("RequestPush", "Impossibile verificare l'assenza prima del promemoria timbratura", failure)
            }
            RequestPushNotifications.show(this@RequestMessagingService, data)
        }
    }
}
