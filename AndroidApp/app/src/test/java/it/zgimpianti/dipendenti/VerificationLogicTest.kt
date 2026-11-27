package it.zgimpianti.dipendenti

import it.zgimpianti.dipendenti.data.VerificationGroup
import it.zgimpianti.dipendenti.data.VerificationRow
import it.zgimpianti.dipendenti.data.VerificationSheet
import it.zgimpianti.dipendenti.data.VerificationArchive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.*
import org.junit.Test

class VerificationLogicTest {
    @Test fun completionRequiresEverySheetAndOnlyValidResultsAcrossDescendants() {
        val groups = listOf(VerificationGroup("are", "ARE", null, ""), VerificationGroup("child", "Quadri", "are", ""))
        val complete = VerificationSheet("s", "Test", "", null, "child", listOf(
            VerificationRow().with("esito", "NON OK"), VerificationRow().with("esito", "OK"),
            VerificationRow().with("tipo", "divisore")))
        val archive = VerificationArchive(listOf(complete), groups)
        assertTrue(archive.groupComplete("are"))
        assertFalse(archive.copy(sheets = emptyList()).groupComplete("are"))
        assertFalse(archive.copy(sheets = listOf(complete.copy(rows = listOf(VerificationRow())))).groupComplete("are"))
        assertFalse(archive.copy(sheets = listOf(complete, complete.copy(id = "pending", rows = emptyList()))).groupComplete("are"))
        assertFalse(complete.copy(rows = listOf(VerificationRow().with("esito", "FORSE"))).isComplete())
        assertFalse(complete.copy(rows = listOf(VerificationRow().with("tipo", "divisore"))).isComplete())
    }

    @Test fun editingPreservesUnknownWebRowFields() {
        val row = VerificationRow(buildJsonObject { put("ubicazione", "A"); put("future_web_field", "preserve") })
        val edited = row.with("ubicazione", "B")
        assertEquals("preserve", edited.text("future_web_field"))
        assertEquals("A", row.text("ubicazione"))
        assertEquals("B", edited.text("ubicazione"))
    }

    @Test fun draftsRoundTripAllFieldsAndDividers() {
        val sheet = VerificationSheet("id", "Scuola", "Q1", null, "group", listOf(
            VerificationRow().with("esito", "NON OK").with("npoli", "4"),
            VerificationRow().with("tipo", "divisore").with("testo", "PIANO 1")
        ), "2026-01-01T12:00:00Z")
        assertEquals(sheet, verificationDraft(sheet.draftJson()))
        assertTrue(verificationDraft(sheet.draftJson()).rows[1].divider)
    }

    @Test fun descendantsExcludeUnrelatedGroupsAndTerminateOnLegacyCycle() {
        val groups = listOf(
            VerificationGroup("a", "Root", "c", ""), VerificationGroup("b", "Child", "a", ""),
            VerificationGroup("c", "Grandchild", "b", ""), VerificationGroup("other", "Other", null, "")
        )
        assertEquals(setOf("a", "b", "c"), verificationGroupDescendants("a", groups))
    }
}
