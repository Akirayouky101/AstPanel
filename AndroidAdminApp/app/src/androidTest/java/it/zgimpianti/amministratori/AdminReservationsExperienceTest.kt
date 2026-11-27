package it.zgimpianti.amministratori

import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.lifecycle.viewmodel.initializer
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.IOException

class AdminReservationsExperienceTest {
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
        scrollTo("Impegni").performClick()
        return repo to model
    }

    private fun openActiveGroup() {
        scrollTo("Kit: KIT-TEST").performClick()
        scrollTo("Libera impegno")
    }

    private fun scrollTo(text: String): SemanticsNodeInteraction {
        compose.onNode(hasScrollAction()).performScrollToNode(hasText(text, substring = false))
        return compose.onNodeWithText(text, substring = false)
    }

    @Test fun listStatisticsSearchTypeStateGroupsAndDetailsMatchWeb() {
        start()
        compose.onNodeWithText("Impegni attivi: 1").assertIsDisplayed()
        compose.onNodeWithText("Da preventivi: 0").assertIsDisplayed()
        compose.onNodeWithText("Da lavorazioni: 0").assertIsDisplayed()
        compose.onNodeWithText("Prodotti impegnati: 1").assertIsDisplayed()
        compose.onNodeWithText("Cavo elettrico").assertDoesNotExist()
        openActiveGroup()
        compose.onNodeWithText("Materiale da preparare").assertIsDisplayed()
        compose.onNodeWithText("2,5 m").assertIsDisplayed()
        scrollTo("Cerca prodotto o codice").performTextInput("CAV-01")
        scrollTo("Kit: KIT-TEST").assertIsDisplayed()
        scrollTo("Cerca prodotto o codice").performTextClearance()
        scrollTo("Tipo impegno: Tutti").performClick()
        compose.onNodeWithText("Lavorazioni", substring = false).performClick()
        scrollTo("Nessun impegno trovato.").assertIsDisplayed()
        scrollTo("Stato impegno: Attivi").performClick()
        compose.onNodeWithText("Completati", substring = false).performClick()
        scrollTo("Lavorazione: Cantiere esempio").performClick()
        scrollTo("Presa completata").assertIsDisplayed()
        compose.onNodeWithText("Libera impegno").assertDoesNotExist()
        scrollTo("Impegni attivi: 1").assertIsDisplayed()
    }

    @Test fun confirmationCancelBusyAndReleaseUpdateListAndStatistics() {
        val (repo, _) = start()
        openActiveGroup()
        compose.onNodeWithText("Libera impegno").performClick()
        compose.onNodeWithText("Liberare impegno?").assertIsDisplayed()
        compose.onNodeWithText("Annulla", substring = false).performClick()
        compose.runOnIdle { assertTrue(repo.releasedReservations.isEmpty()) }
        compose.onNodeWithText("Libera impegno").performClick()
        compose.runOnIdle { repo.releaseWait = CompletableDeferred() }
        compose.onNodeWithText("Libera", substring = false).performClick()
        compose.onNodeWithText("Libera", substring = false).assertIsNotEnabled()
        compose.onNodeWithText("Annulla", substring = false).assertIsNotEnabled()
        compose.runOnIdle { repo.releaseWait!!.complete(Unit) }
        compose.onNodeWithText("Liberare impegno?").assertDoesNotExist()
        compose.onNodeWithText("Impegno liberato.", substring = true).assertIsDisplayed()
        scrollTo("Impegni attivi: 0").assertIsDisplayed()
        scrollTo("Nessun impegno trovato.").assertIsDisplayed()
        scrollTo("Stato impegno: Attivi").performClick()
        compose.onNodeWithText("Annullati", substring = false).performClick()
        scrollTo("Cavo elettrico").assertIsDisplayed()
        compose.onNodeWithText("Libera impegno").assertDoesNotExist()
        compose.runOnIdle { assertEquals(listOf("reservation"), repo.releasedReservations) }
    }

    @Test fun releaseConflictStaysVisibleAndCanBeCanceledWithoutSuccess() {
        val (repo, _) = start()
        openActiveGroup()
        compose.onNodeWithText("Libera impegno").performClick()
        compose.runOnIdle { repo.releaseFailure = AdminApiException(409, null, "Impegno non piu attivo. Aggiorna l'elenco.") }
        compose.onNodeWithText("Libera", substring = false).performClick()
        compose.onNodeWithText("Liberare impegno?").assertIsDisplayed()
        compose.onAllNodesWithText("Impegno non piu attivo.", substring = true).filterToOne(hasAnyAncestor(isDialog())).assertIsDisplayed()
        compose.onNodeWithText("Annulla", substring = false).performClick()
        compose.runOnIdle { assertTrue(repo.releasedReservations.isEmpty()) }
        compose.onNodeWithText("Impegno liberato.", substring = true).assertDoesNotExist()
    }

    @Test fun refreshFailurePreservesDataAndRevocationRemovesEvenPendingConfirmation() {
        val (repo, model) = start()
        compose.runOnIdle { repo.reservationFailure = IOException("offline") }
        scrollTo("Aggiorna impegni").performClick()
        compose.onNodeWithText("Connessione non disponibile.", substring = true).assertIsDisplayed()
        openActiveGroup()
        compose.onNodeWithText("Libera impegno").performClick()
        compose.runOnIdle { repo.revoked = true; model.refreshAccess() }
        compose.onNodeWithText("Abilitazione richiesta").assertIsDisplayed()
        compose.onNodeWithText("Liberare impegno?").assertDoesNotExist()
        compose.onNodeWithText("Cavo elettrico").assertDoesNotExist()
        compose.runOnIdle { assertTrue(model.state.value.reservations.isEmpty()) }
    }
}
