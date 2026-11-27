package it.zgimpianti.amministratori

import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.lifecycle.viewmodel.initializer
import kotlinx.coroutines.CompletableDeferred
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class AdminWarehouseHostExperienceTest {
    @get:Rule val compose = createComposeRule()

    private fun start(): Pair<UiRepository, AdminViewModel> {
        val repo = UiRepository(role = "dipendente")
        lateinit var model: AdminViewModel
        compose.setContent {
            model = androidx.lifecycle.viewmodel.compose.viewModel(factory = androidx.lifecycle.viewmodel.viewModelFactory {
                initializer { AdminViewModel(repo) }
            })
            val state by model.state.collectAsState()
            AdminTheme { AdminApp(state, model) }
        }
        compose.onNodeWithText("Email").performTextInput("admin@example.test")
        compose.onNodeWithText("Password").performTextInput("Password!123")
        compose.onNodeWithText("Accedi").performScrollTo().performClick()
        compose.onNode(hasScrollAction()).performScrollToNode(hasText("Ordini fornitori"))
        compose.onNodeWithText("Ordini fornitori").performClick()
        return repo to model
    }

    @Test fun warehouseDraftSurvivesActualAccessGateCheckThenIsDiscardedOnRevocation() {
        val (repo, model) = start()
        compose.onNodeWithText("Nuovo ordine").performClick()
        compose.onNodeWithText("Oggetto").performTextInput("Bozza privata")
        val wait = CompletableDeferred<Unit>()
        compose.runOnIdle { repo.sessionWait = wait; model.refreshAccess(hideUntilChecked = true) }
        compose.onNodeWithText("Bozza privata").assertDoesNotExist()
        assertEquals(AccessGate.CHECKING, model.state.value.gate)
        compose.runOnIdle { wait.complete(Unit) }
        compose.onNodeWithText("Oggetto").assertTextContains("Bozza privata")
        compose.runOnIdle { repo.sessionWait = null; repo.revoked = true; model.refreshAccess(hideUntilChecked = true) }
        compose.onNodeWithText("Abilitazione richiesta").assertIsDisplayed()
        compose.onNodeWithText("Bozza privata").assertDoesNotExist()
        assertTrue(model.state.value.warehouseData.isEmpty())
    }

    @Test fun successfulSaveWithNotificationWarningIsClearlyDifferentFromFailedCreation() {
        val (repo, model) = start()
        compose.runOnIdle {
            repo.warehouseResult = buildJsonObject {
                put("message", "Ordine salvato."); put("warning", "Invio notifiche non completato.")
            }
            model.runWarehouse("orders-save", buildJsonObject {}) {}
        }
        compose.onNodeWithText("Operazione completata con avvisi").assertIsDisplayed()
        compose.onNodeWithText("Ordine salvato.\n\nInvio notifiche non completato.").assertIsDisplayed()
        compose.onNodeWithText("Operazione non riuscita").assertDoesNotExist()
        compose.onNodeWithText("Ho capito").performClick()
        assertNull(model.state.value.error)
        assertEquals("Ordine salvato.", model.state.value.notice)
    }

    @Test fun failedReloadDoesNotTellUserToRepeatAnAlreadyCommittedSave() {
        val (repo, model) = start()
        compose.runOnIdle {
            repo.warehouseResult = buildJsonObject { put("message", "Ordine salvato.") }
            model.runWarehouse("orders-save", buildJsonObject {}) {
                repo.warehouseFailure = java.io.IOException("offline")
            }
        }
        compose.onNodeWithText("Operazione completata con avvisi").assertIsDisplayed()
        compose.onNodeWithText("Ordine salvato.\n\n${model.state.value.error}").assertIsDisplayed()
        assertTrue(model.state.value.warehouseMutationSucceeded)
        assertTrue(model.state.value.error.orEmpty().contains("Connessione"))
    }
}
