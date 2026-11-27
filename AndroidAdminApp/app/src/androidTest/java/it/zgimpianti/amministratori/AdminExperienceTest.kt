package it.zgimpianti.amministratori

import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.lifecycle.viewmodel.initializer
import org.junit.Rule
import org.junit.Test
import org.junit.Assert.assertEquals
import kotlinx.serialization.json.*

class AdminExperienceTest {
    @get:Rule val compose = createComposeRule()

    @Test
    fun enabledEmployeeCanGrantAndRevokeAppAccessToAnotherEmployee() {
        val repo = UiRepository(role = "dipendente")
        compose.setContent {
            val model: AdminViewModel = androidx.lifecycle.viewmodel.compose.viewModel(factory = androidx.lifecycle.viewmodel.viewModelFactory {
                initializer { AdminViewModel(repo) }
            })
            val state by model.state.collectAsState()
            AdminTheme { AdminApp(state, model) }
        }
        compose.onNodeWithText("Email").performTextInput("admin@example.test")
        compose.onNodeWithText("Password").performTextInput("Password!123")
        compose.onNodeWithText("Accedi").performScrollTo().performClick()
        compose.onNodeWithText("Utenti").performScrollTo().performClick()
        compose.onNodeWithText("Nuovo utente").performClick()
        compose.onNodeWithText("Nome *").performTextInput("Anna")
        compose.onNodeWithText("Cognome *").performTextInput("Bianchi")
        compose.onNodeWithText("Email di accesso *").performScrollTo().performTextInput("anna@example.test")
        compose.onNodeWithText("Salva utente").performScrollTo().performClick()
        compose.onNodeWithText("Ho annotato la password").performClick()
        compose.onNodeWithText("Anna Bianchi").performScrollTo().performClick()
        compose.onNodeWithText("App amministratori").performScrollTo()
        val toggle = compose.onAllNodes(isToggleable())[0]
        toggle.assertIsEnabled().assertIsOff().performClick()
        compose.onNodeWithText("App amministratori abilitata.").assertIsDisplayed()
        compose.onNodeWithText("App amministratori").performScrollTo()
        toggle.assertIsOn().performClick()
        compose.onNodeWithText("Accesso app amministratori revocato.").assertIsDisplayed()
        compose.runOnIdle { assertEquals(listOf("new" to true, "new" to false), repo.appAccessChanges) }
    }

    @Test
    fun loginUsersAndRevocation() {
        val repo = UiRepository()
        lateinit var model: AdminViewModel
        compose.setContent {
            model = androidx.lifecycle.viewmodel.compose.viewModel(factory = androidx.lifecycle.viewmodel.viewModelFactory {
                initializer { AdminViewModel(repo) }
            })
            val state by model.state.collectAsState()
            AdminTheme { AdminApp(state, model) }
        }
        compose.onNodeWithText("Email").performTextInput("admin@example.test")
        compose.onNodeWithText("Password").performTextInput("Password!123")
        compose.onNodeWithText("Accedi").performScrollTo().performClick()
        compose.onNodeWithText("Utenti").performScrollTo().performClick()
        compose.onNodeWithText("Mario Rossi").assertIsDisplayed()
        compose.onNodeWithText("Mario Rossi").performClick()
        compose.onNodeWithText("Nome *").assertIsDisplayed()
        compose.onNodeWithText("App amministratori").performScrollTo().assertIsDisplayed()
        compose.runOnIdle {
            repo.revoked = true
            model.refreshAccess()
        }
        compose.onNodeWithText("Abilitazione richiesta").assertIsDisplayed()
        compose.onNodeWithText("Ho capito").performClick()
        compose.onNodeWithText("Accesso non disponibile").assertIsDisplayed()
        compose.onNodeWithText("Nome *").assertDoesNotExist()
        compose.onNodeWithText("Mario Rossi").assertDoesNotExist()
    }

