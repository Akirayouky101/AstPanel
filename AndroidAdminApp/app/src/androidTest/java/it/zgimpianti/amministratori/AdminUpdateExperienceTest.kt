package it.zgimpianti.amministratori

import androidx.activity.ComponentActivity
import androidx.compose.material3.Text
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import java.io.File

class AdminUpdateExperienceTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test
    fun noUpdateDoesNotCheckAgainOnForegroundOrRecomposition() {
        val repo = UpdateUiRepository()
        compose.setContent {
            val model: AdminUpdateViewModel = viewModel(factory = viewModelFactory { initializer { AdminUpdateViewModel(repo) } })
            AdminTheme { AdminUpdateGate(model) { Text("Area amministratori") } }
        }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Area amministratori").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Area amministratori").assertIsDisplayed()
        assertEquals(1, repo.checks)
        compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        compose.onNodeWithText("Area amministratori").assertIsDisplayed()
        assertEquals(1, repo.checks)
    }

    @Test
    fun requiredUpdateNeverShowsAppAndCanceledInstallationRemainsBlocked() {
        val repo = UpdateUiRepository().apply { newVersion = true }
        lateinit var model: AdminUpdateViewModel
        compose.setContent {
            model = viewModel(factory = viewModelFactory { initializer { AdminUpdateViewModel(repo) } })
            AdminTheme { AdminUpdateGate(model) { Text("Area amministratori") } }
        }
        compose.onNodeWithText("Aggiornamento obbligatorio").assertIsDisplayed()
        compose.onNodeWithText("Installa aggiornamento").assertIsDisplayed()
        compose.onNodeWithText("Area amministratori").assertDoesNotExist()
        compose.runOnIdle { model.installerFailed("Installazione annullata") }
        compose.onNodeWithText("Installazione annullata").assertIsDisplayed()
        compose.onNodeWithText("Area amministratori").assertDoesNotExist()
        assertEquals(1, repo.checks)
    }

    @Test
    fun failureRequiresExplicitRetry() {
        val repo = UpdateUiRepository().apply { offline = true }
        compose.setContent {
            val model: AdminUpdateViewModel = viewModel(factory = viewModelFactory { initializer { AdminUpdateViewModel(repo) } })
            AdminTheme { AdminUpdateGate(model) { Text("Area amministratori") } }
        }
        compose.onNodeWithText("Impossibile completare il controllo aggiornamenti.").assertIsDisplayed()
        compose.onNodeWithText("Area amministratori").assertDoesNotExist()
        compose.runOnIdle { repo.offline = false }
        compose.onNodeWithText("Riprova").performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Area amministratori").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Area amministratori").assertIsDisplayed()
        assertEquals(2, repo.checks)
    }

    @Test
    fun noUpdateConfirmationRemainsVisibleBeforeOpeningApp() {
        compose.mainClock.autoAdvance = false
        val repo = UpdateUiRepository()
        compose.setContent {
            val model: AdminUpdateViewModel = viewModel(factory = viewModelFactory { initializer { AdminUpdateViewModel(repo) } })
            AdminTheme { AdminUpdateGate(model) { Text("Area amministratori") } }
        }
        compose.onNodeWithText("Non ci sono nuovi aggiornamenti").assertIsDisplayed()
        compose.onNodeWithText("Area amministratori").assertDoesNotExist()
        compose.mainClock.advanceTimeBy(800)
        compose.onNodeWithText("Non ci sono nuovi aggiornamenti").assertIsDisplayed()
        compose.mainClock.advanceTimeBy(150)
        compose.onNodeWithText("Area amministratori").assertIsDisplayed()
        assertEquals(1, repo.checks)
    }
}

private class UpdateUiRepository : AdminUpdates {
    var checks = 0
    var newVersion = false
    var offline = false
    override suspend fun latest(): AdminRelease? {
        checks++
        check(!offline) { "Connessione non disponibile." }
        return if (newVersion) AdminRelease(3, "0.1.2", "releases/it.zgimpianti.amministratori/3/release.apk", "a".repeat(64)) else null
    }
    override suspend fun download(release: AdminRelease, progress: (Int) -> Unit): File {
        progress(100)
        return File("test-only.apk")
    }
}
