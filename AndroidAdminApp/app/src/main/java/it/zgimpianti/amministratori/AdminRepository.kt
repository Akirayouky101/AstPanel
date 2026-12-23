package it.zgimpianti.amministratori

import io.github.jan.supabase.auth.Auth
import io.github.jan.supabase.auth.SignOutScope
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.auth.providers.builtin.Email
import io.github.jan.supabase.createSupabaseClient
import io.github.jan.supabase.postgrest.Postgrest
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.net.HttpURLConnection
import java.net.URL

class AdminApiException(val status: Int, val code: String?, message: String) : Exception(message)

interface AdminRepository {
    suspend fun hasSession(): Boolean
    suspend fun signIn(email: String, password: String)
    suspend fun signOut()
    suspend fun session(): AdminUser
    suspend fun changePassword(password: String)
    suspend fun users(): List<AdminUser>
    suspend fun saveUser(id: String?, input: UserInput): UserSaveResult
    suspend fun deleteUser(id: String)
    suspend fun setAppAccess(id: String, enabled: Boolean)
    suspend fun verificationAccess(id: String): VerificationAccess
    suspend fun setVerificationAccess(id: String, enabled: Boolean)
    suspend fun directory(kind: DirectoryKind): DirectoryResponse
    suspend fun saveDirectory(kind: DirectoryKind, id: String?, record: JsonObject, logo: SupplierLogo?, removeLogo: Boolean): JsonObject
    suspend fun deleteDirectory(kind: DirectoryKind, id: String)
    suspend fun supplierProducts(id: String): List<SupplierProduct>
    suspend fun reservations(): List<WarehouseReservation>
    suspend fun releaseReservation(id: String)
    suspend fun warehouse(action: String, fields: JsonObject): JsonObject
    suspend fun requests(action: String, fields: JsonObject): JsonObject
    suspend fun sites(): JsonObject
    suspend fun calendar(action: String, fields: JsonObject): JsonObject
    suspend fun taskWorkSummary(taskId: String): TaskWorkSummary =
        throw UnsupportedOperationException("Riepilogo ore effettive non disponibile.")
    suspend fun hours(action: String, fields: JsonObject): JsonObject
    suspend fun vehicles(action: String, fields: JsonObject): JsonObject
    suspend fun reports(action: String, fields: JsonObject): JsonObject
    suspend fun internalCommunications(action: String, fields: JsonObject): JsonObject
    suspend fun registerPushToken(token: String)
    suspend fun unregisterPushToken(token: String)
}

class SupabaseAdminRepository : AdminRepository {
    private val json = Json { ignoreUnknownKeys = true }
    private val client = createSupabaseClient(BuildConfig.SUPABASE_URL, BuildConfig.SUPABASE_PUBLISHABLE_KEY) {
        install(Auth) {
            autoLoadFromStorage = true
            autoSaveToStorage = true
            alwaysAutoRefresh = true
            enableLifecycleCallbacks = true
        }
        install(Postgrest)
    }

    override suspend fun hasSession(): Boolean {
        client.auth.awaitInitialization()
        return client.auth.currentSessionOrNull() != null
    }

    override suspend fun signIn(email: String, password: String) {
        client.auth.signInWith(Email) {
            this.email = email.trim()
            this.password = password
        }
    }

    override suspend fun signOut() = client.auth.signOut(SignOutScope.LOCAL)

    override suspend fun session(): AdminUser = json.decodeFromString<SessionResponse>(request("session")).profile

    override suspend fun changePassword(password: String) {
        val email = client.auth.currentUserOrNull()?.email
            ?: throw AdminApiException(401, null, "Sessione scaduta. Accedere nuovamente.")
        val normalized = password.trim()
        request("change-own-password", buildJsonObject { put("password", normalized) })
        try {
            signIn(email, normalized)
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            throw AdminApiException(401, "PASSWORD_CHANGED_RELOGIN",
                "Password aggiornata. Accedere nuovamente con la nuova password per ripristinare la sessione.")
        }
    }

    override suspend fun users(): List<AdminUser> = json.decodeFromString<UsersResponse>(request("users-list")).users

    override suspend fun saveUser(id: String?, input: UserInput): UserSaveResult {
        val result = json.decodeFromString<SaveResponse>(request(
            if (id == null) "users-create" else "users-update",
            buildJsonObject {
                id?.let { put("id", it) }
                put("user", json.encodeToJsonElement(UserInput.serializer(), input))
            }
        ))
        return UserSaveResult(result.temporaryPassword)
    }

    override suspend fun deleteUser(id: String) {
        request("users-delete", buildJsonObject { put("id", id) })
    }

    override suspend fun setAppAccess(id: String, enabled: Boolean) {
        request("set-app-access", buildJsonObject { put("id", id); put("enabled", enabled) })
    }

    override suspend fun verificationAccess(id: String): VerificationAccess =
        json.decodeFromString(request("verification-access", buildJsonObject { put("id", id) }))

