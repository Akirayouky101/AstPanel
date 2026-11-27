package it.zgimpianti.dipendenti

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Surface
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.dp
import it.zgimpianti.dipendenti.data.EmployeeProfile
import it.zgimpianti.dipendenti.data.InternalAttachment
import it.zgimpianti.dipendenti.data.InternalDraft
import it.zgimpianti.dipendenti.data.InternalMessage
import it.zgimpianti.dipendenti.data.InternalThread
import org.junit.Rule
import org.junit.Test

class InternalCommunicationsExperienceTest {
    @get:Rule val compose = createComposeRule()
    private val owner = EmployeeProfile("owner", "Diego", "Test", "test@example.invalid", "", "", 60, "Titolare", false)
    private val thread = InternalThread("thread", "Materiale per cantiere", "Diego Test", "2026-10-25T20:00:00Z", 1)

    private fun content(role: String = "Titolare") {
        compose.setContent {
            EmployeeTheme {
                Surface {
                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp)) {
                        InternalCommunicationsScreen(
                            owner.copy(role = role),
                            threadLoader = { listOf(thread) },
                            messageLoader = { listOf(InternalMessage("message", "office", "Ufficio Test",
                                "Ricevuto, prepariamo il materiale.", "2026-10-25T20:00:00Z",
                                listOf(InternalAttachment("private/path/file.pdf", "Documento.pdf")))) },
                            markRead = { _, _ -> }
                        )
                    }
                }
            }
        }
    }

    @Test fun ownerComposerRequiresTextAndConfirmsDiscard() {
        content()
        compose.onNodeWithText("Nuova comunicazione").performClick()
        compose.onNodeWithText("Invia all'ufficio").performScrollTo().assertIsNotEnabled()
        compose.onNode(hasSetTextAction() and hasText("Oggetto")).performScrollTo().performTextInput("Nuovo cantiere")
        compose.onNode(hasSetTextAction() and hasText("Messaggio")).performScrollTo().performTextInput("Preparare i documenti")
        compose.onNodeWithText("Invia all'ufficio").performScrollTo().assertIsEnabled()
        compose.onNodeWithText("Conversazioni").performScrollTo().performClick()
        compose.onNodeWithText("Lasciare il messaggio?").assertIsDisplayed()
        compose.onNodeWithText("Continua a scrivere").performClick()
        compose.onNodeWithText("Preparare i documenti").performScrollTo().assertIsDisplayed()
    }

    @Test fun officeReadsMessagesAndAttachments() {
        content("Segreteria")
        compose.onNodeWithText("Nuova comunicazione").assertIsDisplayed()
        compose.waitUntil(5000) { compose.onAllNodes(androidx.compose.ui.test.hasText("Materiale per cantiere")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Materiale per cantiere").performClick()
        compose.waitUntil(5000) { compose.onAllNodes(androidx.compose.ui.test.hasText("Ricevuto, prepariamo il materiale.")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Ricevuto, prepariamo il materiale.").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Allegato: Documento.pdf").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Invia all'ufficio").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithText("Salva bozza").performScrollTo().assertIsDisplayed()
    }

    @Test fun ownerCanOpenSavedDraftAndContinueEditing() {
        val draftThread = thread.copy(isDraft = true, hasDraft = true)
        compose.setContent {
            EmployeeTheme {
                Surface {
                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp)) {
                        InternalCommunicationsScreen(
                            owner,
                            threadLoader = { listOf(draftThread) },
                            messageLoader = { emptyList() },
                            markRead = { _, _ -> },
                            draftLoader = { InternalDraft("draft-id", "Oggetto salvato", "Testo da correggere", emptyList(), true) }
                        )
                    }
                }
            }
        }

        compose.onNodeWithText("Bozza").assertIsDisplayed()
        compose.onNodeWithText("Materiale per cantiere").performClick()
        compose.waitUntil(5000) { compose.onAllNodes(hasText("Testo da correggere")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(hasSetTextAction() and hasText("Oggetto salvato")).assertIsDisplayed()
        compose.onNodeWithText("Salva bozza").performScrollTo().assertIsEnabled()
        compose.onNodeWithText("Invia all'ufficio").performScrollTo().assertIsEnabled()
    }

    @Test fun officeCanStartAConversationAndSaveItsDraft() {
        content("Segreteria")
        compose.onNodeWithText("Nuova comunicazione").performClick()
        compose.onNode(hasSetTextAction() and hasText("Oggetto")).performScrollTo().performTextInput("Richiesta ufficio")
        compose.onNode(hasSetTextAction() and hasText("Messaggio")).performScrollTo().performTextInput("Da inviare al titolare")
        compose.onNodeWithText("Salva bozza").performScrollTo().assertIsEnabled()
        compose.onNodeWithText("Invia all'ufficio").performScrollTo().assertIsEnabled()
    }
}
