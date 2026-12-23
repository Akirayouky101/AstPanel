package it.zgimpianti.dipendenti

import android.graphics.Bitmap
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Density
import androidx.test.platform.app.InstrumentationRegistry
import it.zgimpianti.dipendenti.data.AttendanceEntry
import it.zgimpianti.dipendenti.data.CalendarAbsence
import it.zgimpianti.dipendenti.data.EmployeeProfile
import it.zgimpianti.dipendenti.data.EmployeeTask
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.time.LocalDate
import java.time.LocalDateTime

class EmployeeExperienceTest {
    @get:Rule val compose = createComposeRule()
    private val employee = EmployeeProfile("test-only", "Marco", "Rossi", "marco@example.invalid", "", "", 60, "Dipendente", false)
    private val entry = AttendanceEntry("test-only", LocalDate.now().toString(), "normale", "approved", "08:00", "", "", "", 0, 0.0)
    private val task = EmployeeTask("task-only", "Manutenzione impianto", "Controllare i sensori e la centrale.", "Scuola primaria", "Via Roma 12", "Torino", "Marco Rossi", "Squadra 1", emptyList(), "in_corso", "alta", LocalDate.now().toString(), null, "08:30", "12:00", listOf(LocalDate.now().toString()), 35, "", "")

    @Test fun christmasThemeKeepsTreeAccessibleAndSemanticColorsDistinct() {
        compose.setContent {
            EmployeeTheme {
                ChristmasTreeMark(Modifier.size(82.dp, 106.dp))
            }
        }
        compose.onNodeWithContentDescription("Albero di Natale con luci calde").assertIsDisplayed()
        assertEquals(Color(0xFF17613B), EmployeeColors.Primary)
        assertEquals(Color(0xFFB32635), EmployeeColors.Accent)
        assertEquals(Color(0xFFD4A83F), EmployeeColors.Detail)
        assertEquals(Color(0xFFB32635), EmployeeColors.Error)
    }

