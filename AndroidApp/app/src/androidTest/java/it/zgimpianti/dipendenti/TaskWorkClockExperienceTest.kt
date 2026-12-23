package it.zgimpianti.dipendenti

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Surface
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.doubleClick
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import it.zgimpianti.dipendenti.data.EmployeeTask
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class TaskWorkClockExperienceTest {
    @get:Rule val compose = createComposeRule()
    private val taskId = "11111111-1111-4111-8111-111111111111"
    private val task = EmployeeTask(
        taskId, "Lavorazione simulata", "", "", "", "", "", "", emptyList(),
        "in_corso", "media", null, null, "08:00", "17:00", emptyList(), 35, "", ""
    )
    private val serverNow = "2026-12-11T10:00:00Z"
    private val paused = WorkState(
        listOf(WorkSession(
            "22222222-2222-4222-8222-222222222222", taskId, "2026-12-11T08:00:00Z",
            pauses = listOf(
                WorkPause("2026-12-11T08:30:00Z", "2026-12-11T08:45:00Z"),
                WorkPause("2026-12-11T09:00:00Z")
            )
        )), taskId, serverNow
    )

    private class Store : WorkPendingStore {
        private val saved = AtomicReference<WorkPending?>()
        override fun read(): WorkPending? = saved.get()
        override fun write(pending: WorkPending) { saved.set(pending) }
        override fun clear() { saved.set(null) }
    }

    private fun show(clock: WorkClock) {
        compose.setContent {
            EmployeeTheme {
                Surface {
                    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                        TaskWorkClockPanel("employee-simulated", task, clockOverride = clock)
                    }
                }
            }
        }
        waitFor("In pausa")
    }

    private fun waitFor(text: String) {
        compose.waitUntil(timeoutMillis = 5_000) {
            compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty()
        }
    }

    @Test fun restoredPauseShowsOnlyResumeAndFinishWithNonFinalTime() {
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String) = paused
            override suspend fun action(pending: WorkPending) { error("No action expected") }
        }
        show(WorkClock(Store(), api))
        compose.onNodeWithText("In pausa").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Tempo netto sessioni concluse: 00:00:00").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Totale con sessione aperta (non definitivo): 00:45:00").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Riprendi lavorazione").performScrollTo().assertIsEnabled()
        compose.onNodeWithText("Termina lavorazione").performScrollTo().assertIsEnabled()
        compose.onNodeWithText("Inizia lavorazione").assertDoesNotExist()
        compose.onNodeWithText("Metti in pausa").assertDoesNotExist()
        compose.onNodeWithText("«Termina lavorazione» termina solo la tua sessione: non chiude né completa la lavorazione.")
            .performScrollTo().assertIsDisplayed()
    }

    @Test fun doubleTapSendsOnceAndExplicitUncertaintyRetriesSameRequest() {
        val store = Store()
        val calls = CopyOnWriteArrayList<WorkPending>()
        val releaseFailure = CompletableDeferred<Unit>()
        val resumed = AtomicBoolean(false)
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String): WorkState = if (!resumed.get()) paused else paused.copy(
                sessions = paused.sessions.map { session ->
                    session.copy(pauses = session.pauses.map { pause ->
                        if (pause.ended_at == null) pause.copy(ended_at = serverNow) else pause
                    })
                }
            )
            override suspend fun action(pending: WorkPending) {
                assertEquals(pending, store.read())
                calls.add(pending)
                if (calls.size == 1) {
                    releaseFailure.await()
                    throw IOException("Errore di rete simulato")
                }
                resumed.set(true)
            }
        }
        try {
            show(WorkClock(store, api))
            compose.onNodeWithText("Riprendi lavorazione").performScrollTo().performTouchInput { doubleClick() }
            compose.waitUntil(timeoutMillis = 5_000) { calls.size == 1 }
            compose.onNodeWithText("Riprendi lavorazione").assertIsNotEnabled()
            compose.onNodeWithText("Termina lavorazione").assertIsNotEnabled()
            assertEquals(1, calls.size)
            releaseFailure.complete(Unit)
            waitFor("Riprova timbratura")
            compose.onNodeWithText(
                "Timbratura non disponibile o esito non confermato. Nessuna conferma locale: aggiorna o riprova."
            ).performScrollTo().assertIsDisplayed()
            assertEquals(calls.single(), store.read())
            compose.onNodeWithText("Riprendi lavorazione").assertDoesNotExist()
            compose.onNodeWithText("Riprova timbratura").performScrollTo().performClick()
            waitFor("Metti in pausa")
            compose.onNodeWithText("Metti in pausa").performScrollTo().assertIsEnabled()
            compose.onNodeWithText("Riprova timbratura").assertDoesNotExist()
            assertEquals(2, calls.size)
            assertEquals(calls[0], calls[1])
            assertNull(store.read())
        } finally {
            releaseFailure.complete(Unit)
        }
    }

    @Test fun definitiveRejectionShowsReasonAndRequiresRefreshBeforeNewActions() {
        val store = Store()
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String) = paused
            override suspend fun action(pending: WorkPending) {
                throw WorkActionRejected("Lavorazione non assegnata.")
            }
        }
        show(WorkClock(store, api))
        compose.onNodeWithText("Riprendi lavorazione").performScrollTo().performClick()
        waitFor("Timbratura non disponibile")
        compose.onNodeWithText(
            "Timbratura rifiutata dal server: Lavorazione non assegnata. " +
                "Azione non eseguita; richiesta rimossa dal diario. Aggiorna lo stato prima di proseguire."
        ).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Timbratura non disponibile").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithText("Riprendi lavorazione").assertDoesNotExist()
        compose.onNodeWithText("Riprova timbratura").assertDoesNotExist()
        assertNull(store.read())
        compose.onNodeWithText("Aggiorna stato dal server").performScrollTo().performClick()
        waitFor("In pausa")
        compose.onNodeWithText("Riprendi lavorazione").performScrollTo().assertIsEnabled()
    }
}
