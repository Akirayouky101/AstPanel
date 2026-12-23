package it.zgimpianti.dipendenti

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.jsonObject
import it.zgimpianti.dipendenti.data.employeeTaskDetailsPayload
import it.zgimpianti.dipendenti.data.employeeTaskSignaturePayload
import it.zgimpianti.dipendenti.data.definitiveWorkRejection
import it.zgimpianti.dipendenti.data.validateWorkReceipt
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class TaskWorkClockTest {
    @Test fun employeeDetailsAndSignatureNeverSendAdministrativeFields() {
        val details = employeeTaskDetailsPayload("Intervento eseguito", "08:30", "")
        assertEquals(setOf("note_progresso", "ora_inizio", "ora_fine", "updated_at"), details.keys)
        assertEquals("Intervento eseguito", details["note_progresso"]?.jsonPrimitive?.content)
        assertEquals("08:30", details["ora_inizio"]?.jsonPrimitive?.content)
        assertEquals(JsonNull, details["ora_fine"])
        val signature = employeeTaskSignaturePayload("data:image/png;base64,test")
        assertEquals(setOf("firma_cliente", "firma_timestamp"), signature.keys)
        assertEquals("data:image/png;base64,test", signature["firma_cliente"]?.jsonPrimitive?.content)
    }

    private val task = "11111111-1111-4111-8111-111111111111"
    private val other = "22222222-2222-4222-8222-222222222222"
    private val serverNow = "2026-12-11T10:00:00Z"
    private val empty = WorkState(emptyList(), null, serverNow)
    private fun time(value: String) = "2026-12-11T${value}Z"
    private fun session(end: String? = null, pauses: List<WorkPause> = emptyList()) =
        WorkSession("s", task, time("08:00:00"), end?.let(::time), pauses)

    @Test fun missingOrMalformedServerTimeCannotRestoreAnActionableState() {
        assertThrows(kotlinx.serialization.SerializationException::class.java) {
            Json.decodeFromString<WorkState>("""{"sessions":[],"open_task_id":null}""")
        }
        assertThrows(java.time.format.DateTimeParseException::class.java) {
            empty.copy(server_now = "invalid").validate(task)
        }
        val restored = Json.decodeFromString<WorkState>(
            """{"sessions":[],"open_task_id":null,"server_now":"2026-12-11T11:00:00+01:00"}"""
        ).validate(task)
        assertEquals(Instant.parse(serverNow), Instant.parse(restored.server_now))
    }

    @Test fun liveTimeSubtractsAllPausesAndFreezesWhilePaused() {
        val work = WorkState(listOf(session(pauses = listOf(
            WorkPause(time("08:30:00"), time("08:45:00")),
            WorkPause(time("09:00:00"))
        ))), task, serverNow).validate(task)
        assertEquals(2700L, work.netSeconds(Instant.parse(time("10:00:00"))))
        assertEquals(2700L, work.netSeconds(Instant.parse(time("11:00:00"))))
        assertEquals(0L, work.concludedSeconds())
        assertEquals(listOf("resume", "finish"), work.actions(task, false))
    }

    @Test fun closedAndCrossMidnightSessionsAreAddedWithoutDoubleSubtractingOverlaps() {
        val first = session("10:00:00", listOf(
            WorkPause(time("08:30:00"), time("09:30:00")),
            WorkPause(time("09:00:00"), time("09:45:00"))
        ))
        val second = WorkSession("s2", task, "2026-12-11T23:30:00Z", "2026-12-12T00:30:00Z", emptyList())
        val work = WorkState(listOf(first, second), null, serverNow).validate(task)
        assertEquals(6300L, work.netSeconds(Instant.parse("2026-12-13T00:00:00Z")))
        assertEquals(emptyList<String>(), work.actions(task, true))
        assertEquals(listOf("start"), work.actions(task, false))
    }

    @Test fun anotherOpenTaskBlocksStartButClosedTaskStillAllowsFinishingExistingSession() {
        assertEquals(emptyList<String>(), WorkState(emptyList(), other, serverNow).validate(task).actions(task, false))
        assertEquals(listOf("pause", "finish"), WorkState(listOf(session()), task, serverNow).validate(task).actions(task, true))
        assertThrows(IllegalArgumentException::class.java) { WorkState(listOf(session()), null, serverNow).validate(task) }
    }

    private class Store : WorkPendingStore {
        var saved: WorkPending? = null
        var failWrite = false
        var failClear = false
        override fun read() = saved
        override fun write(pending: WorkPending) { check(!failWrite); saved = pending }
        override fun clear() { check(!failClear); saved = null }
    }

    @Test fun onlyExactDatabaseRejectionsWithMatchingStatusAreDefinitive() {
        assertEquals("Lavorazione non assegnata.", definitiveWorkRejection("42501", "Lavorazione non assegnata.", 403))
        assertEquals("La sessione è già in pausa.", definitiveWorkRejection("22023", "La sessione è già in pausa.", 400))
        assertEquals("È già aperta una sessione su una lavorazione.",
            definitiveWorkRejection("23505", "È già aperta una sessione su una lavorazione.", 409))
        assertNull(definitiveWorkRejection("42501", "Lavorazione non assegnata.", 503))
        assertNull(definitiveWorkRejection(null, "Lavorazione non assegnata.", 403))
        assertNull(definitiveWorkRejection("PGRST301", "Lavorazione non assegnata.", 403))
        assertNull(definitiveWorkRejection("42501", "permission denied", 403))
        assertNull(definitiveWorkRejection("22023", "Identificativo già utilizzato per un’altra azione.", 400))
    }

    @Test fun definitiveFirstRejectionClearsPendingAndRequiresNoStateRead() = runBlocking {
        val store = Store()
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String): WorkState = error("state must not imply rollback")
            override suspend fun action(pending: WorkPending) { throw WorkActionRejected("Lavorazione non assegnata.") }
        }
        try {
            WorkClock(store, api).act(task, "start")
            fail()
        } catch (e: WorkActionRejected) {
            assertEquals("Lavorazione non assegnata.", e.reason)
        }
        assertNull(store.saved)
    }

    @Test fun rejectionAfterLostResponseAndRestartCannotEraseEarlierUncertainty() = runBlocking {
        val store = Store()
        var calls = 0
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String) = empty
            override suspend fun action(pending: WorkPending) {
                calls++
                if (calls == 1) error("response lost after possible commit")
                throw WorkActionRejected("Lavorazione non assegnata.")
            }
        }
        try { WorkClock(store, api).act(task, "start"); fail() } catch (_: IllegalStateException) {}
        val original = store.saved!!
        try {
            WorkClock(store, api).act(task, "", retry = true)
            fail()
        } catch (e: WorkActionUnconfirmed) {
            assertTrue(e.message!!.contains("tentativo precedente resta non confermato"))
        }
        assertEquals(original, store.saved)
        assertEquals(2, calls)
    }

    @Test fun verifiedReceiptResolvesPendingEvenWhenRevokedAssignmentBlocksState() = runBlocking {
        val store = Store()
        val original = WorkPending(other, task, "start")
        store.saved = original
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String): WorkState {
                assertNull(store.saved)
                throw WorkActionRejected("Lavorazione non assegnata.")
            }
            override suspend fun action(pending: WorkPending) { assertEquals(original, pending) }
        }
        try {
            WorkClock(store, api).act(task, "", retry = true)
            fail()
        } catch (_: WorkActionConfirmedStateUnavailable) {}
        assertNull(store.saved)
    }

    @Test fun lostResponseAndRestartReuseExactlyTheSamePersistedRequest() = runBlocking {
        val store = Store()
        val sent = mutableListOf<WorkPending>()
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String) = empty
            override suspend fun action(pending: WorkPending) {
                assertEquals(pending, store.saved)
                sent += pending
                if (sent.size == 1) error("response lost")
            }
        }
        try { WorkClock(store, api).act(task, "start"); fail() } catch (_: IllegalStateException) {}
        val original = store.saved!!
        assertNotNull(original.requestId)
        val restored = Json.decodeFromString<WorkPending>(Json.encodeToString(original))
        assertEquals(original, restored)
        val restarted = WorkClock(store, api)
        try { restarted.act(other, "start"); fail() } catch (_: IllegalStateException) {}
        restarted.act(other, "", retry = true)
        assertEquals(listOf(original, original), sent)
        assertNull(store.saved)
    }

    @Test fun stateReadFailureAfterConfirmedActionDoesNotKeepJournalBlocked() = runBlocking {
        val store = Store()
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String): WorkState = error("offline")
            override suspend fun action(pending: WorkPending) {}
        }
        try { WorkClock(store, api).act(task, "pause"); fail() } catch (_: WorkActionConfirmedStateUnavailable) {}
        assertNull(store.saved)
    }

    @Test fun receiptMustMatchRequestAndContainValidSessionAndTimestamp() {
        val pending = WorkPending(other, task, "start")
        val receipt = Json.parseToJsonElement(
            """{"task_id":"$task","action":"start","session_id":"$other","at":"$serverNow"}"""
        ).jsonObject
        validateWorkReceipt(receipt, pending)
        listOf(
            receipt - "at",
            receipt - "session_id",
            receipt - "task_id",
            receipt - "action",
            receipt + ("session_id" to kotlinx.serialization.json.JsonPrimitive(task)),
            receipt + ("at" to kotlinx.serialization.json.JsonPrimitive("invalid"))
        ).forEach { invalid ->
            assertThrows(Exception::class.java) {
                validateWorkReceipt(kotlinx.serialization.json.JsonObject(invalid), pending)
            }
        }
    }

    @Test fun failedClearAfterReceiptKeepsJournalAndDoesNotReadState() = runBlocking {
        val store = Store().apply { failClear = true }
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String): WorkState = error("clear must succeed first")
            override suspend fun action(pending: WorkPending) {}
        }
        try { WorkClock(store, api).act(task, "start"); fail() } catch (_: IllegalStateException) {}
        assertNotNull(store.saved)
    }

    @Test fun malformedReceiptNeverClearsPending() = runBlocking {
        val store = Store()
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String): WorkState = error("must not refresh")
            override suspend fun action(pending: WorkPending) {
                validateWorkReceipt(kotlinx.serialization.json.JsonObject(emptyMap()), pending)
            }
        }
        try { WorkClock(store, api).act(task, "start"); fail() } catch (_: IllegalStateException) {}
        assertNotNull(store.saved)
    }

    @Test fun persistenceFailureNeverCallsBackend() = runBlocking {
        val store = Store().apply { failWrite = true }
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String) = empty
            override suspend fun action(pending: WorkPending) { fail("must persist before send") }
        }
        try { WorkClock(store, api).act(task, "start"); fail() } catch (_: IllegalStateException) {}
        assertNull(store.saved)
    }

    @Test fun retryAlsoRequiresDurableStorageBeforeSending() = runBlocking {
        val request = WorkPending(other, task, "pause")
        val store = Store().apply { saved = request; failWrite = true }
        var calls = 0
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String) = empty
            override suspend fun action(pending: WorkPending) { calls++ }
        }
        try { WorkClock(store, api).act(task, "", retry = true); fail() } catch (_: IllegalStateException) {}
        assertEquals(0, calls)
        assertEquals(request, store.saved)
    }

    @Test fun concurrentDoubleTapDoesNotSendTwice() = runBlocking {
        val store = Store()
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0
        val api = object : WorkClockApi {
            override suspend fun state(taskId: String) = empty
            override suspend fun action(pending: WorkPending) {
                calls++
                entered.complete(Unit)
                release.await()
            }
        }
        val clock = WorkClock(store, api)
        val first = async { clock.act(task, "start") }
        entered.await()
        try { clock.act(task, "start"); fail() } catch (_: IllegalStateException) {}
        release.complete(Unit)
        first.await()
        assertEquals(1, calls)
        assertNull(store.saved)
    }
}
