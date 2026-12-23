package it.zgimpianti.dipendenti

import android.content.SharedPreferences
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.buildJsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.lang.reflect.Proxy

class AttendanceAcceptanceRecoveryTest {
    private val proposal = AttendanceProposal(
        "proposal", null, "2026-11-18", "pending", 1, "alignment_day", "", "",
        "", buildJsonObject {}, null, null
    )

    private fun preferences(): SharedPreferences {
        val entries = mutableMapOf<String, Boolean>()
        lateinit var editor: SharedPreferences.Editor
        editor = Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences.Editor::class.java)) { _, method, args ->
            when (method.name) {
                "putBoolean" -> { entries[args!![0] as String] = args[1] as Boolean; editor }
                "remove" -> { entries.remove(args!![0] as String); editor }
                "commit" -> true
                else -> error("Unexpected editor method: ${method.name}")
            }
        } as SharedPreferences.Editor
        return Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, method, args ->
            when (method.name) {
                "contains" -> entries.containsKey(args!![0] as String)
                "edit" -> editor
                else -> error("Unexpected preferences method: ${method.name}")
            }
        } as SharedPreferences
    }

    @Test fun lostResponseWithAcceptedStateShowsConfirmationAndRefreshes() = runBlocking {
        var sends = 0
        val state = AttendanceProposalsState(
            "employee", preferences(),
            loadOne = { _, _ -> proposal.copy(status = "accepted", revision = 2) },
            send = { _, _ -> sends++; throw IOException("timeout https://internal.example") },
            loadPending = { emptyList() }, loadEvents = { emptyList() }
        )
        state.accept(proposal, null)
        assertEquals(1, sends)
        assertEquals(1, state.attendanceVersion)
        assertTrue(state.confirmation!!.contains("accettata"))
    }

    @Test fun pendingReadOccursBeforeAnotherSubmissionAndHidesTechnicalAddress() = runBlocking {
        var sends = 0
        var reads = 0
        val prefs = preferences()
        val state = AttendanceProposalsState(
            "employee", prefs,
            loadOne = { _, _ -> reads++; proposal },
            send = { _, _ -> sends++; throw IOException("timeout https://internal.example") },
            loadPending = { listOf(proposal) }, loadEvents = { emptyList() }
        )
        val error = runCatching { state.accept(proposal, null) }.exceptionOrNull()
        assertEquals(1, sends)
        assertEquals(1, reads)
        assertTrue(error!!.message!!.contains("ancora in sospeso"))
        assertFalse(error.message!!.contains("https://"))
        assertFalse(prefs.contains("employee:proposal:all"))
    }

    @Test fun failedVerificationPersistsAcrossStateRecreationAndBlocksResend() = runBlocking {
        var sends = 0
        val prefs = preferences()
        val first = AttendanceProposalsState(
            "employee", prefs,
            loadOne = { _, _ -> throw IOException("offline") },
            send = { _, _ -> sends++; throw IOException("timeout") },
            loadPending = { emptyList() }, loadEvents = { emptyList() }
        )
        val error = runCatching { first.accept(proposal, null) }.exceptionOrNull()
        assertTrue(error!!.message!!.contains("verificare"))
        assertTrue(prefs.contains("employee:proposal:all"))

        val reopened = AttendanceProposalsState(
            "employee", prefs,
            loadOne = { _, _ -> proposal.copy(status = "accepted", revision = 2) },
            send = { _, _ -> sends++ },
            loadPending = { emptyList() }, loadEvents = { emptyList() }
        )
        reopened.accept(proposal, null)
        assertEquals(1, sends)
        assertFalse(prefs.contains("employee:proposal:all"))
        assertEquals(1, reopened.attendanceVersion)
    }

    @Test fun pendingAfterUncertainResponseIsReadWithoutSendingAgain() = runBlocking {
        var sends = 0
        val prefs = preferences()
        val first = AttendanceProposalsState(
            "employee", prefs,
            loadOne = { _, _ -> throw IOException("offline") },
            send = { _, _ -> sends++; throw IOException("timeout") },
            loadPending = { listOf(proposal) }, loadEvents = { emptyList() }
        )
        runCatching { first.accept(proposal, null) }
        val reopened = AttendanceProposalsState(
            "employee", prefs,
            loadOne = { _, _ -> proposal },
            send = { _, _ -> sends++ },
            loadPending = { listOf(proposal) }, loadEvents = { emptyList() }
        )
        val result = runCatching { reopened.accept(proposal, null) }.exceptionOrNull()
        assertTrue(result!!.message!!.contains("ancora in sospeso"))
        assertEquals(1, sends)
        assertFalse(prefs.contains("employee:proposal:all"))
    }
}
