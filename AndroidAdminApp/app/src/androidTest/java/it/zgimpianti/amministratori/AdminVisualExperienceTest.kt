package it.zgimpianti.amministratori

import android.graphics.Bitmap
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.lifecycle.viewmodel.initializer
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File

class AdminVisualExperienceTest {
    @get:Rule val compose = createComposeRule()

    private fun screenshot(name: String, dialog: Boolean = false) {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val node = if (dialog) compose.onNode(isDialog()) else compose.onRoot()
        File(context.filesDir, name).outputStream().use {
            node.captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    @Test fun introMatchesEmployeeTimingAndStartsAppInParallel() {
        compose.mainClock.autoAdvance = false
        var started = false
        compose.setContent {
            AdminTheme {
                AppIntro(true, AppIntroEdition.AUTUMN) {
                    LaunchedEffect(Unit) { started = true }
                    Text("Contenuto pronto")
                }
            }
        }
        compose.mainClock.advanceTimeBy(1750)
        compose.runOnIdle { assertTrue(started) }
        compose.onNodeWithText("AUTUNNO").assertIsDisplayed()
        compose.onNodeWithText("ZG AMMINISTRATORI").assertIsDisplayed()
        compose.onNodeWithText("Contenuto pronto").assertDoesNotExist()
        screenshot("admin-intro.png")
        compose.mainClock.advanceTimeBy(1600)
        compose.onNodeWithText("Tocca per continuare").assertExists()
        compose.mainClock.advanceTimeBy(250)
        compose.onNodeWithText("Tocca per continuare").assertDoesNotExist()
        compose.onNodeWithText("Contenuto pronto").assertExists()
    }

    @Test fun introSkipAndRestorationDoNotReplayAnimation() {
        compose.mainClock.autoAdvance = false
        val restoration = StateRestorationTester(compose)
        restoration.setContent {
            AdminTheme { AppIntro(true, AppIntroEdition.AUTUMN) { Text("Contenuto pronto") } }
        }
        compose.onNodeWithText("Tocca per continuare").performClick()
        compose.mainClock.advanceTimeByFrame()
        restoration.emulateSavedInstanceStateRestore()
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithText("Tocca per continuare").assertDoesNotExist()
        compose.onNodeWithText("Contenuto pronto").assertExists()
    }

    @Test fun warmStartDoesNotShowIntro() {
        compose.setContent { AdminTheme { AppIntro(false) { Text("Contenuto pronto") } } }
        compose.onNodeWithText("Tocca per continuare").assertDoesNotExist()
        compose.onNodeWithText("Contenuto pronto").assertExists()
    }

    @Test fun compactIntroWithLargeTextKeepsLogoAndSkipVisible() {
        compose.mainClock.autoAdvance = false
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, 1.5f)) {
                AdminTheme { Box(Modifier.size(320.dp, 600.dp)) {
                    AppIntro(true, AppIntroEdition.AUTUMN) { Text("Contenuto pronto") }
                } }
            }
        }
        compose.mainClock.advanceTimeBy(1750)
        compose.onNodeWithContentDescription("ZG Impianti S.R.L.").assertIsDisplayed()
        compose.onNodeWithText("ZG AMMINISTRATORI").assertIsDisplayed()
        compose.onNodeWithText("Tocca per continuare").assertIsDisplayed().performClick()
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithText("Contenuto pronto").assertExists()
    }

    @Test fun loginHomeFormAndLogoutUseEmployeeVisualPatterns() {
        val repo = UiRepository()
        compose.setContent {
            val model: AdminViewModel = androidx.lifecycle.viewmodel.compose.viewModel(factory = androidx.lifecycle.viewmodel.viewModelFactory {
                initializer { AdminViewModel(repo) }
            })
            val state by model.state.collectAsState()
            AdminTheme { AdminApp(state, model) }
        }
        compose.onNodeWithContentDescription("ZG Impianti S.R.L.").assertIsDisplayed()
        screenshot("admin-login.png")
        compose.onNodeWithText("Email").performTextInput("admin@example.test")
        compose.onNodeWithText("Password").performTextInput("Password!123")
        compose.onNodeWithText("Accedi").performScrollTo().performClick()
        compose.onNodeWithText("Anagrafica").assertIsDisplayed()
        screenshot("admin-home.png")
        compose.onNodeWithText("Utenti").performScrollTo().performClick()
        compose.onNodeWithText("Nuovo utente").performClick()
        compose.onNode(isDialog()).assertExists()
        compose.onNodeWithContentDescription("Chiudi").assertIsDisplayed()
        compose.onNodeWithText("Nome *").assertIsDisplayed()
        screenshot("admin-user-dialog.png", dialog = true)
        compose.onNodeWithContentDescription("Chiudi").performClick()
        compose.onNodeWithContentDescription("Esci").performClick()
        compose.onNodeWithText("Uscire dall'account?").assertIsDisplayed()
        compose.onNodeWithText("Resta qui").performClick()
        compose.onNodeWithText("Utenti").assertExists()
        compose.onNodeWithContentDescription("Esci").performClick()
        compose.onNodeWithText("Esci", substring = false).performClick()
        compose.onNodeWithText("Accedi").assertExists()
    }

    @Test fun loginErrorsAppearInDismissibleModalLikeEmployeeApp() {
        lateinit var model: AdminViewModel
        compose.setContent {
            model = androidx.lifecycle.viewmodel.compose.viewModel(factory = androidx.lifecycle.viewmodel.viewModelFactory {
                initializer { AdminViewModel(UiRepository()) }
            })
            val state by model.state.collectAsState()
            AdminTheme { AdminApp(state, model) }
        }
        compose.runOnIdle { model.signIn("", "") }
        compose.onNodeWithText("Accesso non riuscito").assertIsDisplayed()
        compose.onNodeWithText("Inserire email e password.").assertIsDisplayed()
        compose.onNodeWithText("Ho capito").performClick()
        compose.onNodeWithText("Accesso non riuscito").assertDoesNotExist()
    }

    @Test fun formCloseIsDisabledUntilSavingCompletes() {
        var saving by mutableStateOf(true)
        var dismissed = false
        compose.setContent {
            AdminTheme {
                AdminFormDialog("Modifica cliente", "Cliente di prova", saving, { dismissed = true }) {
                    Text("Contenuto anagrafica")
                }
            }
        }
        compose.onNodeWithText("Modifica cliente").assertIsDisplayed()
        compose.onNodeWithContentDescription("Chiudi").assertIsNotEnabled().performClick()
        compose.runOnIdle { assertFalse(dismissed); saving = false }
        compose.onNodeWithContentDescription("Chiudi").assertIsEnabled().performClick()
        compose.runOnIdle { assertTrue(dismissed) }
    }
}
