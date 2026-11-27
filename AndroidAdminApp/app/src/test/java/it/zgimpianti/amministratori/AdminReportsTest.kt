package it.zgimpianti.amministratori

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class AdminReportsTest {
    @Test fun clientSelectionCopiesSnapshotWithoutOverwritingInterventionLocation() {
        val client = Json.parseToJsonElement("""{"id":"c1","ragione_sociale":"Alfa","indirizzo":"Via Roma","citta":"Roma"}""").jsonObject
        val empty = Json.parseToJsonElement("""{}""").jsonObject
        val filled = reportApplyClient(empty, client)
        assertEquals("c1", filled.text("cliente_id"))
        assertEquals("Alfa", filled.text("cliente_nome"))
        assertEquals("Via Roma, Roma", filled.text("luogo_intervento"))
        assertEquals("Altrove", reportApplyClient(filled.withText("luogo_intervento", "Altrove"), client).text("luogo_intervento"))
    }

    @Test fun reportsFilterByTextAndDocumentType() {
        val report = Json.parseToJsonElement("""{"numero":42,"cliente_nome":"Alfa",
          "oggetto":"Quadro","luogo_intervento":"Roma","tipo_documento":"dichiarazione_tecnica"}""").jsonObject
        assertEquals(listOf(report), filterReports(listOf(report), "roma", "dichiarazione_tecnica"))
        assertTrue(filterReports(listOf(report), "42", "relazione_lavorazione").isEmpty())
    }

    @Test fun printContentsPreserveMultilineInterventionAndSignatures() {
        val report = Json.parseToJsonElement("""{"tipo_documento":"dichiarazione_tecnica",
            "cliente_nome":"Alfa","data_intervento":"2026-11-25","intervento_eseguito":"Prima riga\nSeconda riga"}""").jsonObject
        val lines = reportPrintLines(report)
        assertTrue(lines.contains("Prima riga"))
        assertTrue(lines.contains("Seconda riga"))
        assertTrue(lines.any { it.contains("Dichiarazione tecnica") })
        assertTrue(lines.any { it.contains("Firma del tecnico") })
    }

    @Test fun savedReportSurvivesFailedRefresh() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(AdminUser("u", "A", "B", "a@example.test", ruolo = "tecnico", stato = "attivo"))
                .apply { authenticated = true }
            val report = buildJsonObject { put("id", "r1"); put("updated_at", "2026-01-01T10:00:00Z"); put("cliente_nome", "Alfa") }
            var failRefresh = false
            val repository = object : AdminRepository by fake {
                override suspend fun reports(action: String, fields: JsonObject): JsonObject {
                    if (action == "reports-load") {
                        if (failRefresh) throw IOException("offline")
                        return buildJsonObject { put("reports", JsonArray(listOf(report))); put("clients", JsonArray(emptyList())) }
                    }
                    assertEquals(report.text("updated_at"), fields.text("expected_updated_at"))
                    return buildJsonObject { put("record", report.withText("cliente_nome", "Beta")); put("message", "Relazione salvata.") }
                }
            }
            val model = AdminViewModel(repository)
            model.openReports()
            failRefresh = true
            var saved: JsonObject? = null
            model.saveReport(report.withText("cliente_nome", "Beta"), report) { saved = it }
            assertEquals("Beta", saved?.text("cliente_nome"))
            assertEquals("Beta", model.state.value.reportsData.wkRows("reports").single().text("cliente_nome"))
            assertEquals("Relazione salvata.", model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }
}
