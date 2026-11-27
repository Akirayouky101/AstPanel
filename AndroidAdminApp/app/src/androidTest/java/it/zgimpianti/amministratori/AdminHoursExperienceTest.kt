package it.zgimpianti.amministratori

import androidx.compose.material3.Surface
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Rule
import org.junit.Test

class AdminHoursExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun sharingRequiresConfirmationAndUsesAppliedPeriodAndFilters() {
        val data = Json.parseToJsonElement("""{"users":[],"records":[],"daily":[],"pending":[]}""").jsonObject
        var sent: List<String>? = null
        compose.setContent {
            AdminTheme { Surface {
                AdminHoursScreen(data, "2026-12-01", "2026-12-31", false, { _, _ -> },
                    { _, _, _, _ -> }, { _, _ -> }, { _, _ -> }, { _, _ -> },
                    share = { start, end, search, type, status -> sent = listOf(start, end, search, type, status) })
            } }
        }
        compose.onNodeWithText("Condividi resoconto CSV").performScrollTo().performClick()
        compose.onNodeWithText("Annulla").performClick()
        compose.runOnIdle { assert(sent == null) }
        compose.onNodeWithText("Condividi resoconto CSV").performScrollTo().performClick()
        compose.onNodeWithText("Scegli app").performClick()
        compose.runOnIdle { assert(sent == listOf("2026-12-01", "2026-12-31", "", "", "")) }
    }

    @Test fun pendingShiftOutsidePeriodCanBeRejectedWithReason() {
        val data = Json.parseToJsonElement("""{"users":[{"id":"u","nome":"Anna","cognome":"Rossi"}],
            "records":[],"daily":[],"pending":[{"id":"r","user_id":"u","data":"2026-10-01",
            "tipo":"normale","stato":"pending","updated_at":"2026-10-01T10:00:00Z"}]}""").jsonObject
        var savedDecision = ""
        var savedReason = ""
        compose.setContent {
            AdminTheme { Surface {
                AdminHoursScreen(data, "2026-12-01", "2026-12-31", false, { _, _ -> },
                    { _: JsonObject, decision: String, reason: String, done: () -> Unit ->
                        savedDecision = decision; savedReason = reason; done()
                    }, { _, _ -> }, { _, _ -> }, { _, _ -> })
            } }
        }
        compose.onNodeWithText("Anna Rossi").performScrollTo().performClick()
        compose.onNodeWithText("Rifiuta").performClick()
        compose.onNodeWithText("Motivo (facoltativo)").performTextInput("Verificare")
        compose.onNodeWithText("Rifiuta").performClick()
        compose.runOnIdle {
            assert(savedDecision == "rejected")
            assert(savedReason == "Verificare")
        }
    }

    @Test fun manualShiftRequiresReasonAndSubmitsEnteredTimes() {
        val data = Json.parseToJsonElement("""{"users":[{"id":"u","nome":"Anna","cognome":"Rossi"}],
            "records":[],"daily":[],"pending":[]}""").jsonObject
        var saved: JsonObject? = null
        compose.setContent {
            AdminTheme { Surface {
                AdminHoursScreen(data, "2026-12-01", "2026-12-31", false, { _, _ -> },
                    { _, _, _, _ -> }, { fields, done -> saved = fields; done() }, { _, _ -> }, { _, _ -> })
            } }
        }
        compose.onNodeWithText("Nuova timbratura").performClick()
        compose.onNodeWithText("Anna Rossi").performClick()
        compose.onNodeWithText("Ingresso (HH:MM)").performScrollTo().performTextInput("22:00")
        compose.onNodeWithText("Uscita (HH:MM, facoltativa)").performScrollTo().performTextInput("06:00")
        compose.onNodeWithText("Salva").performClick()
        compose.onNodeWithText("Inserire il motivo dell'inserimento.").assertExists()
        compose.onNodeWithText("Motivo inserimento").performScrollTo().performTextInput("Recupero")
        compose.onNodeWithText("Salva").performClick()
        compose.runOnIdle {
            assert(saved?.get("ora_ingresso")?.toString() == "\"22:00\"")
            assert(saved?.get("ora_uscita")?.toString() == "\"06:00\"")
        }
    }

    @Test fun deletingRequiresConfirmation() {
        val data = Json.parseToJsonElement("""{"users":[{"id":"u","nome":"Anna","cognome":"Rossi"}],
            "records":[{"id":"r","user_id":"u","data":"2026-12-01","tipo":"normale","stato":"approved"}],
            "daily":[],"pending":[]}""").jsonObject
        var deleted = false
        compose.setContent {
            AdminTheme { Surface {
                AdminHoursScreen(data, "2026-12-01", "2026-12-31", false, { _, _ -> },
                    { _, _, _, _ -> }, { _, _ -> }, { _, _ -> }, { _, done -> deleted = true; done() })
            } }
        }
        compose.onNodeWithText("Anna Rossi").performScrollTo().performClick()
        compose.onNodeWithText("Elimina timbratura").performClick()
        compose.onNodeWithText("Annulla").performClick()
        compose.runOnIdle { assert(!deleted) }
        compose.onNodeWithText("Elimina timbratura").performClick()
        compose.onNodeWithText("Elimina definitivamente").performClick()
        compose.runOnIdle { assert(deleted) }
    }

    @Test fun editRequiresReasonAndCanRemovePause() {
        val data = Json.parseToJsonElement("""{"users":[{"id":"u","nome":"Anna","cognome":"Rossi"}],
            "records":[{"id":"r","user_id":"u","data":"2026-12-01","data_uscita":"2026-12-01",
            "ora_ingresso":"08:00:00","ora_uscita":"17:00:00","tipo":"normale","stato":"approved"}],
            "daily":[],"pending":[]}""").jsonObject
        var saved: JsonObject? = null
        compose.setContent {
            AdminTheme { Surface {
                AdminHoursScreen(data, "2026-12-01", "2026-12-31", false, { _, _ -> },
                    { _, _, _, _ -> }, { _, _ -> }, { _, _ -> }, { _, _ -> },
                    edit = { fields, done -> saved = fields; done() })
            } }
        }
        compose.onNodeWithText("Anna Rossi").performScrollTo().performClick()
        compose.onNodeWithText("Modifica timbratura").performClick()
        compose.onNodeWithText("Salva").performClick()
        compose.onNodeWithText("Inserire il motivo della modifica.").assertExists()
        compose.onNodeWithText("Rimuovi pausa").performScrollTo().performClick()
        compose.onNodeWithText("Motivo modifica").performScrollTo().performTextInput("Correzione")
        compose.onNodeWithText("Salva").performClick()
        compose.runOnIdle { assert(saved?.get("remove_break")?.toString() == "true") }
    }
}
