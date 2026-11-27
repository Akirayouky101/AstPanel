package it.zgimpianti.amministratori

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class AdminDirectoryTest {
    @Test
    fun `all web client types and fields are represented`() {
        assertEquals(9, clientTypes.size)
        assertTrue(clientFields.map { it.key }.containsAll(listOf("nome_amministratore", "pec_amministratore",
            "telefono_referente", "sede_legale_indirizzo", "sede_legale_cap", "rif_preventivo", "latitudine", "longitudine")))
        for (type in clientTypes) {
            val draft = buildJsonObject { put("tipo_cliente", type); put("ragione_sociale", "Test"); put("nome", "Mario") }
            assertNull(directoryValidation(DirectoryKind.CLIENTS, draft))
            val fields = visibleClientFields(draft)
            assertEquals(type == "condominio", fields.any { it.key == "nome_amministratore" })
            assertEquals(type in listOf("privato", "amministratore_condominio"), fields.any { it.key == "nome" })
        }
    }

    @Test
    fun `payload preserves zero coordinates and days and uses correct JSON types`() {
        val client = buildJsonObject {
            put("tipo_cliente", "azienda"); put("ragione_sociale", "Test")
            put("latitudine", "0"); put("longitudine", "12,5"); put("amministratore_id", "")
        }
        assertNull(directoryValidation(DirectoryKind.CLIENTS, client))
        val payload = directoryPayload(DirectoryKind.CLIENTS, client)
        assertEquals(0.0, payload.number("latitudine")!!, 0.0)
        assertEquals(12.5, payload.number("longitudine")!!, 0.0)
        assertFalse((payload.getValue("latitudine") as JsonPrimitive).isString)
        assertEquals(JsonNull, payload["amministratore_id"])
        val supplier = buildJsonObject { put("ragione_sociale", "Fornitore"); put("giorni_consegna", "0"); put("attivo", false) }
        assertNull(directoryValidation(DirectoryKind.SUPPLIERS, supplier))
        val supplierPayload = directoryPayload(DirectoryKind.SUPPLIERS, supplier)
        assertEquals(JsonPrimitive(0), supplierPayload["giorni_consegna"])
        assertEquals(JsonPrimitive(false), supplierPayload["attivo"])
    }

    @Test
    fun `invalid fields cannot be serialized as valid zero or null`() {
        val valid = buildJsonObject { put("tipo_cliente", "azienda"); put("ragione_sociale", "Test") }
        for ((key, value) in listOf("latitudine" to "NaN", "latitudine" to "91", "longitudine" to "181", "email" to "invalid")) {
            assertNotNull(directoryValidation(DirectoryKind.CLIENTS, valid.withText(key, value)))
        }
        assertNotNull(directoryValidation(DirectoryKind.CLIENTS, valid.withText("latitudine", "45")))
        for (days in listOf("-1", "1.5", "test", "", "3651")) {
            assertNotNull(directoryValidation(DirectoryKind.SUPPLIERS, valid.withText("giorni_consegna", days)))
        }
    }

    @Test
    fun `supplier search category and status combine without dropping zero values`() {
        val supplier = buildJsonObject {
            put("id", "s"); put("ragione_sociale", "Fornitore"); put("categoria", "Elettrico")
            put("codice_fornitore", "ZG-01"); put("attivo", true); put("giorni_consegna", 0)
        }
        assertEquals(listOf(supplier), filterDirectory(listOf(supplier), "zg-01", "Elettrico", "attivo", DirectoryKind.SUPPLIERS))
        assertTrue(filterDirectory(listOf(supplier), "", "Elettrico", "inattivo", DirectoryKind.SUPPLIERS).isEmpty())
    }
}
