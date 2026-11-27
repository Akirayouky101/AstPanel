package it.zgimpianti.amministratori

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.TextButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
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
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.tasks.await
import java.io.IOException
import java.time.Instant
import java.util.UUID
import java.util.concurrent.TimeUnit

internal data class AdminPushTarget(val userId: String, val entityId: String, val eventId: String, val type: String)

internal fun adminPushTarget(data: Map<String, String>, now: Instant = Instant.now()): AdminPushTarget? {
    val type = data["type"]
    if (type != "admin_request" && type != "admin_internal") return null
    val user = data["employee_id"] ?: return null
    val request = data["entity_id"] ?: return null
    val event = data["event_id"] ?: return null
    if (listOf(user, request, event).any { value ->
            runCatching { UUID.fromString(value).toString() != value.lowercase() }.getOrDefault(true)
        }) return null
    val expires = data["expires_at"] ?: return null
    if (runCatching { !Instant.parse(expires).isAfter(now) }.getOrDefault(true)) return null
    return AdminPushTarget(user, request, event, type)
}

internal object AdminPush {
    private const val PREFS = "admin-push"
    private const val OWNER = "owner"
    private const val TOKEN = "token"
    private const val ACTIVE = "active"
    private const val CHANNEL = "admin-requests"
    private const val INTERNAL_CHANNEL = "admin-internal"
    private const val WORK = "admin-push-register"
    private val mutex = Mutex()
    const val USER_EXTRA = "admin-push-user"
    const val REQUEST_EXTRA = "admin-push-request"
    const val INTERNAL_EXTRA = "admin-push-internal"

    fun schedule(context: Context) {
        WorkManager.getInstance(context).enqueueUniqueWork(WORK, ExistingWorkPolicy.REPLACE,
            OneTimeWorkRequestBuilder<AdminPushWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS).build())
    }

    suspend fun activate(context: Context, userId: String, repository: AdminRepository) = mutex.withLock {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.edit().putBoolean(ACTIVE, true).putString(OWNER, userId).commit())
            throw IOException("Impossibile salvare le impostazioni notifiche.")
        registerLocked(context, userId, repository)
    }

    private suspend fun registerLocked(context: Context, userId: String, repository: AdminRepository) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(ACTIVE, false) || prefs.getString(OWNER, null) != userId) return
        val token = FirebaseMessaging.getInstance().token.await()
        val previous = prefs.getString(TOKEN, null)
        if (previous != null && previous != token) repository.unregisterPushToken(previous)
        if (!prefs.edit().putString(TOKEN, token).commit()) throw IOException("Impossibile salvare il token notifiche.")
        repository.registerPushToken(token)
    }

    suspend fun retry(context: Context, repository: AdminRepository) = mutex.withLock {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val userId = prefs.getString(OWNER, null)
        if (!prefs.getBoolean(ACTIVE, false) || userId == null) return@withLock
        if (!repository.hasSession()) {
            disableLocal(context)
            return@withLock
        }
        val profile = try {
            repository.session()
        } catch (failure: AdminApiException) {
            if (failure.status !in listOf(401, 403)) throw failure
            disableLocal(context)
            return@withLock
        }
        if (profile.firstLogin || profile.id != userId) {
            disableLocal(context)
            return@withLock
        }
        registerLocked(context, userId, repository)
    }

    private fun disableLocal(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.edit().putBoolean(ACTIVE, false).commit()) throw IOException("Impossibile disattivare le notifiche.")
        NotificationManagerCompat.from(context).cancelAll()
    }

    suspend fun signOut(context: Context, repository: AdminRepository): String? = mutex.withLock {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        disableLocal(context)
        WorkManager.getInstance(context).cancelUniqueWork(WORK)
        val warning = try {
            prefs.getString(TOKEN, null)?.let { repository.unregisterPushToken(it) }
            null
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            Log.w("AdminPush", "Revoca del token notifiche non confermata (${failure.javaClass.simpleName})")
            "Notifiche disattivate su questo dispositivo; la revoca sul server non e stata confermata."
        }
        if (warning == null && !prefs.edit().clear().commit()) throw IOException("Impossibile cancellare le impostazioni notifiche.")
        warning
    }

    fun show(context: Context, data: Map<String, String>) {
        val target = adminPushTarget(data) ?: return
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(ACTIVE, false) || prefs.getString(OWNER, null) != target.userId) return
        val seen = prefs.getStringSet("seen-events", emptySet()).orEmpty()
        if (target.eventId in seen) return
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED) return
        val manager = context.getSystemService(NotificationManager::class.java)
        val internal = target.type == "admin_internal"
        val channel = if (internal) INTERNAL_CHANNEL else CHANNEL
        manager.createNotificationChannel(NotificationChannel(channel,
            if (internal) "Comunicazioni interne" else "Nuove richieste", NotificationManager.IMPORTANCE_HIGH))
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(USER_EXTRA, target.userId)
            putExtra(if (internal) INTERNAL_EXTRA else REQUEST_EXTRA, target.entityId)
        }
        val pending = PendingIntent.getActivity(context, "${target.type}:${target.entityId}".hashCode(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        try {
            NotificationManagerCompat.from(context).notify(target.eventId, 0,
                NotificationCompat.Builder(context, channel)
                    .setSmallIcon(R.drawable.ic_admin_notification)
                    .setContentTitle(if (internal) "Comunicazione interna" else "Nuova richiesta")
                    .setContentText(if (internal) "Hai un nuovo messaggio. Apri l'app per leggerlo."
                        else "Un dipendente ha inviato una richiesta. Apri l'app per consultarla.")
                    .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                    .setContentIntent(pending).setAutoCancel(true).setOnlyAlertOnce(true).build())
            prefs.edit().putStringSet("seen-events", (seen.toList().takeLast(127) + target.eventId).toSet()).apply()
        } catch (failure: SecurityException) {
            Log.w("AdminPush", "Permesso notifiche non disponibile", failure)
        }
    }
}

