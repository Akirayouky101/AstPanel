package it.zgimpianti.amministratori

import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.lifecycle.viewmodel.initializer
import org.junit.Rule
import org.junit.Test

class AdminDirectoryExperienceTest {
    @get:Rule val compose = createComposeRule()

    private fun start(): Pair<UiRepository, AdminViewModel> {
        val repo = UiRepository()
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
        return repo to model
    }

    @Test
    fun clientsCreateEditSearchAndDelete() {
        start()
        compose.onNodeWithText("Clienti").performScrollTo().performClick()
        compose.onNodeWithText("Cliente esempio").performClick()
        compose.onNodeWithText("Denominazione / ragione sociale *").assertIsDisplayed()
        compose.onNodeWithContentDescription("Chiudi").performClick()
        compose.onNodeWithText("Nuovo cliente").performClick()
        compose.onNodeWithText("Denominazione / ragione sociale *").performTextInput("Nuovo cliente nativo")
        compose.onNodeWithText("Telefono", substring = false).performScrollTo().performTextInput("12345")
        compose.onNodeWithText("Salva cliente").performScrollTo().performClick()
        compose.onNodeWithText("Anagrafica salvata.").assertIsDisplayed()
        compose.onNodeWithText("Cerca nome, contatti o codice").performTextInput("Nuovo")
        compose.onNodeWithText("Cliente esempio").assertDoesNotExist()
        compose.onNodeWithText("Nuovo cliente nativo").performScrollTo().performClick()
        compose.onNodeWithText("Note", substring = false, useUnmergedTree = true).assertExists()
        compose.onNodeWithText("Elimina cliente").performScrollTo().performClick()
        compose.onNodeWithText("Elimina", substring = false).performClick()
        compose.onNodeWithText("Nuovo cliente nativo").assertDoesNotExist()
    }

    @Test
    fun suppliersAllContactsProductsAndRevocation() {
        val (repo, model) = start()
        compose.onNodeWithText("Fornitori").performScrollTo().performClick()
        compose.onNodeWithText("Fornitore esempio").performClick()
        compose.onNodeWithText("Email referente (ordini)").performScrollTo().performTextInput("ordini@example.test")
        compose.onNodeWithText("Email ufficio amministrativo").performScrollTo().performTextInput("ufficio@example.test")
        compose.onNodeWithText("Salva fornitore").performScrollTo().performClick()
        compose.onNodeWithText("Fornitore esempio").performScrollTo().performClick()
        compose.onNodeWithText("ordini@example.test").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Prodotti associati").performScrollTo().performClick()
        compose.onNodeWithText("Cavo elettrico").assertIsDisplayed()
        compose.onNodeWithText("Codice: CAV-01").assertIsDisplayed()
        compose.onNodeWithText("Fornitore principale").assertIsDisplayed()
        compose.runOnIdle { repo.revoked = true; model.refreshAccess() }
        compose.onNodeWithText("Abilitazione richiesta").assertIsDisplayed()
        compose.onNodeWithText("Cavo elettrico").assertDoesNotExist()
    }
}
