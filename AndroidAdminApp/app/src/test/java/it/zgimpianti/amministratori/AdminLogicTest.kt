package it.zgimpianti.amministratori

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.Assert.*
import org.junit.Test
import kotlinx.serialization.json.*
import java.io.IOException

@OptIn(ExperimentalCoroutinesApi::class)
class AdminLogicTest {
    private val user = AdminUser("admin", "Mario", "Rossi", "mario@example.test", "123", "tecnico", "attivo")

    @Test
    fun `user validation covers external accounts passwords and required fields`() {
        assertNotNull(UserInput().validationError(false))
        assertNull(UserInput("Mario", "Rossi", ruolo = "esterno").validationError(false))
        assertNotNull(UserInput("Mario", "Rossi", "not-an-email").validationError(false))
        assertNotNull(UserInput("Mario", "Rossi", "mario@example.test", stato = "unknown").validationError(false))
        assertNotNull(UserInput.from(user).copy(password = "short").validationError(true))
        assertNull(UserInput.from(user).copy(password = "Password!123").validationError(true))
    }

    @Test
    fun `filters combine search role and status and include phone`() {
        val users = listOf(user, user.copy(id = "other", nome = "Anna", ruolo = "dipendente", stato = "sospeso"))
        assertEquals(listOf(user), filterUsers(users, "ROSSI", "tecnico", "attivo"))
        assertEquals(listOf(user), filterUsers(users, "123", "tecnico", "attivo"))
        assertTrue(filterUsers(users, "Anna", "tecnico", "").isEmpty())
        assertEquals(2, filterUsers(users, "", "", "").size)
        assertTrue(user.canEnableApp)
        assertTrue(user.copy(ruolo = "dipendente").canEnableApp)
        assertFalse(user.copy(ruolo = "esterno").canEnableApp)
        assertFalse(user.copy(stato = "sospeso").canEnableApp)
    }

    @Test
    fun `only implemented modules are navigable and selected scope is preserved`() {
        assertEquals(listOf("Utenti", "Clienti", "Fornitori", "Lavorazioni", "Relazioni tecniche", "Riepilogo cantieri", "Calendario", "Orari", "Mezzi", "Richieste", "Comunicazioni interne"), adminAreas.flatMap { it.modules }.filter { it.available }.map { it.title })
        assertEquals(3, adminAreas.size)
        val modules = adminAreas.flatMap { it.modules }.map { it.title }
        assertTrue(modules.containsAll(listOf("Clienti", "Fornitori", "Lavorazioni", "Calendario", "Comunicazioni", "Comunicazioni interne")))
        assertFalse(modules.any { it in listOf("Prodotti", "Ordini fornitori", "Impegni", "Kit", "Ordini interni", "Contabilita") })
        assertFalse(modules.contains("Verifiche"))
        assertFalse(modules.contains("Timbratura Ufficio"))
    }

    @Test
    fun `CSV export preserves quoted multiline values and protects spreadsheet formulas`() {
        val csv = usersCsv(listOf(user.copy(nome = "Mario,\"test\"\nSeconda riga", telefono = "+39123")))
        assertTrue(csv.startsWith("\uFEFF\"Nome\",\"Cognome\""))
        assertTrue(csv.contains("\"Mario,\"\"test\"\"\nSeconda riga\""))
        assertTrue(csv.contains("\"'+39123\""))
        assertTrue(csv.endsWith("\r\n"))
    }

    @Test
    fun `login requires server authorization and revocation clears all user data`() = runModelTest {
        val repo = FakeRepository(user)
        val model = AdminViewModel(repo)
        assertEquals(AccessGate.LOGIN, model.state.value.gate)
        model.signIn("mario@example.test", "password")
        assertEquals(AccessGate.READY, model.state.value.gate)
        model.openUsers()
        model.editUser(user)
        assertNotNull(model.state.value.editing)
        repo.sessionError = AdminApiException(403, "ADMIN_APP_ACCESS_DENIED", "Accesso revocato")
        model.refreshAccess()
        assertEquals(AccessGate.BLOCKED, model.state.value.gate)
        assertTrue(model.state.value.users.isEmpty())
        assertNull(model.state.value.profile)
        assertNull(model.state.value.editing)
        assertNull(model.state.value.temporaryPassword)
    }

