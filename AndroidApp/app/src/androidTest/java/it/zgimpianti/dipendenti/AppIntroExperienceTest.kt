package it.zgimpianti.dipendenti

import android.graphics.Bitmap
import androidx.compose.material3.Text
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File

class AppIntroExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun introLastsThreeAndAHalfSecondsWhileAppStartsInParallel() {
        compose.mainClock.autoAdvance = false
        var started = false
        compose.setContent { EmployeeTheme { AppIntro(true, AppIntroEdition.LUMINARIE) {
            LaunchedEffect(Unit) { started = true }
            Text("Contenuto pronto")
        } } }
        compose.mainClock.advanceTimeBy(1750)
        compose.runOnIdle { assertTrue(started) }
        compose.onNodeWithContentDescription("ZG Impianti S.R.L.").assertExists()
        compose.onNodeWithText("INSTALLAZIONE LUMINARIE").assertIsDisplayed()
        compose.onNodeWithText("Contenuto pronto").assertDoesNotExist()
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        File(context.filesDir, "app-luminarie-intro.png").outputStream().use {
            compose.onRoot().captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        compose.mainClock.advanceTimeBy(1600)
        compose.onNodeWithContentDescription("ZG Impianti S.R.L.").assertExists()
        compose.onNodeWithText("Contenuto pronto").assertDoesNotExist()
        compose.mainClock.advanceTimeBy(250)
        compose.onNodeWithContentDescription("ZG Impianti S.R.L.").assertDoesNotExist()
        compose.onNodeWithText("Contenuto pronto").assertExists()
    }

    @Test fun tappingSkipsIntroAndRestorationDoesNotReplayIt() {
        compose.mainClock.autoAdvance = false
        val restoration = StateRestorationTester(compose)
        restoration.setContent { EmployeeTheme { AppIntro(true, AppIntroEdition.LUMINARIE) { Text("Contenuto pronto") } } }
        compose.onNodeWithText("Tocca per continuare").performClick()
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithText("Contenuto pronto").assertExists()
        restoration.emulateSavedInstanceStateRestore()
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithText("Tocca per continuare").assertDoesNotExist()
        compose.onNodeWithText("Contenuto pronto").assertExists()
    }

    @Test fun warmStartShowsContentImmediately() {
        compose.setContent { EmployeeTheme { AppIntro(false) { Text("Contenuto pronto") } } }
        compose.onNodeWithText("Tocca per continuare").assertDoesNotExist()
        compose.onNodeWithText("Contenuto pronto").assertExists()
    }

    @Test fun compactScreenWithLargeTextKeepsLogoAndSkipVisible() {
        compose.mainClock.autoAdvance = false
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, 1.5f)) {
                EmployeeTheme { Box(Modifier.size(320.dp, 600.dp)) {
                    AppIntro(true, AppIntroEdition.LUMINARIE) { Text("Contenuto pronto") }
                } }
            }
        }
        compose.mainClock.advanceTimeBy(1750)
        compose.onNodeWithContentDescription("ZG Impianti S.R.L.").assertIsDisplayed()
        compose.onNodeWithText("ZG DIPENDENTI").assertIsDisplayed()
        compose.onNodeWithText("INSTALLAZIONE LUMINARIE").assertIsDisplayed()
        compose.onNodeWithText("Tocca per continuare").assertIsDisplayed().performClick()
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithText("Contenuto pronto").assertExists()
    }
}
