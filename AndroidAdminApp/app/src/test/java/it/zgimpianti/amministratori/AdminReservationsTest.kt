package it.zgimpianti.amministratori

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class AdminReservationsTest {
    private val user = AdminUser("admin", "Test", "Admin", "admin@example.test", ruolo = "dipendente", stato = "attivo")
    private val active = WarehouseReservation("r1", "p1", 2.5, "kit", "attivo",
        kitId = "k1", product = ReservationProduct("p1", "Cavo elettrico", "CAV-01", "m"), kit = ReservationKit("KIT-1"))
    private val task = active.copy(id = "r2", type = "lavorazione", taskId = "t1", task = ReservationTask("t1", "Cantiere"),
        productId = "p2", product = ReservationProduct("p2", "Presa", "PRE-02", "pz"))

    @Test fun serializationPreservesOptionalLinksDecimalsNotesAndDates() {
        val result = Json { ignoreUnknownKeys = true }.decodeFromString<ReservationResponse>("""{"records":[{
            "id":"r1","prodotto_id":"p1","quantita_impegnata":2.5,"tipo_impegno":"kit","stato":"attivo",
            "kit_id":"k1","preventivo_id":null,"lavorazione_id":null,"note":"Nota",
            "created_at":"2026-11-10T10:00:00+00:00","completed_at":null,
            "components":{"id":"p1","nome":"Cavo","codice":"CAV","unita_misura":"m"},
            "kits":{"codice_kit":"KIT-1"},"tasks":null,"preventivi":null,"ignored":true}]}""")
        val record = result.records.single()
        assertEquals(2.5, record.quantity, 0.0)
        assertEquals("Nota", record.note)
        assertEquals("Kit: KIT-1", record.groupTitle)
        assertEquals("2,5", reservationQuantity(record.quantity))
        assertTrue(reservationDate(record.createdAt).contains("10/11/2026"))
        assertEquals("bad-date", reservationDate("bad-date"))
        assertEquals("Data non disponibile", reservationDate(null))
    }

    @Test fun filtersCombineNameCodeTypeAndStateWhileStatisticsStayGlobal() {
        val quotation = active.copy(id = "r3", type = "preventivo", quotationId = "q1")
        val completed = task.copy(id = "r4", status = "completato")
        val canceled = task.copy(id = "r5", status = "annullato")
        val rows = listOf(active, task, quotation, completed, canceled)
        assertEquals(ReservationStats(3, 1, 1, 2), reservationStats(rows))
        assertEquals(listOf(active), filterReservations(rows, " cAV-01 ", "kit", "attivo"))
        assertEquals(listOf(completed), filterReservations(rows, "PRESA", "", "completato"))
        assertEquals(5, filterReservations(rows, "", "", "").size)
        assertTrue(filterReservations(rows, "missing", "", "").isEmpty())
    }

    @Test fun groupingKeepsReferencesSeparateAndSurvivesMissingRelations() {
        assertEquals(active.groupKey, active.copy(id = "another").groupKey)
        assertNotEquals(active.groupKey, task.groupKey)
        assertEquals("Lavorazione: Cantiere", task.groupTitle)
        assertEquals("Preventivo: Q-12", active.copy(type = "preventivo", quotationId = "q1",
            quotation = ReservationQuotation("Q-12", "Cliente")).groupTitle)
        val missing = task.copy(task = null, product = null)
        assertEquals("Lavorazione: LAV-t1", missing.groupTitle)
        assertEquals("Prodotto non disponibile", missing.productName)
        assertNotEquals(active.copy(type = "altro").groupKey, active.copy(type = "altro", id = "other").groupKey)
        assertEquals("Impegno generico", active.copy(type = "kit", kitId = null).groupTitle)
    }

    @Test fun releaseRequiresConfirmationAndBusyPreventsDuplicateWrites() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val repo = FakeRepository(user).apply { authenticated = true; reservationRows = listOf(active, task) }
            val model = AdminViewModel(repo)
            model.openReservations()
            assertEquals(AdminPage.RESERVATIONS, model.state.value.page)
            model.releaseReservation()
            assertTrue(repo.releasedReservations.isEmpty())
            model.confirmReservationRelease(active)
            model.dismissReservationRelease()
            assertNull(model.state.value.reservationToRelease)
            model.confirmReservationRelease(active)
            repo.releaseWait = CompletableDeferred()
            model.releaseReservation()
            assertTrue(model.state.value.busy)
            model.dismissReservationRelease()
            model.back()
            model.releaseReservation()
            assertNotNull(model.state.value.reservationToRelease)
            repo.releaseWait!!.complete(Unit)
            assertEquals(listOf("r1"), repo.releasedReservations)
            assertEquals("annullato", model.state.value.reservations.first().status)
            assertNull(model.state.value.reservationToRelease)
            assertNotNull(model.state.value.notice)
            assertEquals(ReservationStats(1, 0, 1, 1), reservationStats(model.state.value.reservations))
        } finally { Dispatchers.resetMain() }
    }

    @Test fun failedReleaseKeepsConfirmationAndRefreshFailureNeverMasksSuccessfulRelease() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val repo = FakeRepository(user).apply { authenticated = true; reservationRows = listOf(active) }
            val model = AdminViewModel(repo)
            model.openReservations()
            model.confirmReservationRelease(active)
            repo.releaseError = AdminApiException(409, null, "Impegno non piu attivo.")
            model.releaseReservation()
            assertEquals(active, model.state.value.reservationToRelease)
            assertEquals("Impegno non piu attivo.", model.state.value.error)
            assertTrue(repo.releasedReservations.isEmpty())
            repo.releaseError = null
            repo.reservationError = IOException("offline")
            model.releaseReservation()
            assertNull(model.state.value.reservationToRelease)
            assertEquals("annullato", model.state.value.reservations.single().status)
            assertNotNull(model.state.value.notice)
            assertNotNull(model.state.value.error)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun accessRevocationClearsReservationListAndPendingConfirmation() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val repo = FakeRepository(user).apply { authenticated = true; reservationRows = listOf(active) }
            val model = AdminViewModel(repo)
            model.openReservations()
            model.confirmReservationRelease(active)
            repo.sessionError = AdminApiException(403, "ADMIN_APP_ACCESS_DENIED", "Revocato")
            model.refreshAccess()
            assertEquals(AccessGate.BLOCKED, model.state.value.gate)
            assertTrue(model.state.value.reservations.isEmpty())
            assertNull(model.state.value.reservationToRelease)
            assertNull(model.state.value.profile)
        } finally { Dispatchers.resetMain() }
    }
}