    @Test
    fun firstLoginRequiresPasswordBeforeModules() {
        val repo = UiRepository(firstLogin = true)
        compose.setContent {
            val model: AdminViewModel = androidx.lifecycle.viewmodel.compose.viewModel(factory = androidx.lifecycle.viewmodel.viewModelFactory {
                initializer { AdminViewModel(repo) }
            })
            val state by model.state.collectAsState()
            AdminTheme { AdminApp(state, model) }
        }
        compose.onNodeWithText("Email").performTextInput("admin@example.test")
        compose.onNodeWithText("Password").performTextInput("Password!123")
        compose.onNodeWithText("Accedi").performScrollTo().performClick()
        compose.onNodeWithText("Primo accesso").assertIsDisplayed()
        compose.onNodeWithText("Utenti").assertDoesNotExist()
        compose.onNodeWithText("Nuova password").performTextInput("NewPassword!123")
        compose.onNodeWithText("Conferma password").performTextInput("NewPassword!123")
        compose.onNodeWithText("Salva password").performScrollTo().performClick()
        compose.onNodeWithText("Utenti").assertExists()
    }

    @Test
    fun createEditFilterAndDeleteUser() {
        val repo = UiRepository()
        compose.setContent {
            val model: AdminViewModel = androidx.lifecycle.viewmodel.compose.viewModel(factory = androidx.lifecycle.viewmodel.viewModelFactory {
                initializer { AdminViewModel(repo) }
            })
            val state by model.state.collectAsState()
            AdminTheme { AdminApp(state, model) }
        }

        compose.onNodeWithText("Email").performTextInput("admin@example.test")
        compose.onNodeWithText("Password").performTextInput("Password!123")
        compose.onNodeWithText("Accedi").performScrollTo().performClick()
        compose.onNodeWithText("Utenti").performScrollTo().performClick()
        compose.onNodeWithText("Nuovo utente").performClick()
        compose.onNodeWithText("Nome *").performTextInput("Anna")
        compose.onNodeWithText("Cognome *").performTextInput("Bianchi")
        compose.onNodeWithText("Email di accesso *").performScrollTo().performTextInput("anna@example.test")
        compose.onNodeWithText("Salva utente").performScrollTo().performClick()
        compose.onNodeWithText("Account creato").assertIsDisplayed()
        compose.onNodeWithText("Ho annotato la password").performClick()
        compose.onNodeWithText("Cerca nome, email o telefono").performTextInput("Anna")
        compose.onNodeWithText("Mario Rossi").assertDoesNotExist()
        compose.onNodeWithText("Anna Bianchi").performScrollTo().performClick()
        compose.onNodeWithText("Telefono").performScrollTo().performTextInput("12345")
        compose.onNodeWithText("Salva utente").performScrollTo().performClick()
        compose.onNodeWithText("Anna Bianchi").performScrollTo().performClick()
        compose.onNodeWithText("12345").assertExists()
        compose.onNodeWithText("Elimina utente").performScrollTo().performClick()
        compose.onNodeWithText("Elimina", substring = false).performClick()
        compose.onNodeWithText("Anna Bianchi").assertDoesNotExist()
    }

    @Test
    fun missingBackendShowsOfficeModal() {
        val repo = UiRepository().apply { serviceMissing = true }
        compose.setContent {
            val model: AdminViewModel = androidx.lifecycle.viewmodel.compose.viewModel(factory = androidx.lifecycle.viewmodel.viewModelFactory {
                initializer { AdminViewModel(repo) }
            })
            val state by model.state.collectAsState()
            AdminTheme { AdminApp(state, model) }
        }
        compose.onNodeWithText("Email").performTextInput("admin@example.test")
        compose.onNodeWithText("Password").performTextInput("Password!123")
        compose.onNodeWithText("Accedi").performScrollTo().performClick()
        compose.onNodeWithText("Abilitazione richiesta").assertIsDisplayed()
        compose.onNodeWithText("abilitazione all'ufficio", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Il servizio di accesso non e ancora disponibile.", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Servizio app amministratori non disponibile (404).").assertDoesNotExist()
        compose.onNodeWithText("Ho capito").performClick()
        compose.onNodeWithText("Accesso non disponibile").assertIsDisplayed()
    }
}

