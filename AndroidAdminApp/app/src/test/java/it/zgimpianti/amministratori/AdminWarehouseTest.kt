package it.zgimpianti.amministratori

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AdminWarehouseTest {
    private val user = AdminUser("admin", "Test", "Admin", "admin@example.test", ruolo = "dipendente", stato = "attivo")

    @Test fun `warehouse navigation reads skip reload and mutations refresh`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val repo = FakeRepository(user).apply { authenticated = true; warehouseResult = buildJsonObject { put("private", "value") } }
            val model = AdminViewModel(repo)
            WarehouseModule.entries.forEach { module ->
                model.openWarehouse(module)
                assertEquals(AdminPage.WAREHOUSE, model.state.value.page)
                assertEquals(module, model.state.value.warehouseModule)
            }
            model.openWarehouse(WarehouseModule.ORDERS)
            val before = repo.warehouseCalls.size
            model.runWarehouse("orders-detail", buildJsonObject {}) {}
            assertEquals(before + 1, repo.warehouseCalls.size)
            model.runWarehouse("orders-save", buildJsonObject {}) {}
            assertEquals(listOf("orders-save", "orders-load"), repo.warehouseCalls.takeLast(2))
            model.back()
            assertTrue(model.state.value.warehouseData.isEmpty())
        } finally { Dispatchers.resetMain() }
    }

    @Test fun `kit availability can start a mutation from its success callback`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val fake = FakeRepository(user).apply { authenticated = true }
            val finishMutation = CompletableDeferred<Unit>()
            val repo = object : AdminRepository by fake {
                override suspend fun warehouse(action: String, fields: JsonObject): JsonObject {
                    if (action == "kits-add-items") finishMutation.await()
                    return fake.warehouse(action, fields)
                }
            }
            val model = AdminViewModel(repo)
            model.openWarehouse(WarehouseModule.KITS)
            model.runWarehouse("kits-availability", buildJsonObject {}) {
                model.runWarehouse("kits-add-items", buildJsonObject {}) {}
            }
            assertTrue(model.state.value.busy)
            model.runWarehouse("kits-history", buildJsonObject {}) { fail("concurrent callback") }
            finishMutation.complete(Unit)
            assertEquals(listOf("kits-availability", "kits-add-items", "kits-load"), fake.warehouseCalls.takeLast(3))
            assertTrue(model.state.value.warehouseMutationSucceeded)
            assertFalse(model.state.value.busy)
        } finally { Dispatchers.resetMain() }
    }

    @Test fun `warehouse access revocation clears module data and cannot run other module actions`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val repo = FakeRepository(user).apply { authenticated = true; warehouseResult = buildJsonObject { put("private", "value") } }
            val model = AdminViewModel(repo)
            model.openWarehouse(WarehouseModule.PRODUCTS)
            val before = repo.warehouseCalls.size
            model.runWarehouse("kits-save", buildJsonObject {}) { fail("cross module callback") }
            assertEquals(before, repo.warehouseCalls.size)
            repo.warehouseError = AdminApiException(403, "ADMIN_APP_ACCESS_DENIED", "Revocato")
            model.runWarehouse("products-load", buildJsonObject {}) { fail("revoked callback") }
            assertEquals(AccessGate.BLOCKED, model.state.value.gate)
            assertTrue(model.state.value.warehouseData.isEmpty())
        } finally { Dispatchers.resetMain() }
    }

    @Test fun `supplier order validation enforces dates quantity price and nonempty catalog`() {
        val record = buildJsonObject { put("fornitore_id", "supplier"); put("oggetto", "Test"); put("data_ordine", "2026-11-10") }
        val item = buildJsonObject { put("descrizione", "Cavo"); put("quantita_ordinata", 3); put("prezzo_acquisto", 2.5) }
        assertNull(warehouseOrderValidation(record, listOf(item)))
        assertNotNull(warehouseOrderValidation(record.withText("data_ordine", "2026-02-31"), listOf(item)))
        assertNotNull(warehouseOrderValidation(record, emptyList()))
        assertNotNull(warehouseOrderValidation(record, listOf(item.withText("quantita_ordinata", "1.5"))))
        assertNotNull(warehouseOrderValidation(record, listOf(item.withText("prezzo_acquisto", "NaN"))))
        val maximum = item.withText("quantita_ordinata", "1").withText("prezzo_acquisto", "99999999.99")
        assertNull(warehouseOrderValidation(record, listOf(maximum)))
        assertNotNull(warehouseOrderValidation(record, listOf(maximum.withText("quantita_ordinata", "2"))))
    }

    @Test fun `successful mutation is not repeated or hidden when subsequent warehouse reload fails`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val repo = FakeRepository(user).apply { authenticated = true; warehouseResult = buildJsonObject { put("message", "Prodotto salvato.") } }
            val model = AdminViewModel(repo)
            model.openWarehouse(WarehouseModule.PRODUCTS)
            repo.warehouseFailures["products-load"] = java.io.IOException("offline")
            var callbacks = 0
            model.runWarehouse("products-save", buildJsonObject {}) { callbacks++ }
            assertEquals(1, callbacks)
            assertEquals("Prodotto salvato.", model.state.value.notice)
            assertTrue(model.state.value.warehouseMutationSucceeded)
            assertNotNull(model.state.value.error)
            assertEquals(1, repo.warehouseCalls.count { it == "products-save" })
        } finally { Dispatchers.resetMain() }
    }

    @Test fun `warehouse previews never reload the module or produce mutation success notices`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val repo = FakeRepository(user).apply { authenticated = true }
            val model = AdminViewModel(repo)
            WarehouseModule.entries.forEach { module ->
                model.openWarehouse(module)
                warehouseReadActions.filter { it.startsWith("${module.action}-") && it != "${module.action}-load" }.forEach { action ->
                    val before = repo.warehouseCalls.size
                    model.runWarehouse(action, buildJsonObject {}) {}
                    assertEquals(action, before + 1, repo.warehouseCalls.size)
                    assertNull(model.state.value.notice)
                }
            }
        } finally { Dispatchers.resetMain() }
    }

    @Test fun `task notification warning preserves committed result and cannot look like failed creation`() = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            val repo = FakeRepository(user).apply { authenticated = true }
            val model = AdminViewModel(repo)
            model.openWarehouse(WarehouseModule.KITS)
            repo.warehouseResult = buildJsonObject {
                put("message", "Lavorazione creata."); put("warning", "Invio notifiche non completato.")
            }
            model.runWarehouse("kits-create-task", buildJsonObject {}) {}
            assertTrue(model.state.value.warehouseMutationSucceeded)
            assertEquals("Lavorazione creata.", model.state.value.notice)
            assertEquals("Invio notifiche non completato.", model.state.value.error)
            assertEquals(1, repo.warehouseCalls.count { it == "kits-create-task" })
            model.runWarehouse("kits-history", buildJsonObject {}) {}
            assertFalse(model.state.value.warehouseMutationSucceeded)
            repo.warehouseFailures["kits-load"] = java.io.IOException("offline")
            model.runWarehouse("kits-create-task", buildJsonObject {}) {}
            assertTrue(model.state.value.error.orEmpty().contains("Invio notifiche non completato."))
            assertTrue(model.state.value.error.orEmpty().contains("Connessione"))
        } finally { Dispatchers.resetMain() }
    }
}