@Composable
internal fun AdminPushSetup(profile: AdminUser, repository: AdminRepository) {
    val context = LocalContext.current
    var error by remember(profile.id) { mutableStateOf<String?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) error = "Notifiche disattivate. Puoi abilitarle nelle impostazioni Android."
    }
    LaunchedEffect(profile.id, attempt) {
        val prefs = context.getSharedPreferences("admin-push-permission", Context.MODE_PRIVATE)
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED) {
            if (!prefs.getBoolean("asked", false)) {
                prefs.edit().putBoolean("asked", true).apply()
                permission.launch(Manifest.permission.POST_NOTIFICATIONS)
            } else error = "Notifiche disattivate. Puoi abilitarle nelle impostazioni Android."
        }
        try {
            AdminPush.activate(context.applicationContext, profile.id, repository)
        } catch (failure: Exception) {
            if (failure is CancellationException) throw failure
            Log.e("AdminPush", "Registrazione notifiche non riuscita (${failure.javaClass.simpleName})")
            error = "Impossibile attivare le notifiche. Riprova."
            AdminPush.schedule(context)
        }
    }
    error?.let { message ->
        StatusMessage(message, true)
        TextButton(onClick = { error = null; attempt++ }) { Text("Riprova notifiche") }
    }
}

class AdminPushWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = try {
        AdminPush.retry(applicationContext, SupabaseAdminRepository())
        Result.success()
    } catch (failure: Exception) {
        if (failure is CancellationException) throw failure
        if (failure is AdminApiException && failure.status in listOf(401, 403)) Result.success()
        else {
            Log.w("AdminPush", "Registrazione notifiche non riuscita: nuovo tentativo pianificato")
            Result.retry()
        }
    }
}

class AdminMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) = AdminPush.schedule(this)
    override fun onMessageReceived(message: RemoteMessage) = AdminPush.show(this, message.data)
}
