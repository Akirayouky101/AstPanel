package it.zgimpianti.dipendenti

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.service.notification.StatusBarNotification
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class RequestPushExperienceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val employeeId = "22222222-2222-4222-8222-222222222222"
    private val requestId = "11111111-1111-4111-8111-111111111111"
    private val data = mapOf("type" to "request_response", "employee_id" to employeeId, "request_id" to requestId)
    private val preferences = context.getSharedPreferences("request-push", Context.MODE_PRIVATE)
    private val manager = context.getSystemService(NotificationManager::class.java)
    private var previousEmployee: String? = null

    private fun waitForNotificationState(condition: () -> Boolean) {
        val deadline = SystemClock.elapsedRealtime() + 5000
        while (!condition() && SystemClock.elapsedRealtime() < deadline) SystemClock.sleep(25)
        assertTrue("Lo stato delle notifiche non si e aggiornato entro 5 secondi", condition())
    }

    private fun postedNotification(): StatusBarNotification {
        waitForNotificationState { manager.activeNotifications.any { it.tag == requestId } }
        return manager.activeNotifications.single { it.tag == requestId }
    }

    private fun cancelNotification() {
        manager.cancel(requestId, 0)
        waitForNotificationState { manager.activeNotifications.none { it.tag == requestId } }
    }

    @Before fun setUp() {
        previousEmployee = preferences.getString("employee", null)
        if (Build.VERSION.SDK_INT >= 33) {
            instrumentation.uiAutomation.executeShellCommand(
                "pm grant ${context.packageName} android.permission.POST_NOTIFICATIONS"
            ).use { descriptor -> android.os.ParcelFileDescriptor.AutoCloseInputStream(descriptor).use { it.readBytes() } }
        }
        cancelNotification()
    }

    @After fun tearDown() {
        cancelNotification()
        preferences.edit().putString("employee", previousEmployee).commit()
    }

    @Test fun responseNotifiesOnlyTheRegisteredAccount() {
        preferences.edit().putString("employee", employeeId).commit()
        RequestPushNotifications.show(context, data)
        val posted = postedNotification()
        assertEquals(RequestPushNotifications.CHANNEL, posted.notification.channelId)
        assertEquals("Risposta alla tua richiesta", posted.notification.extras.getString("android.title"))
        assertTrue(posted.notification.contentIntent != null)
        cancelNotification()

        preferences.edit().putString("employee", "33333333-3333-4333-8333-333333333333").commit()
        RequestPushNotifications.show(context, data)
        assertFalse(manager.activeNotifications.any { it.tag == requestId })
        preferences.edit().remove("employee").commit()
        RequestPushNotifications.show(context, data)
        assertFalse(manager.activeNotifications.any { it.tag == requestId })
    }

    @Test fun notificationIntentPreservesRecipientAndIgnoresMalformedTargets() {
        val intent = Intent().putExtra(RequestPushNotifications.EMPLOYEE_EXTRA, employeeId)
            .putExtra(RequestPushNotifications.REQUEST_EXTRA, requestId)
        assertEquals(RequestPushTarget(employeeId, requestId), RequestPushNotifications.targetFromIntent(intent))
        assertNull(RequestPushNotifications.targetFromIntent(Intent()))
    }

    @Test fun unifiedTaskUsesUpdatesChannelAndExpiredMessagesAreIgnored() {
        preferences.edit().putString("employee", employeeId).commit()
        RequestPushNotifications.show(context, mapOf(
            "type" to "task", "employee_id" to employeeId, "entity_id" to requestId
        ))
        val posted = postedNotification()
        assertEquals("zg-updates", posted.notification.channelId)
        assertEquals("Aggiornamento lavorazioni", posted.notification.extras.getString("android.title"))
        cancelNotification()
        RequestPushNotifications.show(context, data + ("expires_at" to "2000-01-01T00:00:00Z"))
        assertFalse(manager.activeNotifications.any { it.tag == requestId })
    }

    @Test fun internalConversationPushOpensTheThreadInsteadOfAnnouncements() {
        preferences.edit().putString("employee", employeeId).commit()
        val internal = mapOf("type" to "communication", "reason" to "internal_thread",
            "employee_id" to employeeId, "entity_id" to requestId)
        RequestPushNotifications.show(context, internal)
        val posted = postedNotification()
        assertEquals("Comunicazione interna", posted.notification.extras.getString("android.title"))
        assertEquals("internal_thread", requestPushTarget(internal)?.reason)
    }
}
