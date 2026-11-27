package it.zgimpianti.dipendenti

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class RequestPushTargetTest {
    private val employeeId = "22222222-2222-4222-8222-222222222222"
    private val requestId = "11111111-1111-4111-8111-111111111111"
    private val message = mapOf(
        "type" to "request_response", "employee_id" to employeeId, "request_id" to requestId
    )

    @Test fun responseMessageSelectsRequestOwnerAndRequest() {
        assertEquals(RequestPushTarget(employeeId, requestId), requestPushTarget(message))
    }

    @Test fun unsupportedOrMalformedMessagesCannotOpenAnAccount() {
        assertNull(requestPushTarget(message + ("type" to "other")))
        assertNull(requestPushTarget(message - "employee_id"))
        assertNull(requestPushTarget(message + ("request_id" to "not-a-uuid")))
        assertNull(requestPushTarget(message + ("employee_id" to "1-1-1-1-1")))
    }

    @Test fun unifiedMessagesPreserveDestinationAndClockStage() {
        for (type in listOf("task", "communication", "approval")) {
            val target = requestPushTarget(mapOf("type" to type, "employee_id" to employeeId, "entity_id" to requestId))
            assertEquals(type, target?.type)
            assertEquals(employeeId, target?.employeeId)
        }
        val clock = mapOf("type" to "clock_reminder", "employee_id" to employeeId, "entity_id" to employeeId,
            "stage" to "entry", "day" to "2026-10-26")
        assertEquals("entry", requestPushTarget(clock)?.stage)
        assertNull(requestPushTarget(clock + ("stage" to "invalid")))
        assertNull(requestPushTarget(clock - "day"))
    }

    @Test fun internalConversationPushPreservesThreadAndRoleAccess() {
        val target = requestPushTarget(mapOf("type" to "communication", "employee_id" to employeeId,
            "entity_id" to requestId, "reason" to "internal_thread"))
        assertEquals("internal_thread", target?.reason)
        assertEquals(requestId, target?.requestId)
        for (role in listOf("Titolare", "Segreteria", "Tecnico")) {
            org.junit.Assert.assertTrue(canUseInternalCommunications(role))
        }
        org.junit.Assert.assertFalse(canUseInternalCommunications("Dipendente"))
    }
}