internal class UiRepository(firstLogin: Boolean = false, role: String = "tecnico") : AdminRepository {
    private var profile = AdminUser("admin", "Mario", "Rossi", "admin@example.test", ruolo = role, stato = "attivo", firstLogin = firstLogin)
    private var authenticated = false
    private val rows = mutableListOf(profile)
    var revoked = false
    var serviceMissing = false
    var sessionWait: kotlinx.coroutines.CompletableDeferred<Unit>? = null
    var warehouseResult = buildJsonObject {}
    var warehouseFailure: Exception? = null
    var reservationRows = listOf(
        WarehouseReservation("reservation", "product", 2.5, "kit", "attivo", kitId = "kit",
            note = "Materiale da preparare", createdAt = "2026-11-10T09:00:00Z",
            product = ReservationProduct("product", "Cavo elettrico", "CAV-01", "m"), kit = ReservationKit("KIT-TEST")),
        WarehouseReservation("reservation-complete", "other-product", 3.0, "lavorazione", "completato", taskId = "task",
            createdAt = "2026-11-09T09:00:00Z", product = ReservationProduct("other-product", "Presa completata", "PRE-02", "pz"),
            task = ReservationTask("task", "Cantiere esempio"))
    )
    var reservationFailure: Exception? = null
    var releaseFailure: Exception? = null
    var releaseWait: kotlinx.coroutines.CompletableDeferred<Unit>? = null
    val releasedReservations = mutableListOf<String>()
    private val directoryRows = mutableMapOf(
        DirectoryKind.CLIENTS to mutableListOf(buildJsonObject { put("id", "client"); put("ragione_sociale", "Cliente esempio"); put("tipo_cliente", "azienda") }),
        DirectoryKind.SUPPLIERS to mutableListOf(buildJsonObject {
            put("id", "supplier"); put("ragione_sociale", "Fornitore esempio"); put("attivo", true); put("giorni_consegna", 7)
        })
    )
    override suspend fun hasSession() = authenticated
    override suspend fun signIn(email: String, password: String) { authenticated = true }
    override suspend fun signOut() { authenticated = false }
    override suspend fun session(): AdminUser {
        sessionWait?.await()
        if (serviceMissing) throw AdminApiException(404, "ADMIN_APP_SERVICE_NOT_READY", "Not found")
        if (revoked) throw AdminApiException(403, "ADMIN_APP_ACCESS_DENIED", "Accesso revocato")
        return profile
    }
    override suspend fun changePassword(password: String) { profile = profile.copy(firstLogin = false) }
    override suspend fun users() = rows.toList()
    override suspend fun saveUser(id: String?, input: UserInput): UserSaveResult {
        val saved = AdminUser(id ?: "new", input.nome, input.cognome, input.email, input.telefono, input.ruolo, input.stato)
        rows.removeAll { it.id == saved.id }
        rows.add(saved)
        return UserSaveResult(if (id == null) "Temporary!123" else null)
    }
    override suspend fun deleteUser(id: String) { rows.removeAll { it.id == id } }
    val appAccessChanges = mutableListOf<Pair<String, Boolean>>()
    override suspend fun setAppAccess(id: String, enabled: Boolean) {
        appAccessChanges.add(id to enabled)
        val index = rows.indexOfFirst { it.id == id }
        rows[index] = rows[index].copy(appEnabled = enabled)
    }
    override suspend fun verificationAccess(id: String) = VerificationAccess(true, false)
    override suspend fun setVerificationAccess(id: String, enabled: Boolean) {}
    override suspend fun directory(kind: DirectoryKind) = DirectoryResponse(directoryRows.getValue(kind).toList(), 2)
    override suspend fun saveDirectory(kind: DirectoryKind, id: String?, record: JsonObject, logo: SupplierLogo?, removeLogo: Boolean): JsonObject {
        val saved = record.withText("id", id ?: "new")
        directoryRows.getValue(kind).removeAll { it.text("id") == saved.text("id") }
        directoryRows.getValue(kind).add(saved)
        return saved
    }
    override suspend fun deleteDirectory(kind: DirectoryKind, id: String) { directoryRows.getValue(kind).removeAll { it.text("id") == id } }
    override suspend fun supplierProducts(id: String) = listOf(SupplierProduct("product", nome = "Cavo elettrico", codice = "CAV-01", quantity = 12.0, price = 3.5, principale = true))
    override suspend fun reservations(): List<WarehouseReservation> {
        reservationFailure?.let { throw it }
        return reservationRows
    }
    override suspend fun releaseReservation(id: String) {
        releaseFailure?.let { throw it }
        releaseWait?.await()
        releasedReservations.add(id)
        reservationRows = reservationRows.map { if (it.id == id) it.copy(status = "annullato") else it }
    }
    override suspend fun warehouse(action: String, fields: JsonObject): JsonObject {
        warehouseFailure?.let { throw it }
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
}
