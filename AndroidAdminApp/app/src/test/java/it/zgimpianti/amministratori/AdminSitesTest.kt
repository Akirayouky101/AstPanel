package it.zgimpianti.amministratori

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.*
import org.junit.Test

class AdminSitesTest {
    @Test fun siteAggregatesChildrenAndFiltersByClientStateAndPriority() {
        val site = AdminSite(Json.parseToJsonElement("""
            {
              "id":"a", "titolo":"Impianto", "stato":"in_corso", "priorita":"alta",
              "progresso":40, "ore_stimate":12, "assigned_user_id":"u1",
              "clients":{"ragione_sociale":"Cliente", "citta":"Roma"},
              "assignments":[{"user_id":"u1", "ore_assegnate":2, "ruolo_assegnazione":"tecnico", "users":{"nome":"Mario"}}],
              "components":[{"quantita":2, "components":{"prezzo_unitario":3}}],
              "children":[{"progresso":80, "assignments":[
                {"user_id":"u1", "ore_assegnate":3, "ruolo_assegnazione":"responsabile", "users":{"nome":"Mario"}},
                {"user_id":"u2", "ore_assegnate":4, "users":{"nome":"Luigi"}}
              ], "components":[{"quantita":3, "components":{"prezzo_unitario":2}}]}]
            }
        """.trimIndent()).jsonObject)
        assertEquals(9.0, site.hours, 0.0)
        assertEquals(60, site.progress)
        assertEquals(12.0, site.materialCost, 0.0)
        assertEquals(2, site.people.size)
        assertEquals(5.0, site.people.first().hours, 0.0)
        assertEquals(setOf("tecnico", "responsabile"), site.people.first().assignments)
        assertEquals(listOf(site), filterSites(listOf(site), "roma", "in_corso", "alta"))
        assertTrue(filterSites(listOf(site), "roma", "completato", "").isEmpty())
    }

    @Test fun siteFallsBackToEstimatedHoursAndDirectAssignee() {
        val site = AdminSite(Json.parseToJsonElement("""
            {"id":"a", "ore_stimate":7, "assigned_user_id":"u1", "users":{"nome":"Anna"},
             "children":[], "assignments":[], "components":[]}
        """.trimIndent()).jsonObject)
        assertEquals(7.0, site.hours, 0.0)
        assertEquals(1, site.people.size)
        assertEquals(7.0, site.people.single().hours, 0.0)
    }
}
