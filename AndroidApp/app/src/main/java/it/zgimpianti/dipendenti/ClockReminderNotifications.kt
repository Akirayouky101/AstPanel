package it.zgimpianti.dipendenti

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import it.zgimpianti.dipendenti.data.SupabaseRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

internal enum class ClockReminderStage(val id: String, val title: String, val message: String) {
    ENTRY("entry", "Timbra ingresso", "Non risulta ancora la timbratura di ingresso di oggi."),
    BREAK_START("break_start", "Pausa pranzo", "È il momento di registrare l'inizio della pausa."),
    BREAK_END("break_end", "Fine pausa", "Registra la fine della pausa per riprendere il turno."),
    END_DAY("end_day", "Timbra uscita", "Ricordati di registrare la fine della giornata lavorativa.");

    companion object {
        fun fromId(id: String?): ClockReminderStage? = entries.firstOrNull { it.id == id }
    }
}

internal object ClockReminderNotifications {
    private const val CHANNEL_ID = "timeclock-reminders"
    private const val ACTION_SHOW = "it.zgimpianti.dipendenti.CLOCK_REMINDER"
    private const val ACTION_SNOOZE = "it.zgimpianti.dipendenti.CLOCK_REMINDER_SNOOZE"

    fun schedule(context: Context, employeeId: String, stage: ClockReminderStage, atMillis: Long) {
        if (context.getSharedPreferences("request-push", Context.MODE_PRIVATE).getBoolean("unified", false)) {
            cancel(context, employeeId, stage)
            return
        }
        if (!isWorkingDayAt(atMillis) || !isWorkingDayAt(System.currentTimeMillis())) {
            cancel(context, employeeId, stage)
            return
        }
        ensureChannel(context)
        val intent = Intent(context, ClockReminderReceiver::class.java).apply {
            action = ACTION_SHOW
            putExtra("employee_id", employeeId)
            putExtra("clock_stage", stage.id)
        }
        val requestCode = "$employeeId:${stage.id}".hashCode()
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis.coerceAtLeast(System.currentTimeMillis() + 1_000), pendingIntent)
    }

    fun cancel(context: Context, employeeId: String, stage: ClockReminderStage) {
        val intent = Intent(context, ClockReminderReceiver::class.java).apply { action = ACTION_SHOW }
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            "$employeeId:${stage.id}".hashCode(),
            intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        )
        if (pendingIntent != null) {
            (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(pendingIntent)
            pendingIntent.cancel()
        }
        NotificationManagerCompat.from(context).cancel("clock-${stage.id}-$employeeId".hashCode())
    }

    fun show(context: Context, employeeId: String, stage: ClockReminderStage) {
        if (stage != ClockReminderStage.END_DAY && !isWorkingDayAt(System.currentTimeMillis())) {
            cancel(context, employeeId, stage)
            return
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        ensureChannel(context)
        val openApp = PendingIntent.getActivity(
            context,
            "$employeeId:${stage.id}:open".hashCode(),
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("employee_id", employeeId)
                putExtra("clock_reminder_stage", stage.id)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val snooze = PendingIntent.getBroadcast(
            context,
            "$employeeId:${stage.id}:snooze".hashCode(),
            Intent(context, ClockReminderReceiver::class.java).apply {
                action = ACTION_SNOOZE
                putExtra("employee_id", employeeId)
                putExtra("clock_stage", stage.id)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(stage.title)
            .setContentText(stage.message)
            .setStyle(NotificationCompat.BigTextStyle().bigText(stage.message))
            .setContentIntent(openApp)
            .addAction(0, "Rimanda 15 min", snooze)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .build()
        runCatching { NotificationManagerCompat.from(context).notify("clock-${stage.id}-$employeeId".hashCode(), notification) }
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL_ID, "Promemoria timbrature", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Promemoria per ingresso, pause e uscita"
            })
        }
    }

    internal fun snooze(context: Context, employeeId: String, stage: ClockReminderStage) {
        val until = System.currentTimeMillis() + 15 * 60 * 1000L
        context.getSharedPreferences("clock-reminders", Context.MODE_PRIVATE).edit()
            .putLong("${employeeId}_${stage.id}_until", until)
            .apply()
        schedule(context, employeeId, stage, until)
    }
}

class ClockReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val employeeId = intent.getStringExtra("employee_id") ?: return
        val stage = ClockReminderStage.fromId(intent.getStringExtra("clock_stage")) ?: return
        if (context.getSharedPreferences("request-push", Context.MODE_PRIVATE).getBoolean("unified", false)) {
            ClockReminderNotifications.cancel(context, employeeId, stage)
            return
        }
        if (stage != ClockReminderStage.END_DAY && !isWorkingDayAt(System.currentTimeMillis())) {
            ClockReminderNotifications.cancel(context, employeeId, stage)
            return
        }
        when (intent.action) {
            "it.zgimpianti.dipendenti.CLOCK_REMINDER_SNOOZE" -> ClockReminderNotifications.snooze(context, employeeId, stage)
            "it.zgimpianti.dipendenti.CLOCK_REMINDER" -> {
                val pendingResult = goAsync()
                CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
                    try {
                        if (SupabaseRepository.loadCurrentCalendarAbsence(employeeId) != null) {
                            ClockReminderNotifications.cancel(context, employeeId, stage)
                        } else {
                            ClockReminderNotifications.show(context, employeeId, stage)
                        }
                    } catch (failure: Exception) {
                        if (failure is CancellationException) throw failure
                        Log.e("ClockReminder", "Impossibile verificare l'assenza prima del promemoria", failure)
                        ClockReminderNotifications.cancel(context, employeeId, stage)
                    } finally {
                        pendingResult.finish()
                    }
                }
            }
        }
    }
}
