package it.zgimpianti.dipendenti

import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.view.ViewGroup
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

class AppUpdateRotationTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    @Before fun replaceProductionContentWithControlledUpdateCheck() {
        compose.runOnUiThread {
            compose.activity.findViewById<ViewGroup>(android.R.id.content).removeAllViews()
        }
    }

    private fun rotate(orientation: Int, expectedConfiguration: Int) {
        val original = compose.activity
        compose.runOnUiThread { original.requestedOrientation = orientation }
        compose.waitUntil(10_000) {
            compose.activity.resources.configuration.orientation == expectedConfiguration
        }
        compose.waitForIdle()
        assertSame("Rotation must not recreate the activity", original, compose.activity)
    }

    @Test fun rotationDuringStartupKeepsOneSearchAndThenPreservesTheOpenScreen() {
        val calls = AtomicInteger()
        val result = CompletableDeferred<AppRelease?>()
        compose.setContent {
            EmployeeTheme {
                AppUpdateGate(latestReleaseLoader = {
                    calls.incrementAndGet()
                    result.await()
                }) {
                    var count by remember { mutableStateOf(0) }
                    Button(onClick = { count++ }) { Text("Schermata corrente $count") }
                }
            }
        }
        compose.waitUntil(10_000) { calls.get() == 1 }
        rotate(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE, Configuration.ORIENTATION_LANDSCAPE)
        assertEquals(1, calls.get())
        assertEquals(1, compose.onAllNodes(isDialog()).fetchSemanticsNodes().size)
        result.complete(null)
        compose.waitUntil(10_000) { compose.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithText("Schermata corrente 0").performClick()
        rotate(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT, Configuration.ORIENTATION_PORTRAIT)
        rotate(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE, Configuration.ORIENTATION_LANDSCAPE)
        compose.onNodeWithText("Schermata corrente 1").assertIsDisplayed()
        compose.onNodeWithText("Non ci sono nuovi aggiornamenti").assertDoesNotExist()
        assertEquals(1, calls.get())
        assertEquals(0, compose.onAllNodes(isDialog()).fetchSemanticsNodes().size)
    }

    @Test fun restoringAnAlreadyPassedGateDoesNotSearchAgain() {
        val calls = AtomicInteger()
        val restoration = StateRestorationTester(compose)
        restoration.setContent {
            EmployeeTheme {
                AppUpdateGate(latestReleaseLoader = { calls.incrementAndGet(); null }) {
                    Text("App aperta")
                }
            }
        }
        compose.waitUntil(10_000) { compose.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithText("App aperta").assertIsDisplayed()
        restoration.emulateSavedInstanceStateRestore()
        compose.waitForIdle()
        compose.onNodeWithText("App aperta").assertIsDisplayed()
        assertEquals(1, calls.get())
        assertEquals(0, compose.onAllNodes(isDialog()).fetchSemanticsNodes().size)
    }

    @Test fun rotationDoesNotDismissFailedGateAndExplicitRetryStillWorks() {
        val calls = AtomicInteger()
        compose.setContent {
            EmployeeTheme {
                AppUpdateGate(latestReleaseLoader = {
                    if (calls.incrementAndGet() == 1) error("Errore di rete di prova")
                    null
                }) { Text("App aperta") }
            }
        }
        compose.waitUntil(10_000) { calls.get() == 1 }
        rotate(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE, Configuration.ORIENTATION_LANDSCAPE)
        compose.onNodeWithText("App aperta").assertDoesNotExist()
        compose.onNodeWithText("Errore di rete di prova").assertIsDisplayed()
        assertEquals(1, calls.get())
        compose.onNodeWithText("Riprova verifica e download").performClick()
        compose.waitUntil(10_000) { compose.onAllNodes(isDialog()).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithText("App aperta").assertIsDisplayed()
        assertEquals(2, calls.get())
    }
}