    override suspend fun setVerificationAccess(id: String, enabled: Boolean) {
        request("set-verification-access", buildJsonObject { put("id", id); put("enabled", enabled) })
    }

    override suspend fun directory(kind: DirectoryKind): DirectoryResponse =
        json.decodeFromString(request("${kind.action}-list"))

    override suspend fun saveDirectory(kind: DirectoryKind, id: String?, record: JsonObject, logo: SupplierLogo?, removeLogo: Boolean): JsonObject {
        val response = request("${kind.action}-${if (id == null) "create" else "update"}", buildJsonObject {
            id?.let { put("id", it) }
            put("record", record)
            logo?.let { put("logo", json.encodeToJsonElement(SupplierLogo.serializer(), it)) }
            put("removeLogo", removeLogo)
        })
        return json.decodeFromString<DirectorySaveResponse>(response).record
    }

    override suspend fun deleteDirectory(kind: DirectoryKind, id: String) {
        request("${kind.action}-delete", buildJsonObject { put("id", id) })
    }

    override suspend fun supplierProducts(id: String): List<SupplierProduct> =
        json.decodeFromString<ProductsResponse>(request("supplier-products", buildJsonObject { put("id", id) })).products

    override suspend fun reservations(): List<WarehouseReservation> =
        json.decodeFromString<ReservationResponse>(request("reservations-list")).records

    override suspend fun releaseReservation(id: String) {
        request("reservations-release", buildJsonObject { put("id", id) })
    }

    override suspend fun warehouse(action: String, fields: JsonObject): JsonObject =
        json.decodeFromString(request(action, fields))

    override suspend fun requests(action: String, fields: JsonObject): JsonObject =
        json.decodeFromString(request(action, fields))

    override suspend fun sites(): JsonObject = json.decodeFromString(request("sites-load"))

    override suspend fun calendar(action: String, fields: JsonObject): JsonObject =
        json.decodeFromString(request(action, fields))

    override suspend fun taskWorkSummary(taskId: String): TaskWorkSummary =
        client.postgrest.rpc("task_work_admin_summary", buildJsonObject { put("p_task_id", taskId) })
            .decodeAs<TaskWorkSummary>()

    override suspend fun hours(action: String, fields: JsonObject): JsonObject =
        json.decodeFromString(request(action, JsonObject(fields + ("attendance_consent_version" to JsonPrimitive(1)))))

    override suspend fun vehicles(action: String, fields: JsonObject): JsonObject =
        json.decodeFromString(request(action, fields))

    override suspend fun reports(action: String, fields: JsonObject): JsonObject =
        json.decodeFromString(request(action, fields))

    override suspend fun internalCommunications(action: String, fields: JsonObject): JsonObject =
        json.decodeFromString(request(action, fields))

    override suspend fun registerPushToken(token: String) {
        client.postgrest.rpc("register_admin_android_push_token", buildJsonObject { put("device_token", token) })
    }

    override suspend fun unregisterPushToken(token: String) {
        client.postgrest.rpc("unregister_admin_android_push_token", buildJsonObject { put("device_token", token) })
    }

    private suspend fun request(action: String, fields: JsonObject = buildJsonObject {}): String = withContext(Dispatchers.IO) {
        val token = client.auth.currentSessionOrNull()?.accessToken
            ?: throw AdminApiException(401, null, "Sessione scaduta. Accedere nuovamente.")
        val connection = URL(BuildConfig.API_URL).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 15_000
            connection.readTimeout = if (action == "orders-email") 75_000 else 20_000
            connection.setRequestProperty("Authorization", "Bearer $token")
            connection.setRequestProperty("Content-Type", "application/json")
            connection.doOutput = true
            val payload = JsonObject(fields + ("action" to kotlinx.serialization.json.JsonPrimitive(action)))
            connection.outputStream.use { it.write(payload.toString().toByteArray(Charsets.UTF_8)) }
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            if (status !in 200..299) {
                val error = try {
                    if (body.trimStart().startsWith("{")) json.decodeFromString<ErrorResponse>(body) else null
                } catch (_: SerializationException) {
                    throw AdminApiException(status, null, "Risposta di errore del server non valida ($status).")
                }
                if (status == 404 && error == null) throw AdminApiException(status, "ADMIN_APP_SERVICE_NOT_READY",
                    "Per accedere all'app amministratori bisogna richiedere l'abilitazione all'ufficio. Il servizio di accesso non e ancora disponibile.")
                throw AdminApiException(status, error?.code, error?.error ?: "Servizio app amministratori non disponibile ($status).")
            }
            body
        } finally {
            connection.disconnect()
        }
    }

    @Serializable private data class SessionResponse(val profile: AdminUser)
    @Serializable private data class UsersResponse(val users: List<AdminUser>)
    @Serializable private data class SaveResponse(val temporaryPassword: String? = null)
    @Serializable private data class DirectorySaveResponse(val record: JsonObject)
    @Serializable private data class ProductsResponse(val products: List<SupplierProduct>)
    @Serializable private data class ErrorResponse(val error: String, val code: String? = null)
}