    @Test
    fun `foreground checks hide data until server replies and offline blocks access`() = runModelTest {
        val repo = FakeRepository(user).apply { authenticated = true }
        val model = AdminViewModel(repo)
        model.openUsers()
        val waiting = CompletableDeferred<AdminUser>()
        repo.pendingSession = waiting
        model.refreshAccess(hideUntilChecked = true)
        assertEquals(AccessGate.CHECKING, model.state.value.gate)
        waiting.complete(user)
        assertEquals(AccessGate.READY, model.state.value.gate)
        assertEquals(AdminPage.USERS, model.state.value.page)
        repo.pendingSession = null
        repo.sessionError = IOException("offline")
        model.refreshAccess()
        assertEquals(AccessGate.BLOCKED, model.state.value.gate)
        assertTrue(model.state.value.users.isEmpty())
        repo.sessionError = null
        model.refreshAccess()
        assertEquals(AccessGate.READY, model.state.value.gate)
        assertEquals(AdminPage.HOME, model.state.value.page)
    }

    @Test
    fun `password change gates first login and invalid confirmation never calls server`() = runModelTest {
        val repo = FakeRepository(user.copy(firstLogin = true)).apply { authenticated = true }
        val model = AdminViewModel(repo)
        assertEquals(AccessGate.PASSWORD, model.state.value.gate)
        model.changePassword("short", "different")
        assertEquals(0, repo.passwordChanges)
        assertNotNull(model.state.value.error)
        model.changePassword("Password!123", "Password!123")
        assertEquals(1, repo.passwordChanges)
        assertEquals(AccessGate.READY, model.state.value.gate)
    }

    @Test
    fun `saving user exposes generated password and changing own flag blocks session`() = runModelTest {
        val repo = FakeRepository(user).apply { authenticated = true }
        val model = AdminViewModel(repo)
        model.editUser(null)
        model.saveUser(UserInput.from(user))
        assertEquals("Temporary!123", model.state.value.temporaryPassword)
        assertEquals(AdminPage.USERS, model.state.value.page)
        model.dismissTemporaryPassword()
        assertNull(model.state.value.temporaryPassword)
        model.editUser(user)
        model.setAppAccess(user, false)
        assertEquals(AccessGate.BLOCKED, model.state.value.gate)
    }

    @Test
    fun `verification errors stay explicit without breaking unrelated profile editing`() = runModelTest {
        val repo = FakeRepository(user).apply { authenticated = true; verificationError = IOException("offline") }
        val model = AdminViewModel(repo)
        model.editUser(user)
        assertEquals(AccessGate.READY, model.state.value.gate)
        assertNotNull(model.state.value.verificationError)
        assertNull(model.state.value.verification)
        repo.verificationError = AdminApiException(403, "ADMIN_APP_ACCESS_DENIED", "Revocato")
        model.editUser(user)
        assertEquals(AccessGate.BLOCKED, model.state.value.gate)
        assertNull(model.state.value.editing)
    }

    @Test
    fun `directory CRUD preserves successful result and blocks all data on revocation`() = runModelTest {
        val repo = FakeRepository(user).apply { authenticated = true }
        val model = AdminViewModel(repo)
        model.openDirectory(DirectoryKind.CLIENTS)
        assertEquals(AdminPage.DIRECTORY, model.state.value.page)
        model.editDirectory(null)
        model.updateDirectoryField("ragione_sociale", "Cliente nuovo")
        model.updateDirectoryField("indirizzo", "Via Roma 1")
        model.sameLegalAddress(true)
        model.updateDirectoryField("citta", "Roma")
        assertEquals("Roma", model.state.value.directoryDraft.text("sede_legale_citta"))
        model.saveDirectory()
        assertEquals(AdminPage.DIRECTORY, model.state.value.page)
        assertEquals("Cliente nuovo", model.state.value.directoryRecords.single().displayName())
        model.editDirectory(model.state.value.directoryRecords.single())
        repo.directoryError = IOException("offline")
        model.deleteDirectory()
        assertEquals(AdminPage.DIRECTORY_FORM, model.state.value.page)
        assertEquals(1, model.state.value.directoryRecords.size)
        repo.directoryError = null
        model.deleteDirectory()
        assertEquals(0, model.state.value.directoryRecords.size)
        repo.sessionError = AdminApiException(403, "ADMIN_APP_ACCESS_DENIED", "Revocato")
        model.refreshAccess()
        assertTrue(model.state.value.directoryRecords.isEmpty())
        assertTrue(model.state.value.directoryDraft.isEmpty())
        assertTrue(model.state.value.supplierProducts.isEmpty())
        assertNull(model.state.value.supplierLogo)
    }

