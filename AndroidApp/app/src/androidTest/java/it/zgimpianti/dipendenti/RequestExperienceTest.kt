package it.zgimpianti.dipendenti

import android.graphics.Bitmap
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import it.zgimpianti.dipendenti.data.EmployeeRequest
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import java.io.File

class RequestExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun requestResponseAndDatesRemainReadableWithLargeText() {
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density * 1.25f, 1.5f)) {
                EmployeeTheme {
                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp)) {
                        RequestCard(EmployeeRequest(
                            "test", "ferie", "Ferie estive", "Due settimane di ferie",
                            "approvata", "2026-10-26", "2026-11-08", "Le ferie sono state confermate."
                        ))
                    }
                }
            }
        }
        compose.onNodeWithText("Ferie estive").assertIsDisplayed()
        compose.onNodeWithText("Approvata").assertIsDisplayed()
        compose.onNodeWithText("Dal 26 ott 2026").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Al 8 nov 2026").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Risposta dell'ufficio").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Le ferie sono state confermate.").performScrollTo().assertIsDisplayed()
    }

    @Test fun pendingRequestDoesNotPretendToHaveAnOfficeResponse() {
        compose.setContent {
            EmployeeTheme {
                RequestCard(EmployeeRequest("test", "materiali", "Cavi", "Cavi elettrici", "pendente", null, null, ""))
            }
        }
        compose.onNodeWithText("In attesa di risposta").assertIsDisplayed()
        compose.onNodeWithText("Risposta dell'ufficio").assertDoesNotExist()
        compose.onNodeWithText("Periodo richiesto").assertDoesNotExist()
    }

    @Test fun everyTypeIsReachableAndSubmissionKeepsThePayload() {
        var payload: List<String>? = null
        compose.setContent {
            EmployeeTheme {
                NewRequestDialog(false, null, {}) { type, title, description, start, end ->
                    payload = listOf(type, title, description, start, end)
                }
            }
        }
        compose.onNodeWithText("Invia richiesta").assertIsNotEnabled()
        listOf("Ferie", "Permessi", "Materiali", "Veicoli", "Straordinari").forEach {
            compose.onNodeWithText(it).performScrollTo().assertIsDisplayed().performClick().assertIsSelected()
        }
        compose.onNodeWithText("Titolo").performScrollTo().performTextInput("  Ore aggiuntive  ")
        compose.onNodeWithText("Descrizione").performScrollTo().performTextInput("  Intervento urgente  ")
        compose.onNodeWithText("Invia richiesta").assertHeightIsAtLeast(52.dp).performClick()
        compose.runOnIdle {
            assertEquals(listOf("straordinari", "Ore aggiuntive", "Intervento urgente", "", ""), payload)
        }
    }

    @Test fun savingDisablesCloseCancelAndForm() {
        compose.setContent { EmployeeTheme { NewRequestDialog(true, null, {}, { _, _, _, _, _ -> }) } }
        compose.onNodeWithText("Invio in corso...").assertIsNotEnabled()
        compose.onNodeWithText("Annulla").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Chiudi richiesta").assertIsNotEnabled()
        compose.onNodeWithText("Ferie").assertIsNotEnabled()
        compose.onNodeWithText("Titolo").performScrollTo().assertIsNotEnabled()
    }

    @Test fun draftSurvivesRestorationAndFailureIsVisible() {
        val restoration = StateRestorationTester(compose)
        restoration.setContent {
            EmployeeTheme { NewRequestDialog(false, "Invio non riuscito. Riprova.", {}, { _, _, _, _, _ -> }) }
        }
        compose.onNodeWithText("Materiali").performScrollTo().performClick()
        compose.onNodeWithText("Titolo").performScrollTo().performTextInput("Cavi")
        compose.onNodeWithText("Descrizione").performScrollTo().performTextInput("Servono cavi per il cantiere")
        restoration.emulateSavedInstanceStateRestore()
        compose.onNodeWithText("Materiali").performScrollTo().assertIsSelected()
        compose.onNodeWithText("Cavi").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Invio non riuscito. Riprova.").performScrollTo().assertIsDisplayed()
    }

    @Test fun narrowScreenWithLargeTextKeepsActionsAndFieldsReachable() {
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density * 1.25f, 1.5f)) {
                EmployeeTheme { NewRequestDialog(false, null, {}, { _, _, _, _, _ -> }) }
            }
        }
        compose.onNodeWithText("Veicoli").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Straordinari").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Scegli data fine").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Invia richiesta").assertIsDisplayed().assertHeightIsAtLeast(52.dp)
        compose.onNodeWithText("Annulla").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
    }

    @Test fun requestFormPreview() {
        compose.setContent { EmployeeTheme { NewRequestDialog(false, null, {}, { _, _, _, _, _ -> }) } }
        compose.onNodeWithText("Nuova richiesta").assertIsDisplayed()
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        File(context.filesDir, "request-redesign.png").outputStream().use {
            compose.onNode(isDialog()).captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }
}
