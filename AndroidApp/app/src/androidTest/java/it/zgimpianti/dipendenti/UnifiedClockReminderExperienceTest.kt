package it.zgimpianti.dipendenti

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.compose.LocalLifecycleOwner
import it.zgimpianti.dipendenti.data.EmployeeProfile
import kotlinx.coroutines.awaitCancellation
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

class UnifiedClockReminderExperienceTest {
    @get:Rule val compose = createComposeRule()
    private val employee = EmployeeProfile("owner", "Diego", "Test", "test@example.invalid", "", "", 60, "Titolare", false)

    private class Owner : LifecycleOwner {
        val registry = LifecycleRegistry(this)
        override val lifecycle: Lifecycle get() = registry
    }

    @Test fun stateChecksWaitForForegroundAndCancelWhenSelectingAttachments() {
        lateinit var owner: Owner
        compose.runOnIdle {
            owner = Owner()
            owner.registry.currentState = Lifecycle.State.CREATED
        }
        val started = AtomicInteger()
        val cancelled = AtomicInteger()
        compose.setContent {
            CompositionLocalProvider(LocalLifecycleOwner provides owner) {
                EmployeeTheme {
                    UnifiedClockReminderHost(employee, 0, {}, stateLoader = {
                        started.incrementAndGet()
                        try { awaitCancellation() } finally { cancelled.incrementAndGet() }
                    })
                }
            }
        }
        compose.runOnIdle { assertEquals(0, started.get()) }
        compose.runOnIdle { owner.registry.currentState = Lifecycle.State.RESUMED }
        compose.waitUntil(5000) { started.get() == 1 }
        compose.runOnIdle { owner.registry.currentState = Lifecycle.State.CREATED }
        compose.waitUntil(5000) { cancelled.get() == 1 }
        compose.runOnIdle { assertEquals(1, started.get()) }
        compose.runOnIdle { owner.registry.currentState = Lifecycle.State.RESUMED }
        compose.waitUntil(5000) { started.get() == 2 }
        compose.runOnIdle { owner.registry.currentState = Lifecycle.State.DESTROYED }
        compose.waitUntil(5000) { cancelled.get() == 2 }
    }

    @Test fun failedCheckShowsSafeErrorAndRecoversAfterReturningToApp() {
        lateinit var owner: Owner
        compose.runOnIdle {
            owner = Owner()
            owner.registry.currentState = Lifecycle.State.RESUMED
        }
        val calls = AtomicInteger()
        compose.setContent {
            CompositionLocalProvider(LocalLifecycleOwner provides owner) {
                EmployeeTheme {
                    UnifiedClockReminderHost(employee, 0, {}, stateLoader = {
                        if (calls.incrementAndGet() == 1) error("permission denied; Headers: sensitive-test-value")
                        buildJsonObject { put("enabled", true); put("muted", false) }
                    })
                }
            }
        }
        compose.onNodeWithText("Impossibile verificare i promemoria.", substring = true).assertIsDisplayed()
        compose.onNodeWithText("sensitive-test-value", substring = true).assertDoesNotExist()
        compose.runOnIdle { owner.registry.currentState = Lifecycle.State.CREATED }
        compose.runOnIdle { owner.registry.currentState = Lifecycle.State.RESUMED }
        compose.waitUntil(5000) { calls.get() >= 2 }
        compose.onNodeWithText("Impossibile verificare i promemoria.", substring = true).assertDoesNotExist()
        compose.runOnIdle {
            assertTrue(RequestPushNotifications.unifiedEnabled.value)
            owner.registry.currentState = Lifecycle.State.DESTROYED
        }
    }
}