    @Test
    fun `relationships copy contacts and company defaults without overwriting existing fields`() = runModelTest {
        val model = AdminViewModel(FakeRepository(user).apply { authenticated = true })
        model.openDirectory(DirectoryKind.CLIENTS)
        model.editDirectory(null)
        model.updateDirectoryField("tipo_cliente", "struttura")
        model.updateDirectoryField("pec", "manuale@example.test")
        model.linkDirectory("azienda_id", buildJsonObject {
            put("id", "company"); put("pec", "azienda@example.test"); put("partita_iva", "123")
            put("indirizzo", "Via Roma"); put("telefono", "12345")
        })
        assertEquals("manuale@example.test", model.state.value.directoryDraft.text("pec"))
        assertEquals("123", model.state.value.directoryDraft.text("partita_iva"))
        assertEquals("Via Roma", model.state.value.directoryDraft.text("sede_legale_indirizzo"))
        model.updateDirectoryField("tipo_cliente", "condominio")
        assertEquals("", model.state.value.directoryDraft.text("azienda_id"))
        model.linkDirectory("amministratore_id", buildJsonObject { put("id", "amm"); put("nome", "Mario"); put("email", "amm@example.test") })
        assertEquals("Mario", model.state.value.directoryDraft.text("nome_amministratore"))
        model.linkDirectory("amministratore_id", null)
        assertEquals("", model.state.value.directoryDraft.text("email_amministratore"))
    }

    @Test
    fun `supplier products back navigation keeps draft and uploaded logo`() = runModelTest {
        val model = AdminViewModel(FakeRepository(user).apply { authenticated = true })
        model.openDirectory(DirectoryKind.SUPPLIERS)
        model.editDirectory(buildJsonObject { put("id", "supplier"); put("ragione_sociale", "Fornitore") })
        model.updateDirectoryField("note", "Modifica non salvata")
        model.selectLogo { SupplierLogo("aW1n", "image/png") }
        model.openSupplierProducts()
        assertEquals(AdminPage.SUPPLIER_PRODUCTS, model.state.value.page)
        model.back()
        assertEquals(AdminPage.DIRECTORY_FORM, model.state.value.page)
        assertEquals("Modifica non salvata", model.state.value.directoryDraft.text("note"))
        assertNotNull(model.state.value.supplierLogo)
        model.back()
        assertEquals(AdminPage.DIRECTORY, model.state.value.page)
        assertNull(model.state.value.supplierLogo)
    }

    @Test
    fun `successful own credential edit returns to login instead of reusing invalid session`() = runModelTest {
        val model = AdminViewModel(FakeRepository(user).apply { authenticated = true })
        model.openUsers()
        model.editUser(user)
        model.saveUser(UserInput.from(user).copy(password = "NewPassword!123"))
        assertEquals(AccessGate.LOGIN, model.state.value.gate)
        assertTrue(model.state.value.notice.orEmpty().contains("Credenziali aggiornate"))
        assertTrue(model.state.value.users.isEmpty())
        assertNull(model.state.value.editing)
    }

    @Test
    fun `password changed but reauthentication unavailable explicitly requests new login`() = runModelTest {
        val repo = FakeRepository(user.copy(firstLogin = true)).apply {
            authenticated = true
            passwordChangeError = AdminApiException(401, "PASSWORD_CHANGED_RELOGIN", "Password aggiornata. Accedere nuovamente.")
        }
        val model = AdminViewModel(repo)
        model.changePassword("NewPassword!123", "NewPassword!123")
        assertEquals(AccessGate.LOGIN, model.state.value.gate)
        assertEquals("Password aggiornata. Accedere nuovamente.", model.state.value.notice)
        assertNull(model.state.value.profile)
    }

    private fun runModelTest(block: suspend () -> Unit): Unit = runTest {
        Dispatchers.setMain(UnconfinedTestDispatcher(testScheduler))
        try {
            block()
        } finally {
            Dispatchers.resetMain()
        }
    }

    @Test
    fun `missing service and denied access show office modal without falsely granting access`() = runModelTest {
        for (code in listOf("ADMIN_APP_SERVICE_NOT_READY", "ADMIN_APP_ACCESS_DENIED")) {
            val repo = FakeRepository(user).apply {
                authenticated = true
                sessionError = AdminApiException(if (code == "ADMIN_APP_SERVICE_NOT_READY") 404 else 403, code, "Technical error")
            }
            val model = AdminViewModel(repo)
            assertEquals(AccessGate.BLOCKED, model.state.value.gate)
            assertTrue(model.state.value.accessDialog.orEmpty().contains("abilitazione all'ufficio"))
            assertEquals(code == "ADMIN_APP_SERVICE_NOT_READY", model.state.value.accessDialog.orEmpty().contains("servizio"))
            assertNull(model.state.value.error)
            assertNull(model.state.value.profile)
            model.dismissAccessDialog()
            assertNull(model.state.value.accessDialog)
            assertEquals(AccessGate.BLOCKED, model.state.value.gate)
        }
    }
}