    @Test fun proposalHistoryShowsReadableSchedulesAndShiftChanges() {
        val proposal = decodeAttendanceProposal(Json.parseToJsonElement("""{
            "id":"proposal","attendance_id":null,"day":"2026-11-18","status":"accepted",
            "revision":2,"kind":"alignment_day","reason":"Allineamento",
            "before_values":[{"ora_ingresso":"07:30"}],"after_values":[{"ora_ingresso":"08:00"}]
        }""").jsonObject)
        val events = Json.parseToJsonElement("""[{
            "action":"accepted","created_at":"2026-12-03T16:03:12Z",
            "detail":{"shift_index":1,"before":[{"data":"2026-11-18","ora_ingresso":"08:00:00"}],
                "after":[{"data":"2026-11-18","ora_ingresso":"09:00:00"},{"missing":true,"data":"2026-11-19"}],
                "history":[{"campo_modificato":"ora_uscita","valore_vecchio":"17:00:00",
                    "valore_nuovo":"18:00:00","motivo":"Correzione"}]}
        }]""").jsonArray.map { it.jsonObject }
        compose.setContent {
            EmployeeTheme {
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                    AttendanceProposalCards(proposal, events, false, { _, _ -> }, { _, _ -> }, {})
                }
            }
        }
        compose.onNodeWithText("Mostra cronologia").performScrollTo().performClick()
        compose.onNodeWithText("03/12/2026 alle 17:03").performScrollTo().assertIsDisplayed()
        compose.onAllNodesWithText("Turno 2").assertCountEquals(2)
        compose.onNodeWithText("Nessuna timbratura · 19/11/2026").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Uscita: 17:00 → 18:00").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Motivo: Correzione").performScrollTo().assertIsDisplayed()
    }

    @Test fun pendingDialogShowsDailySnapshotsAndActionsForTheWholeDay() {
        val proposal = decodeAttendanceProposal(Json.parseToJsonElement("""{
            "id":"proposal","attendance_id":null,"day":"2026-11-18","status":"pending",
            "revision":1,"kind":"alignment_day","reason":"Cambio pausa","source_name":"Mario",
            "before_values":[{"data":"2026-11-18","ora_ingresso":"08:00","pausa_inizio":"12:00"}],
            "after_values":[{"data":"2026-11-18","ora_ingresso":"09:00","pausa_inizio":"13:00"},
                {"data":"2026-11-18","ora_ingresso":"15:00"}]
        }""").jsonObject)
        var accepted: Pair<String, Int?>? = null
        var rejected: Pair<String, Int?>? = null
        compose.setContent {
            EmployeeTheme {
                AttendancePendingDialog(listOf(proposal), emptyList(), false, null, {}, {},
                    onAccept = { item, index -> accepted = item.id to index },
                    onReject = { item, index -> rejected = item.id to index },
                    onAcknowledge = {}, onRetry = {})
            }
        }
        compose.onNodeWithText("La risposta riguarda tutti i turni della giornata.").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Orario precedente").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("12:00").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Nuovo orario proposto").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("13:00").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Turno 2").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Accetta").performScrollTo().assertHeightIsAtLeast(48.dp).performClick()
        compose.onNodeWithText("Rifiuta con motivo").performScrollTo().assertHeightIsAtLeast(48.dp).performClick()
        compose.runOnIdle {
            assertEquals("proposal" to null, accepted)
            assertEquals("proposal" to null, rejected)
        }
    }

    @Test fun pendingDialogUsesOnlyUndecidedMonthlyShiftForActions() {
        val proposal = decodeAttendanceProposal(Json.parseToJsonElement("""{
            "id":"month","attendance_id":null,"day":"2026-11-01","status":"pending",
            "revision":2,"kind":"alignment_month","reason":"Allineamento","source_name":"Mario",
            "before_values":[{"ora_ingresso":"08:00"},{"ora_ingresso":"10:00"}],
            "after_values":[{"ora_ingresso":"08:30"},{"ora_ingresso":"10:30"}],
            "alignment_payload":{"operations":[{"after":{"ora_ingresso":"08:30"}},{"after":{"ora_ingresso":"10:30"}}],
                "shift_decisions":{"0":{"status":"accepted"}}}
        }""").jsonObject)
        var selected: Int? = null
        compose.setContent {
            EmployeeTheme {
                AttendancePendingDialog(listOf(proposal), emptyList(), false, null, {}, {},
                    onAccept = { _, index -> selected = index }, onReject = { _, _ -> },
                    onAcknowledge = {}, onRetry = {})
            }
        }
        compose.onNodeWithText("Se sono previsti turni nuovi del campione, deve prima accettarli.").assertDoesNotExist()
        compose.onNodeWithText("Approvata").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("10:30").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Accetta").performScrollTo().performClick()
        compose.runOnIdle { assertEquals(1, selected) }
    }

    @Test fun pendingDialogShowsProgressAndKeepsStaleProposalErrorBesideAcceptance() {
        val proposal = decodeAttendanceProposal(Json.parseToJsonElement("""{
            "id":"proposal","attendance_id":null,"day":"2026-11-18","status":"pending",
            "revision":1,"kind":"alignment_day","reason":"Allineamento",
            "before_values":[{"ora_ingresso":"08:00"}],"after_values":[{"ora_ingresso":"09:00"}]
        }""").jsonObject)
        compose.setContent {
            EmployeeTheme {
                AttendancePendingDialog(
                    listOf(proposal), emptyList(), true, null, {}, {},
                    onAccept = { _, _ -> }, onReject = { _, _ -> },
                    onAcknowledge = {}, onRetry = {},
                    savingProposalId = "proposal"
                )
            }
        }
        compose.onNodeWithText("Conferma in corso…").assertIsDisplayed()

        compose.setContent {
            EmployeeTheme {
                AttendancePendingDialog(
                    listOf(proposal), emptyList(), false,
                    "Questa proposta è superata perché la timbratura è stata aggiornata. Chiedi all'ufficio una nuova proposta.",
                    {}, {}, onAccept = { _, _ -> }, onReject = { _, _ -> },
                    onAcknowledge = {}, onRetry = {}, failedProposalId = "proposal"
                )
            }
        }
        compose.onNodeWithText(
            "Questa proposta è superata perché la timbratura è stata aggiornata. Chiedi all'ufficio una nuova proposta."
        ).performScrollTo().assertIsDisplayed()
    }

    @Test fun staleAttendanceProposalErrorExplainsHowToGetAnUpdatedProposal() {
        assertEquals(
            "Questa proposta è superata perché la timbratura è stata aggiornata. Chiedi all'ufficio una nuova proposta.",
            attendanceProposalAcceptanceMessage("40001: La timbratura è cambiata: chiedi all’ufficio una nuova proposta.")
        )
        assertEquals(
            "Approvazione non riuscita: Connessione non disponibile",
            attendanceProposalAcceptanceMessage("Connessione non disponibile")
        )
    }

    @Test fun rejectionRequiresAMotiveBeforeSubmitting() {
        val proposal = decodeAttendanceProposal(Json.parseToJsonElement("""{
            "id":"proposal","attendance_id":null,"day":"2026-11-18","status":"pending",
            "revision":1,"kind":"alignment_day","reason":"Allineamento",
            "before_values":[{"ora_ingresso":"08:00"}],"after_values":[{"ora_ingresso":"09:00"}]
        }""").jsonObject)
        var saved = false
        compose.setContent {
            EmployeeTheme {
                AttendanceCorrectionDialog(null, proposal, kotlinx.serialization.json.buildJsonObject {},
                    onDismiss = {}, onSaved = { saved = true })
            }
        }
        compose.onNodeWithText("Invia rifiuto").performClick()
        compose.onNodeWithText("Inserisci il motivo del rifiuto.").assertIsDisplayed()
        compose.runOnIdle { assertTrue(!saved) }
    }

    private fun content(block: @Composable () -> Unit) {
        compose.setContent {
            EmployeeTheme {
                Surface(color = EmployeeColors.Canvas) {
                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp)) { block() }
                }
            }
        }
    }

    private fun clock(record: AttendanceEntry? = null, saving: Boolean = false, available: Boolean = true, onPrimary: () -> Unit = {}, onBreak: () -> Unit = {}) {
        content {
            AttendanceClockPanel(record, false, saving, available, LocalDateTime.now(), 60, onPrimary, onBreak)
        }
    }

    @Composable
    private fun employeeHome() {
        EmployeeHome(
            employee, listOf(task), false, null, {}, {}, 0, {}, null, {},
            clockContent = { AttendanceClockPanel(null, false, false, true, LocalDateTime.now(), 60, {}, {}) },
            verificationAccessLoader = { false }
        )
    }

    @Test fun profileLogoutRequiresConfirmationAndCanBeCancelled() {
        var signOuts = 0
        compose.setContent { EmployeeTheme {
            EmployeeHome(
                employee, listOf(task), false, null, {}, {}, 0, {}, null, { signOuts++ },
                clockContent = {}, verificationAccessLoader = { false }
            )
        } }
        compose.onNodeWithContentDescription("Il mio profilo").performClick()
        compose.onNodeWithText("Esci dall'account").performScrollTo().assertHeightIsAtLeast(48.dp).performClick()
        compose.onNodeWithText("Uscire dall'account?").assertIsDisplayed()
        compose.runOnIdle { assertEquals(0, signOuts) }
        compose.onNodeWithText("Resta qui").performClick()
        compose.onNodeWithText("Il tuo profilo").assertIsDisplayed()
        compose.runOnIdle { assertEquals(0, signOuts) }
        compose.onNodeWithText("Esci dall'account").performClick()
        compose.onNodeWithText("Esci").performClick()
        compose.runOnIdle { assertEquals(1, signOuts) }
    }

    @Test fun updatedProfilePhotoRemainsWhenReopeningProfileAndUpdatesHeader() {
        val profile = mutableStateOf(employee)
        compose.setContent {
            EmployeeTheme {
                EmployeeHome(
                    profile.value, emptyList(), false, null, {}, {}, 0, {}, null, {},
                    clockContent = {}, verificationAccessLoader = { false },
                    onPhotoChanged = { profile.value = profile.value.copy(photoUrl = it) }
                )
            }
        }
        compose.onNodeWithContentDescription("Il mio profilo").performClick()
        compose.onNodeWithContentDescription("Foto profilo").assertDoesNotExist()
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        compose.runOnIdle {
            profile.value = employee.copy(photoUrl = "android.resource://${context.packageName}/${R.drawable.zg_official_logo_transparent}")
        }
        compose.onNodeWithContentDescription("Foto profilo").assertExists()
        val avatar = compose.onNodeWithContentDescription("Il mio profilo").fetchSemanticsNode().boundsInRoot
        assertEquals("L'avatar deve essere quadrato per il ritaglio circolare", avatar.width, avatar.height, 1f)
        compose.onNodeWithContentDescription("Indietro").performClick()
        compose.onNodeWithContentDescription("Il mio profilo").performClick()
        compose.onNodeWithContentDescription("Foto profilo").assertExists()
    }

    private fun screenshot(name: String, dialog: Boolean = false) {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        File(context.filesDir, "$name.png").outputStream().use {
            (if (dialog) compose.onNode(isDialog()) else compose.onRoot()).captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    private fun assertLogoCentered() {
        val logo = compose.onNodeWithContentDescription("ZG Impianti S.R.L.").fetchSemanticsNode().boundsInRoot
        val screen = compose.onRoot().fetchSemanticsNode().boundsInRoot
        assertEquals("Il logo deve essere centrato rispetto allo schermo", screen.center.x, logo.center.x, 1f)
    }

    @Test fun loginShowsOfficialLogoAndRemembersEmailWithoutSavingPassword() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val preferences = context.getSharedPreferences(LOGIN_PREFERENCES_NAME, android.content.Context.MODE_PRIVATE)
        preferences.edit().clear().putString(LOGIN_EMAIL_KEY, "marco@example.invalid").commit()
        compose.setContent {
            EmployeeTheme {
                LoginScreen(null) { _, _, onResult -> onResult(null) }
            }
        }

        compose.onNodeWithContentDescription("ZG Impianti S.R.L.").assertIsDisplayed()
        compose.onNodeWithText("marco@example.invalid").assertIsDisplayed()
        compose.onNodeWithText("Password").performTextInput("temporanea-non-salvare")
        compose.onNodeWithText("Accedi").performClick()

        compose.runOnIdle {
            assertEquals("marco@example.invalid", preferences.getString(LOGIN_EMAIL_KEY, null))
            assertTrue(preferences.all.keys.none { it.contains("password", ignoreCase = true) })
        }
        preferences.edit().clear().commit()
    }

    @Test fun loginFailureShowsFriendlyCredentialsDialogInsteadOfTechnicalError() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val preferences = context.getSharedPreferences(LOGIN_PREFERENCES_NAME, android.content.Context.MODE_PRIVATE)
        preferences.edit().clear().commit()
        compose.setContent {
            EmployeeTheme {
                LoginScreen(null) { _, _, onResult -> onResult("Credenziali errate") }
            }
        }

        compose.onNodeWithText("Email aziendale").performTextInput("marco@example.invalid")
        compose.onNodeWithText("Password").performTextInput("wrong-password")
        compose.onNodeWithText("Accedi").performClick()

        compose.onNodeWithText("Credenziali errate").assertIsDisplayed()
        compose.onNodeWithText("Controlla email e password e riprova.").assertIsDisplayed()
        compose.onNodeWithText("Invalid login credentials").assertDoesNotExist()
        compose.onNodeWithText("Ho capito").performClick()
        compose.onNodeWithText("Credenziali errate").assertDoesNotExist()
        preferences.edit().clear().commit()
    }

    @Test fun entryIsOneLargeButton() {
        var clicks = 0
        clock(onPrimary = { clicks++ })
        compose.onNodeWithText("Timbra ingresso").assertIsDisplayed().assertHeightIsAtLeast(48.dp).performClick()
        compose.runOnIdle { assertEquals(1, clicks) }
        compose.onNodeWithText("Inizia pausa").assertDoesNotExist()
    }

    @Test fun workingShiftUsesExitForBreaks() {
        clock(entry)
        compose.onNodeWithText("Inizia pausa").assertDoesNotExist()
        compose.onNodeWithText("Timbra uscita").assertIsDisplayed()
        screenshot("shift-working")
    }

    @Test fun openBreakOnlyOffersResume() {
        clock(entry.copy(breakStart = "12:00"))
        compose.onNodeWithText("Termina pausa").assertIsDisplayed()
        compose.onNodeWithText("Timbra uscita").assertDoesNotExist()
        compose.onNodeWithText("Inizia pausa").assertDoesNotExist()
    }

    @Test fun completedShiftAllowsANewEntry() {
        clock(entry.copy(checkOut = "17:00", workedHours = 8.0))
        compose.onNodeWithText("Turno concluso").assertIsDisplayed()
        compose.onNodeWithText("Timbra ingresso").assertIsDisplayed()
        compose.onNodeWithText("Timbra uscita").assertDoesNotExist()
    }

    @Test fun savingPreventsDuplicateTaps() {
        clock(saving = true)
        compose.onNodeWithText("Registrazione...").assertIsNotEnabled()
    }

    @Test fun failedLoadNeverOffersFalseEntry() {
        clock(available = false)
        compose.onNodeWithText("Turno non disponibile").assertIsDisplayed()
        compose.onNodeWithText("Timbra ingresso").assertDoesNotExist()
    }

    @Test fun activeCalendarAbsenceReplacesAttendanceActions() {
        content {
            AttendanceClockPanel(
                entry = null,
                loading = false,
                saving = false,
                available = true,
                now = LocalDateTime.now(),
                lunchMinutes = 60,
                onPrimary = {},
                onBreak = {},
                absence = CalendarAbsence("Mutua", "2026-11-08")
            )
        }
        compose.onNodeWithText("Mutua").assertIsDisplayed()
        compose.onNodeWithText("Non devi timbrare durante questo periodo.").assertIsDisplayed()
        compose.onNodeWithText("Valida fino al 8 nov 2026").assertIsDisplayed()
        compose.onNodeWithText("Timbra ingresso").assertDoesNotExist()
        compose.onNodeWithText("Timbra uscita").assertDoesNotExist()
        compose.onNodeWithText("Inizio pausa").assertDoesNotExist()
    }

    @Test fun homeOpensTheSelectedTaskWithoutAnIntermediateList() {
        var selectedId: String? = null
        content {
            TodayScreen(employee, listOf(task), false, null, {}, { selectedId = it.id }, {}) {
                AttendanceClockPanel(null, false, false, true, LocalDateTime.now(), 60, {}, {})
            }
        }
        screenshot("home-redesign")
        compose.onNodeWithText("Manutenzione impianto").performScrollTo().performClick()
        compose.runOnIdle { assertEquals(task.id, selectedId) }
    }

    @Test fun homeServicesRemainReachable() {
        var destination = ""
        content { TodayScreen(employee, emptyList(), false, null, { destination = it }, {}, {}) {} }
        compose.onNodeWithText("Richieste").performScrollTo().performClick()
        compose.runOnIdle { assertEquals("REQUESTS", destination) }
        compose.onNodeWithText("Mezzi").performScrollTo().performClick()
        compose.runOnIdle { assertEquals("VEHICLES", destination) }
        compose.onNodeWithText("Consegne").performScrollTo().performClick()
        compose.runOnIdle { assertEquals("DELIVERY", destination) }
    }

    @Test fun calendarOpensTheSelectedTask() {
        var selectedId: String? = null
        content { CalendarScreen(listOf(task), onOpenTask = { selectedId = it.id }) }
        screenshot("calendar-redesign")
        compose.onNodeWithText(task.title).performScrollTo().performClick()
        compose.runOnIdle { assertEquals(task.id, selectedId) }
    }

    @Test fun calendarMonthChangeAlsoChangesSelectedDay() {
        content { CalendarScreen(emptyList(), onOpenTask = {}) }
        compose.onNodeWithContentDescription("Mese successivo").performClick()
        val nextDate = LocalDate.now().withDayOfMonth(1).plusMonths(1)
        val label = nextDate.format(java.time.format.DateTimeFormatter.ofPattern("EEEE d MMMM", java.util.Locale.ITALIAN)).replaceFirstChar { it.titlecase(java.util.Locale.ITALIAN) }
        compose.onNodeWithText(label).performScrollTo().assertIsDisplayed()
    }

    @Test fun taskUpdateSavesNotesWithoutAdministrativeControls() {
        var savedNotes = ""
        content {
            TaskUpdateDialog(task, false, null, {}, {}) { notes, _, _ ->
                savedNotes = notes
            }
        }
        screenshot("task-redesign", dialog = true)
        compose.onNodeWithText("Note lavorazione").assertIsDisplayed()
        compose.onNodeWithText("Componenti utilizzati").assertDoesNotExist()
        compose.onNodeWithText("Completato").assertDoesNotExist()
        compose.onNodeWithText("Revisione").assertDoesNotExist()
        compose.onNodeWithText("35%").assertIsDisplayed()
        compose.onNodeWithText("Cosa hai fatto?").performTextInput("Controllo sensori")
        compose.onNodeWithText("Salva").performClick()
        compose.runOnIdle {
            assertEquals("Controllo sensori", savedNotes)
        }
    }

    @Test fun taskDetailsAndComponentsRemainReachable() {
        var componentsOpened = false
        content { TaskUpdateDialog(task, false, null, {}, { componentsOpened = true }) { _, _, _ -> } }
        compose.onNodeWithText("Cliente, componenti e orari").performClick()
        compose.onNodeWithText("Gestisci componenti").performScrollTo().performClick()
        compose.runOnIdle { assertEquals(true, componentsOpened) }
    }

    @Test fun failedTaskSaveIsVisibleInsideDialog() {
        content { TaskUpdateDialog(task, false, "Connessione assente", {}, {}) { _, _, _ -> } }
        compose.onNodeWithText("Connessione assente").performScrollTo().assertIsDisplayed()
    }

    @Test fun shellShowsAllFourDestinationsAndDirectTaskOpening() {
        compose.setContent { EmployeeTheme { employeeHome() } }
        compose.onNodeWithContentDescription("ZG Impianti S.R.L.").assertIsDisplayed()
        assertLogoCentered()
        listOf("Oggi", "Lavori", "Avvisi", "Servizi").forEach { compose.onNodeWithText(it).assertIsDisplayed() }
        screenshot("home-shell-redesign")
        compose.onNodeWithText(task.title).performScrollTo().performClick()
        compose.onNodeWithText("Note lavorazione").performScrollTo().assertIsDisplayed()
    }

    @Test fun nestedNavigationReturnsThroughProfileAndCalendar() {
        compose.setContent { EmployeeTheme { employeeHome() } }
        compose.onNodeWithText("Servizi").performClick()
        compose.onNodeWithText("Calendario").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Il mio profilo").performClick()
        compose.onNodeWithText("Il tuo profilo").assertIsDisplayed()
        assertLogoCentered()
        compose.onNodeWithContentDescription("Indietro").performClick()
        compose.onNodeWithText("Scegli un giorno e apri il lavoro.").assertIsDisplayed()
        compose.onNodeWithContentDescription("Indietro").performClick()
        compose.onNodeWithText("Gli strumenti che ti servono, in un solo posto.").assertIsDisplayed()
    }

    @Test fun taskSearchFindsClientsAndShowsEmptyResults() {
        compose.setContent { EmployeeTheme { employeeHome() } }
        compose.onNodeWithText("Lavori").performClick()
        compose.onNodeWithText("Cerca lavoro o cliente").performTextInput("Scuola")
        compose.onNodeWithText(task.title).assertIsDisplayed()
        compose.onNodeWithContentDescription("Cancella ricerca").performClick()
        compose.onNodeWithText("Cerca lavoro o cliente").performTextInput("nessun-cliente")
        compose.onNodeWithText("Nessun lavoro in questa vista. Prova un altro filtro o una ricerca diversa.").assertIsDisplayed()
    }

    @Test fun largeTaskListKeepsSearchFilterAndScrollAfterOpeningAndClosingDetail() {
        val tasks = (1..120).map { index ->
            task.copy(
                id = "task-$index",
                title = "Lavoro $index",
                clientName = "Cliente $index",
                startDate = LocalDate.now().plusDays(1).toString(),
                calendarDates = listOf(LocalDate.now().plusDays(1).toString())
            )
        }
        compose.setContent {
            EmployeeTheme {
                EmployeeHome(
                    employee, tasks, false, null, {}, {}, 0, {}, null, {},
                    clockContent = {}, verificationAccessLoader = { false }
                )
            }
        }
        compose.onNodeWithText("Lavori").performClick()
        compose.onAllNodesWithText("In corso")[0].performClick().assertIsSelected()
        compose.onNodeWithText("Cerca lavoro o cliente").performTextInput("Cliente")
        repeat(5) { compose.onNodeWithTag("task-list").performTouchInput { swipeUp() } }
        compose.onNodeWithTag("task-list").performScrollToIndex(119)
        compose.onNodeWithText("Lavoro 120").assertIsDisplayed().performClick()
        compose.onNodeWithText("Dettaglio lavorazione").assertIsDisplayed()
        compose.onNodeWithContentDescription("Chiudi").performClick()
        compose.onAllNodesWithText("In corso")[0].assertIsSelected()
        compose.onNodeWithText("Cliente").assertIsDisplayed()
        compose.onNodeWithText("Lavoro 120").assertIsDisplayed()
    }

    @Test fun navigationSurvivesActivityStateRestoration() {
        val restoration = StateRestorationTester(compose)
        restoration.setContent { EmployeeTheme { employeeHome() } }
        compose.onNodeWithText("Servizi").performClick()
        compose.onNodeWithText("Calendario").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Il mio profilo").performClick()
        restoration.emulateSavedInstanceStateRestore()
        compose.onNodeWithText("Il tuo profilo").assertIsDisplayed()
        compose.onNodeWithContentDescription("Indietro").performClick()
        compose.onNodeWithText("Scegli un giorno e apri il lavoro.").assertIsDisplayed()
    }

    @Test fun homeRemainsUsableOnNarrowScreenWithLargeText() {
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density * 1.25f, 1.5f)) {
                EmployeeTheme { employeeHome() }
            }
        }
        compose.onNodeWithContentDescription("ZG Impianti S.R.L.").assertIsDisplayed()
        compose.onNodeWithContentDescription("Il mio profilo").assertIsDisplayed()
        assertLogoCentered()
        compose.onNodeWithText("Timbra ingresso").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        compose.onNodeWithText("Lavori").assertIsDisplayed().performClick()
        compose.onNodeWithText(task.title).performScrollTo().performClick()
        compose.onNodeWithText("Cosa hai fatto?").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Completato").assertDoesNotExist()
        compose.onNodeWithText("Salva").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
        screenshot("task-large-text", dialog = true)
    }

    @Test fun taskSavingDisablesSaveAndClose() {
        content { TaskUpdateDialog(task, true, null, {}, {}) { _, _, _ -> } }
        compose.onNodeWithContentDescription("Chiudi").assertIsNotEnabled()
        compose.onNodeWithText("Annulla").assertIsNotEnabled()
    }

    @Test fun taskStatusAndProgressRemainReadOnly() {
        content { TaskUpdateDialog(task, false, null, {}, {}) { _, _, _ -> } }
        compose.onNodeWithText("Stato: in corso").assertIsDisplayed()
        compose.onNodeWithText("35%").assertIsDisplayed()
        compose.onNodeWithText("Stato e avanzamento sono gestiti solo dall'amministrazione.").assertIsDisplayed()
        compose.onNodeWithText("Da fare").assertDoesNotExist()
        compose.onNodeWithText("Revisione").assertDoesNotExist()
        screenshot("task-redesign", dialog = true)
    }

    @Test fun launcherUsesOfficialAdaptiveIconForBothShapes() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val application = context.packageManager.getApplicationInfo(context.packageName, 0)
        assertTrue(application.icon in setOf(R.mipmap.ic_launcher, R.mipmap.ic_launcher_round))
        assertTrue(context.packageManager.getApplicationIcon(application) is android.graphics.drawable.AdaptiveIconDrawable)
        assertTrue(context.getDrawable(R.mipmap.ic_launcher_round) is android.graphics.drawable.AdaptiveIconDrawable)
        val icon = requireNotNull(context.getDrawable(R.mipmap.ic_launcher_round))
        val bitmap = Bitmap.createBitmap(192, 192, Bitmap.Config.ARGB_8888)
        icon.setBounds(0, 0, 192, 192)
        icon.draw(android.graphics.Canvas(bitmap))
        File(context.filesDir, "launcher-official.png").outputStream().use {
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        bitmap.recycle()
    }

    @Test fun clockOutConfirmationHasLargeSeparateActions() {
        var confirms = 0
        var dismissals = 0
        content { ClockOutConfirmationDialog(LocalDateTime.of(2026, 10, 25, 17, 30), { confirms++ }, { dismissals++ }) }
        compose.onNodeWithText("17:30").assertIsDisplayed()
        val confirm = compose.onNodeWithText("Conferma uscita")
        val dismiss = compose.onNodeWithText("Continuo a lavorare")
        confirm.assertIsDisplayed().assertHeightIsAtLeast(56.dp)
        dismiss.assertIsDisplayed().assertHeightIsAtLeast(52.dp)
        val top = confirm.fetchSemanticsNode().boundsInRoot
        val bottom = dismiss.fetchSemanticsNode().boundsInRoot
        assertEquals(top.width, bottom.width, 1f)
        assertTrue(bottom.top - top.bottom >= with(compose.density) { 10.dp.toPx() } - 1f)
        screenshot("clock-out-confirmation", dialog = true)
        dismiss.performClick()
        compose.runOnIdle { assertEquals(0, confirms); assertEquals(1, dismissals) }
        confirm.performClick()
        compose.runOnIdle { assertEquals(1, confirms) }
    }

    @Test fun clockOutConfirmationSupportsNarrowScreenAndLargeText() {
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density * 1.25f, 1.5f)) {
                EmployeeTheme { ClockOutConfirmationDialog(LocalDateTime.of(2026, 10, 25, 17, 30), {}, {}) }
            }
        }
        compose.onNodeWithText("Conferma uscita").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(56.dp)
        compose.onNodeWithText("Continuo a lavorare").performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(52.dp)
    }
}