internal class FakeRepository(var profile: AdminUser) : AdminRepository {
    var authenticated = false
    var sessionError: Exception? = null
    var verificationError: Exception? = null
    var pendingSession: CompletableDeferred<AdminUser>? = null
    var passwordChanges = 0
    var passwordChangeError: Exception? = null
    var directoryError: Exception? = null
    var reservationRows = emptyList<WarehouseReservation>()
    var reservationError: Exception? = null
    var releaseError: Exception? = null
    var releaseWait: CompletableDeferred<Unit>? = null
    val releasedReservations = mutableListOf<String>()
    var warehouseResult = buildJsonObject {}
    var warehouseError: Exception? = null
    val warehouseFailures = mutableMapOf<String, Exception>()
    val warehouseCalls = mutableListOf<String>()
    override suspend fun warehouse(action: String, fields: JsonObject): JsonObject {
        warehouseCalls.add(action)
        warehouseFailures[action]?.let { throw it }
        warehouseError?.let { throw it }
        return warehouseResult
    }
    override suspend fun requests(action: String, fields: JsonObject): JsonObject = buildJsonObject {}
    override suspend fun sites(): JsonObject = buildJsonObject {}
    override suspend fun calendar(action: String, fields: JsonObject): JsonObject = buildJsonObject {}
    override suspend fun hours(action: String, fields: JsonObject): JsonObject = buildJsonObject {}
    override suspend fun vehicles(action: String, fields: JsonObject): JsonObject = buildJsonObject {}
    override suspend fun reports(action: String, fields: JsonObject): JsonObject = buildJsonObject {}
    override suspend fun internalCommunications(action: String, fields: JsonObject): JsonObject = buildJsonObject {}
    override suspend fun registerPushToken(token: String) {}
    override suspend fun unregisterPushToken(token: String) {}
    private val directoryRows = mutableListOf<JsonObject>()
    override suspend fun hasSession() = authenticated
    override suspend fun signIn(email: String, password: String) { authenticated = true }
    override suspend fun signOut() { authenticated = false }
    override suspend fun session(): AdminUser {
        sessionError?.let { throw it }
        return pendingSession?.await() ?: profile
    }
    override suspend fun changePassword(password: String) {
        passwordChangeError?.let { throw it }
        passwordChanges++
        profile = profile.copy(firstLogin = false)
    }
    override suspend fun users() = listOf(profile)
    override suspend fun saveUser(id: String?, input: UserInput) = UserSaveResult("Temporary!123")
    override suspend fun deleteUser(id: String) {}
    override suspend fun setAppAccess(id: String, enabled: Boolean) {
        if (id == profile.id && !enabled) sessionError = AdminApiException(403, "ADMIN_APP_ACCESS_DENIED", "Revocato")
    }
    override suspend fun verificationAccess(id: String): VerificationAccess {
        verificationError?.let { throw it }
        return VerificationAccess(true, false)
    }
    override suspend fun setVerificationAccess(id: String, enabled: Boolean) {}
    override suspend fun directory(kind: DirectoryKind) = DirectoryResponse(directoryRows.toList(), 3)
    override suspend fun saveDirectory(kind: DirectoryKind, id: String?, record: JsonObject, logo: SupplierLogo?, removeLogo: Boolean): JsonObject {
        directoryError?.let { throw it }
        val saved = record.withText("id", id ?: "new")
        directoryRows.removeAll { it.text("id") == saved.text("id") }
        directoryRows.add(saved)
        return saved
    }
    override suspend fun deleteDirectory(kind: DirectoryKind, id: String) {
        directoryError?.let { throw it }
        directoryRows.removeAll { it.text("id") == id }
    }
    override suspend fun supplierProducts(id: String) = listOf(SupplierProduct("product", nome = "Prodotto"))
    override suspend fun reservations(): List<WarehouseReservation> {
        reservationError?.let { throw it }
        return reservationRows
    }
    override suspend fun releaseReservation(id: String) {
        releaseError?.let { throw it }
        releaseWait?.await()
        releasedReservations.add(id)
        reservationRows = reservationRows.map { if (it.id == id) it.copy(status = "annullato") else it }
    }
}
