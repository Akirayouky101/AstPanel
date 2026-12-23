package it.zgimpianti.dipendenti.data

import it.zgimpianti.dipendenti.BuildConfig
import android.util.Log
import io.github.jan.supabase.annotations.SupabaseInternal
import io.github.jan.supabase.createSupabaseClient
import io.github.jan.supabase.auth.Auth
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.auth.providers.builtin.Email
import io.github.jan.supabase.postgrest.Postgrest
import io.github.jan.supabase.postgrest.exception.PostgrestRestException
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.filter.PostgrestFilterBuilder
import io.github.jan.supabase.storage.Storage
import io.github.jan.supabase.storage.storage
import io.ktor.client.plugins.HttpResponseValidator
import io.ktor.client.statement.request
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.Json
import java.text.Normalizer
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Paint as AndroidPaint
import android.graphics.RectF
import android.graphics.pdf.PdfDocument
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL

internal fun PostgrestFilterBuilder.attendanceMonth(employeeId: String, monthStart: String) {
    val start = LocalDate.parse(monthStart).withDayOfMonth(1)
    eq("user_id", employeeId)
    and {
        gte("giorno", start.toString())
        lt("giorno", start.plusMonths(1).toString())
    }
}

internal fun employeeTaskDetailsPayload(notes: String, startTime: String, endTime: String): JsonObject = buildJsonObject {
    put("note_progresso", notes)
    put("ora_inizio", startTime.takeIf(String::isNotBlank))
    put("ora_fine", endTime.takeIf(String::isNotBlank))
    put("updated_at", java.time.Instant.now().toString())
}

internal fun employeeTaskSignaturePayload(signatureDataUrl: String): JsonObject = buildJsonObject {
    put("firma_cliente", signatureDataUrl)
    put("firma_timestamp", java.time.Instant.now().toString())
}

data class EmployeeProfile(
    val id: String,
    val firstName: String,
    val lastName: String,
    val email: String,
    val phone: String,
    val photoUrl: String,
    val lunchBreakMinutes: Int,
    val role: String,
    val requiresPasswordChange: Boolean
) {
    val displayName: String
        get() = listOf(firstName, lastName).filter(String::isNotBlank).joinToString(" ")
            .ifBlank { "Dipendente" }
}

data class EmployeeTask(
    val id: String,
    val title: String,
    val description: String,
    val clientName: String,
    val clientAddress: String,
    val clientCity: String,
    val assigneeName: String,
    val teamName: String,
    val components: List<TaskComponent>,
    val status: String,
    val priority: String,
    val startDate: String?,
    val deadline: String?,
    val startTime: String,
    val endTime: String,
    val calendarDates: List<String>,
    val progress: Int,
    val progressNotes: String,
    val pdfReportUrl: String,
    val parentTaskId: String? = null,
    val schedules: List<TaskSchedule> = emptyList(),
    val assigneeNames: List<String> = emptyList(),
    val visitKind: String = ""
)

data class TaskComponent(
    val rowId: String,
    val componentId: String,
    val name: String,
    val code: String,
    val quantity: Int,
    val availableStock: Double,
    val minimumStock: Double,
    val unit: String
)

data class InventoryComponent(
    val id: String,
    val name: String,
    val code: String,
    val description: String,
    val category: String,
    val availableStock: Double,
    val minimumStock: Double,
    val unit: String,
    val unitPrice: Double
)

data class EmployeeRequest(
    val id: String,
    val type: String,
    val title: String,
    val description: String,
    val status: String,
    val startDate: String?,
    val endDate: String?,
    val response: String
)

data class EmployeeCommunication(
    val id: String,
    val title: String,
    val content: String,
    val type: String,
    val priority: String,
    val date: String,
    val isRead: Boolean,
    val isArchived: Boolean,
    val isDeleted: Boolean,
    val attachments: List<EmployeeAttachment>
)

data class EmployeeAttachment(val name: String, val url: String?)

data class EmployeeVehicle(
    val id: String,
    val name: String,
    val plate: String,
    val type: String,
    val brand: String,
    val model: String,
    val ownership: String,
    val status: String,
    val assignmentStartDate: String?,
    val assignmentStartTime: String?,
    val assignmentDestination: String?,
    val startingKilometers: String?,
    val assignmentNote: String?,
    val assignmentId: String?,
    val assignedUserId: String?,
    val assignedUserName: String?
)

data class AttendanceEntry(
    val id: String,
    val date: String,
    val type: String,
    val approvalStatus: String,
    val checkIn: String,
    val checkOut: String,
    val breakStart: String,
    val breakEnd: String,
    val breakMinutes: Int,
    val workedHours: Double,
    val startedAt: String = "",
    val endedAt: String = "",
    val shiftDate: String = date,
    val exitDate: String = "",
    val calculationVersion: Int = 1,
    val breakStartedAt: String = "",
    val breakEndedAt: String = ""
)

data class CalendarAbsence(val type: String, val endDate: String)

internal fun calendarAbsenceLabel(reason: String): String? {
    val words = Normalizer.normalize(reason, Normalizer.Form.NFD)
        .replace(Regex("\\p{M}+"), "")
        .lowercase()
        .split(Regex("[^a-z0-9]+"))
        .filter(String::isNotBlank)
    return when {
        "mutua" in words || "malattia" in words -> "Mutua"
        "permesso" in words || "permessi" in words -> "Permesso"
        "ferie" in words -> "Ferie"
        "aspettativa" in words -> "Aspettativa"
        "maternita" in words -> "Maternità"
        else -> null
    }
}

internal fun calendarAbsenceAppliesToEmployee(userIds: List<String>?, employeeId: String): Boolean =
    userIds.isNullOrEmpty() || employeeId in userIds

data class GpsCoordinates(val latitude: Double, val longitude: Double, val accuracy: Float?)

data class EmployeeKit(
    val id: String,
    val name: String,
    val code: String,
    val deliveryCode: String,
    val recipientName: String,
    val status: String
)

data class KitComponent(
    val id: String,
    val name: String,
    val code: String,
    val barcode: String,
    val quantity: Int,
    val serialRequired: Boolean,
    val expectedSerials: List<String>
)

@OptIn(SupabaseInternal::class)
object SupabaseRepository {
    internal val client = createSupabaseClient(
        supabaseUrl = BuildConfig.SUPABASE_URL,
        supabaseKey = BuildConfig.SUPABASE_PUBLISHABLE_KEY
    ) {
        if (BuildConfig.ATTENDANCE_DIAGNOSTICS) {
            httpConfig {
                HttpResponseValidator {
                    validateResponse { response ->
                        val phase = when (response.request.url.encodedPath) {
                            "/rest/v1/rpc/accept_attendance_proposal" -> "rpc:accept_attendance_proposal"
                            "/rest/v1/rpc/decide_attendance_month_shift" -> "rpc:decide_attendance_month_shift"
                            "/rest/v1/attendance_proposals" -> "lettura_proposte"
                            else -> null
                        }
                        if (phase != null) {
                            val requestId = listOf("sb-request-id", "x-request-id", "cf-ray")
                                .firstNotNullOfOrNull { response.headers[it] }
                                ?.takeIf { it.matches(Regex("[A-Za-z0-9._-]{1,128}")) } ?: "non_disponibile"
                            Log.d("AttendanceAccept", "fase=$phase utc=${java.time.Instant.now()} http=${response.status.value} richiesta=$requestId")
                        }
                    }
                }
            }
        }
        install(Auth) {
            autoLoadFromStorage = true
            autoSaveToStorage = true
            alwaysAutoRefresh = true
            enableLifecycleCallbacks = true
        }
        install(Postgrest)
        install(Storage)
    }

    suspend fun signIn(email: String, password: String): EmployeeProfile {
        client.auth.signInWith(Email) {
            this.email = email
            this.password = password
        }
        return loadEmployeeProfile()
    }

    suspend fun currentEmployee(): EmployeeProfile? {
        client.auth.awaitInitialization()
        if (client.auth.currentSessionOrNull() == null) return null
        return loadEmployeeProfile()
    }

    suspend fun hasActiveSession(): Boolean {
        client.auth.awaitInitialization()
        return client.auth.currentSessionOrNull() != null
    }

    suspend fun loadTasks(employeeId: String): List<EmployeeTask> {
        val teamIds = client.from("team_members").select(
            columns = Columns.list("team_id")
        ) {
            filter { eq("user_id", employeeId) }
        }.decodeList<JsonObject>().mapNotNull { it.text("team_id").ifBlank { null } }

        val multiTaskIds = client.from("task_assignments").select(
            columns = Columns.list("task_id")
        ) {
            filter { eq("user_id", employeeId) }
        }.decodeList<JsonObject>().mapNotNull { it.text("task_id").ifBlank { null } }

        val tasks = buildList {
            addAll(fetchTasks("assigned_user_id", listOf(employeeId)))
            if (teamIds.isNotEmpty()) addAll(fetchTasks("assigned_team_id", teamIds))
            if (multiTaskIds.isNotEmpty()) addAll(fetchTasks("id", multiTaskIds))
        }

        return withTaskAssignees(tasks.distinctBy(EmployeeTask::id))
    }

    suspend fun loadTaskInterventions(taskId: String): List<TaskIntervention> {
        val columns = "id,parent_task_id,titolo,descrizione,stato,data_inizio,scadenza,ora_inizio,ora_fine,giornate_json,visibile," +
            "assigned_user:users!tasks_assigned_user_id_fkey(nome,cognome)"
        suspend fun fetch(includeVisitKind: Boolean): List<JsonObject> = client.from("tasks").select(
            columns = Columns.raw(if (includeVisitKind) "$columns,visit_kind" else columns)
        ) {
            filter { eq("parent_task_id", taskId) }
        }.decodeList<JsonObject>()

        val rows = try {
            fetch(includeVisitKind = true)
        } catch (error: PostgrestRestException) {
            if (!isMissingVisitKindColumn(error.code, error.message.orEmpty())) throw error
            fetch(includeVisitKind = false)
        }
        val ids = rows.mapNotNull { it.text("id").ifBlank { null } }
        val assignments = if (ids.isEmpty()) emptyList() else try {
            fetchTaskAssignees(ids)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            throw IllegalStateException("Impossibile recuperare gli assegnatari degli interventi.", error)
        }
        check(assignments.all { it.text("task_id").isNotBlank() && it.text("user_id").isNotBlank() }) {
            "I dati degli assegnatari degli interventi non sono validi."
        }
        val userIds = assignments.mapNotNull { it.text("user_id").ifBlank { null } }.distinct()
        val names = if (userIds.isEmpty()) emptyMap() else try {
            fetchAssigneeNames(userIds)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            throw IllegalStateException("Impossibile recuperare i nomi degli assegnatari.", error)
        }
        check(userIds.all(names::containsKey)) { "Uno o più nomi degli assegnatari non sono disponibili." }
        check(names.values.all(String::isNotBlank)) { "Uno o più assegnatari non hanno un nome disponibile." }
        val assignedByTask = assignments.groupBy { it.text("task_id") }
        return rows.asSequence()
            .filterNot { it["visibile"]?.jsonPrimitive?.contentOrNull == "false" }
            .map { row ->
                val assignedUser = row["assigned_user"] as? JsonObject
                val directName = assignedUser?.let {
                    listOf(it.text("nome"), it.text("cognome")).filter(String::isNotBlank).joinToString(" ")
                }.orEmpty()
                val schedules = decodeTaskSchedules(
                    row["giornate_json"], row.text("data_inizio"), row.text("scadenza"),
                    row.text("ora_inizio"), row.text("ora_fine")
                )
                TaskIntervention(
                    id = row.text("id"),
                    title = row.text("titolo").ifBlank { "Intervento" },
                    visitKind = row.text("visit_kind"),
                    status = row.text("stato").ifBlank { "da_fare" },
                    note = row.text("descrizione"),
                    schedules = schedules,
                    assigneeNames = (
                        assignedByTask[row.text("id")].orEmpty().mapNotNull { names[it.text("user_id")] } +
                            listOf(directName).filter(String::isNotBlank)
                        ).distinct()
                )
            }
            .sortedWith(compareBy<TaskIntervention> { it.schedules.firstOrNull()?.date.orEmpty() }.thenBy { it.title })
            .toList()
    }

    private suspend fun withTaskAssignees(tasks: List<EmployeeTask>): List<EmployeeTask> {
        if (tasks.isEmpty()) return tasks
        val taskIds = tasks.map(EmployeeTask::id)
        val assignments = fetchTaskAssignees(taskIds)
        check(assignments.all { it.text("task_id").isNotBlank() && it.text("user_id").isNotBlank() }) {
            "I dati degli assegnatari non sono validi."
        }
        val userIds = assignments.mapNotNull { it.text("user_id").ifBlank { null } }.distinct()
        if (userIds.isEmpty()) return tasks
        val names = fetchAssigneeNames(userIds)
        check(userIds.all(names::containsKey)) { "Uno o più nomi degli assegnatari non sono disponibili." }
        check(names.values.all(String::isNotBlank)) { "Uno o più assegnatari non hanno un nome disponibile." }
        val byTask = assignments.groupBy { it.text("task_id") }
        return tasks.map { task ->
            val allNames = byTask[task.id].orEmpty().mapNotNull { names[it.text("user_id")] }
                .filter(String::isNotBlank) + listOfNotNull(task.assigneeName.takeIf(String::isNotBlank))
            task.copy(assigneeNames = allNames.distinct())
        }
    }

    private suspend fun fetchTaskAssignees(ids: List<String>): List<JsonObject> =
        ids.chunked(100).flatMap { batch ->
            client.from("task_assignments").select(columns = Columns.list("task_id", "user_id")) {
                filter { isIn("task_id", batch) }
            }.decodeList<JsonObject>()
        }

    private suspend fun fetchAssigneeNames(ids: List<String>): Map<String, String> =
        ids.chunked(100).flatMap { batch ->
            client.from("users").select(columns = Columns.list("id", "nome", "cognome")) {
                filter { isIn("id", batch) }
            }.decodeList<JsonObject>()
        }.associate { row ->
            row.text("id") to listOf(row.text("nome"), row.text("cognome"))
                .filter(String::isNotBlank).joinToString(" ")
        }

    suspend fun signOut() {
        client.auth.signOut()
    }

    suspend fun registerPushToken(token: String) {
        client.postgrest.rpc("register_android_push_token", buildJsonObject { put("device_token", token) })
    }

    suspend fun unregisterPushToken(token: String) {
        client.postgrest.rpc("unregister_android_push_token", buildJsonObject { put("device_token", token) })
    }

    private suspend fun awaitPushSession() {
        client.auth.awaitInitialization()
        check(client.auth.currentSessionOrNull() != null) { "Sessione non disponibile. Accedi nuovamente." }
    }

    suspend fun pushClientState(): JsonObject {
        awaitPushSession()
        return client.postgrest.rpc("push_client_state").decodeAs<JsonObject>()
    }

    suspend fun currentClockPushStage(): String? {
        awaitPushSession()
        val result = client.postgrest.rpc("clock_push_current").decodeAs<kotlinx.serialization.json.JsonElement>()
        return (result as? JsonObject)?.text("stage")
    }

    suspend fun clockPushAction(action: String, stage: String? = null, minutes: Int? = null) {
        awaitPushSession()
        client.postgrest.rpc("clock_push_action", buildJsonObject {
            put("action_name", action)
            put("stage_name", stage)
            put("minutes", minutes)
        })
    }

    suspend fun changeOwnPassword(password: String) = withContext(Dispatchers.IO) {
        require(password.length >= 8) { "La password deve contenere almeno 8 caratteri" }
        val token = client.auth.currentSessionOrNull()?.accessToken ?: error("Sessione scaduta. Accedi di nuovo.")
        val connection = URL("https://ast-panel.vercel.app/api/admin-users").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = 15_000
            connection.readTimeout = 15_000
            connection.setRequestProperty("Authorization", "Bearer $token")
            connection.setRequestProperty("Content-Type", "application/json")
            connection.doOutput = true
            val payload = JSONObject().put("action", "change-own-password").put("password", password).toString()
            connection.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }
            val responseCode = connection.responseCode
            val stream = if (responseCode in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            if (responseCode !in 200..299) {
                val message = runCatching { JSONObject(body).optString("error") }.getOrNull()
                error(message?.takeIf(String::isNotBlank) ?: "Cambio password non riuscito ($responseCode)")
            }
        } finally {
            connection.disconnect()
        }
    }

    suspend fun uploadProfilePhoto(employeeId: String, extension: String, bytes: ByteArray): String {
        require(bytes.isNotEmpty() && bytes.size <= 5 * 1024 * 1024) { "L'immagine deve essere inferiore a 5 MB" }
        val safeExtension = extension.lowercase().filter(Char::isLetterOrDigit).ifBlank { "jpg" }
        val path = "profile-photos/$employeeId-${System.currentTimeMillis()}.$safeExtension"
        client.storage.from("user-photos").upload(path, bytes)
        val publicUrl = client.storage.from("user-photos").publicUrl(path)
        val saved = client.from("users").update(buildJsonObject { put("foto_profilo", publicUrl) }) {
            filter { eq("id", employeeId) }
            select(Columns.list("id", "foto_profilo"))
        }.decodeList<JsonObject>().singleOrNull()
            ?: error("Foto caricata ma non salvata nel profilo. Contatta l'amministratore.")
        check(saved.text("foto_profilo") == publicUrl) { "Salvataggio della foto non confermato. Riprova." }
        return saved.text("foto_profilo")
    }

    suspend fun loadInventoryComponents(): List<InventoryComponent> =
        client.from("components").select().decodeList<JsonObject>()
            .map { row ->
                InventoryComponent(
                    id = row.text("id"),
                    name = row.text("nome"),
                    code = row.text("codice"),
                    description = row.text("descrizione"),
                    category = row.text("categoria"),
                    availableStock = row.decimal("quantita_magazzino").takeIf { it > 0.0 }
                        ?: row.decimal("quantita_disponibile"),
                    minimumStock = row.decimal("quantita_minima").takeIf { it > 0.0 }
                        ?: row.decimal("scorta_minima"),
                    unit = row.text("unita_misura").ifBlank { "pz" },
                    unitPrice = row.decimal("prezzo_unitario")
                )
            }
            .sortedWith(compareBy<InventoryComponent> { it.category.lowercase() }.thenBy { it.name.lowercase() })

    suspend fun saveTaskComponent(taskId: String, rowId: String?, componentId: String, quantity: Int) {
        require(quantity > 0) { "Inserisci una quantità valida" }
        val component = loadInventoryComponents().firstOrNull { it.id == componentId }
            ?: error("Componente non trovato in magazzino")
        require(quantity <= component.availableStock) {
            "Stock insufficiente: disponibili ${component.availableStock} ${component.unit}"
        }
        val payload = buildJsonObject {
            put("task_id", taskId)
            put("component_id", componentId)
            put("quantita", quantity)
        }
        if (rowId.isNullOrBlank()) {
            client.from("task_components").insert(payload)
        } else {
            client.from("task_components").update(payload) {
                filter { eq("id", rowId) }
            }
        }
    }

    suspend fun removeTaskComponent(rowId: String) {
        client.from("task_components").delete {
            filter { eq("id", rowId) }
        }
    }

    private suspend fun fetchTasks(column: String, values: List<String>): List<EmployeeTask> {
        val columns =
            "id,titolo,descrizione,stato,priorita,data_inizio,scadenza,ora_inizio,ora_fine,giornate_json,progresso,note_progresso,pdf_report_url,visibile,parent_task_id," +
                "client:clients(ragione_sociale,indirizzo,citta,cap)," +
                "assigned_user:users!tasks_assigned_user_id_fkey(nome,cognome)," +
                "assigned_team:teams(nome)," +
                "task_components(*,component:components(nome,codice,descrizione))"
        suspend fun fetch(includeVisitKind: Boolean): List<JsonObject> = client.from("tasks").select(
            columns = Columns.raw(if (includeVisitKind) "$columns,visit_kind" else columns)
        ) {
            filter { isIn(column, values) }
        }.decodeList<JsonObject>()
        val rows = try {
            fetch(includeVisitKind = true)
        } catch (error: PostgrestRestException) {
            if (!isMissingVisitKindColumn(error.code, error.message.orEmpty())) throw error
            fetch(includeVisitKind = false)
        }

        return rows.asSequence()
            .filterNot { it["visibile"]?.jsonPrimitive?.contentOrNull == "false" }
            .map { row ->
                val client = row["client"] as? JsonObject
                val assignedUser = row["assigned_user"] as? JsonObject
                val assignedTeam = row["assigned_team"] as? JsonObject
                val components = runCatching { row["task_components"]?.jsonArray }.getOrNull().orEmpty().mapNotNull { item ->
                    val taskComponent = item as? JsonObject ?: return@mapNotNull null
                    val component = taskComponent["component"] as? JsonObject
                    TaskComponent(
                        rowId = taskComponent.text("id"),
                        componentId = taskComponent.text("component_id"),
                        name = component?.text("nome").orEmpty().ifBlank { component?.text("descrizione").orEmpty().ifBlank { "Componente" } },
                        code = component?.text("codice").orEmpty(),
                        quantity = taskComponent["quantita"]?.jsonPrimitive?.intOrNull ?: 1,
                        availableStock = component?.decimal("quantita_magazzino")?.takeIf { it > 0.0 }
                            ?: component?.decimal("quantita_disponibile") ?: 0.0,
                        minimumStock = component?.decimal("quantita_minima")?.takeIf { it > 0.0 }
                            ?: component?.decimal("scorta_minima") ?: 0.0,
                        unit = component?.text("unita_misura").orEmpty().ifBlank { "pz" }
                    )
                }
                EmployeeTask(
                    id = row.requiredText("id"),
                    title = row.text("titolo").ifBlank { "Lavorazione" },
                    description = row.text("descrizione"),
                    clientName = client?.text("ragione_sociale").orEmpty(),
                    clientAddress = client?.text("indirizzo").orEmpty(),
                    clientCity = client?.text("citta").orEmpty(),
                    assigneeName = assignedUser?.let { listOf(it.text("nome"), it.text("cognome")).filter(String::isNotBlank).joinToString(" ") }.orEmpty(),
                    teamName = assignedTeam?.text("nome").orEmpty(),
                    components = components,
                    status = row.text("stato").ifBlank { "da_fare" },
                    priority = row.text("priorita").ifBlank { "media" },
                    startDate = row.text("data_inizio").ifBlank { null },
                    deadline = row.text("scadenza").ifBlank { null },
                    startTime = row.text("ora_inizio"),
                    endTime = row.text("ora_fine"),
                    calendarDates = calendarDates(row),
                    progress = row["progresso"]?.jsonPrimitive?.intOrNull ?: 0,
                    progressNotes = row.text("note_progresso"),
                    pdfReportUrl = row.text("pdf_report_url"),
                    parentTaskId = row.text("parent_task_id").ifBlank { null },
                    schedules = decodeTaskSchedules(
                        row["giornate_json"], row.text("data_inizio"), row.text("scadenza"),
                        row.text("ora_inizio"), row.text("ora_fine")
                    ),
                    assigneeNames = listOfNotNull(
                        assignedUser?.let { listOf(it.text("nome"), it.text("cognome")).filter(String::isNotBlank).joinToString(" ") }
                            ?.takeIf(String::isNotBlank)
                    ),
                    visitKind = row.text("visit_kind")
                )
            }
            .toList()
    }

    private suspend fun loadEmployeeProfile(): EmployeeProfile {
        val authId = client.auth.currentSessionOrNull()?.user?.id
            ?: error("Sessione non valida. Accedi di nuovo.")

        val row = client.from("users").select(
            columns = Columns.list("id", "nome", "cognome", "email", "telefono", "foto_profilo", "pausa_pranzo_minuti", "ruolo", "first_login")
        ) {
            filter {
                eq("auth_id", authId)
            }
        }.decodeList<JsonObject>().singleOrNull()
            ?: error("Profilo dipendente non trovato. Contatta l'amministratore.")

        return EmployeeProfile(
            id = row.requiredText("id"),
            firstName = row.text("nome"),
            lastName = row.text("cognome"),
            email = row.text("email"),
            phone = row.text("telefono"),
            photoUrl = row.text("foto_profilo"),
            lunchBreakMinutes = row["pausa_pranzo_minuti"]?.jsonPrimitive?.intOrNull?.takeIf { it > 0 } ?: 60,
            role = row.text("ruolo").ifBlank { "Dipendente" },
            requiresPasswordChange = row["first_login"]?.jsonPrimitive?.booleanOrNull == true
        )
    }

    suspend fun loadRequests(employeeId: String): List<EmployeeRequest> =
        client.from("requests").select(
            columns = Columns.list("id", "tipo", "titolo", "descrizione", "stato", "data_inizio", "data_fine", "risposta", "note", "created_at")
        ) {
            filter { eq("user_id", employeeId) }
            order("created_at", io.github.jan.supabase.postgrest.query.Order.DESCENDING)
        }.decodeList<JsonObject>().map { row ->
            EmployeeRequest(
                id = row.text("id"),
                type = row.text("tipo"),
                title = row.text("titolo").ifBlank { "Richiesta" },
                description = row.text("descrizione"),
                status = row.text("stato").ifBlank { "pendente" },
                startDate = row.text("data_inizio").ifBlank { null },
                endDate = row.text("data_fine").ifBlank { null },
                response = row.text("risposta").ifBlank { row.text("note") }
            )
        }

    suspend fun createRequest(employeeId: String, type: String, title: String, description: String, startDate: String, endDate: String) {
        client.from("requests").insert(buildJsonObject {
            put("user_id", employeeId)
            put("tipo", type)
            put("titolo", title)
            put("descrizione", description)
            put("data_inizio", startDate.takeIf(String::isNotBlank))
            put("data_fine", endDate.takeIf(String::isNotBlank))
            put("stato", "pendente")
            put("priorita", "normale")
        })
    }

    suspend fun loadCommunications(employee: EmployeeProfile): List<EmployeeCommunication> {
        val rows = client.from("communications").select().decodeList<JsonObject>()
        return rows.filter { row ->
            when (row.text("destinatari")) {
                "tutti", "dipendenti" -> true
                "admin" -> employee.role.lowercase() in setOf("titolare", "segreteria", "tecnico")
                "specifici" -> row.stringArray("destinatari_specifici").contains(employee.id)
                else -> false
            }
        }.map { row ->
            EmployeeCommunication(
                id = row.text("id"),
                title = row.text("titolo").ifBlank { "Comunicazione" },
                content = row.text("contenuto"),
                type = row.text("tipo"),
                priority = row.text("priorita").ifBlank { "normale" },
                date = row.text("data_invio").ifBlank { row.text("created_at") },
                isRead = row.stringArray("letta_da").contains(employee.id),
                isArchived = row.stringArray("archiviata_da").contains(employee.id),
                isDeleted = row.deletedUserIds().contains(employee.id),
                attachments = row.attachments()
            )
        }.sortedByDescending(EmployeeCommunication::date)
    }

    suspend fun setCommunicationRead(id: String, employeeId: String, read: Boolean) {
        val row = getCommunication(id)
        val readers = row.stringArray("letta_da").toMutableSet()
        if (read) readers.add(employeeId) else readers.remove(employeeId)
        updateCommunicationArray(id, "letta_da", buildJsonArray { readers.forEach { add(JsonPrimitive(it)) } })
    }

    suspend fun setCommunicationArchived(id: String, employeeId: String, archived: Boolean) {
        val row = getCommunication(id)
        val users = row.stringArray("archiviata_da").toMutableSet()
        if (archived) users.add(employeeId) else users.remove(employeeId)
        updateCommunicationArray(id, "archiviata_da", buildJsonArray { users.forEach { add(JsonPrimitive(it)) } })
    }

    suspend fun deleteCommunicationForEmployee(id: String, employeeId: String) {
        val row = getCommunication(id)
        val deletions = row["eliminata_da"]?.jsonArray?.toMutableList().orEmpty().toMutableList()
        if (row.deletedUserIds().contains(employeeId)) return
        deletions.add(buildJsonObject {
            put("user_id", employeeId)
            put("deleted_at", java.time.Instant.now().toString())
        })
        updateCommunicationArray(id, "eliminata_da", JsonArray(deletions))
    }

    suspend fun loadTodayAttendance(employeeId: String): AttendanceEntry? =
        loadOpenAttendance(employeeId).firstOrNull()

    suspend fun loadCurrentCalendarAbsence(
        employeeId: String,
        day: String = LocalDate.now(java.time.ZoneId.of("Europe/Rome")).toString()
    ): CalendarAbsence? {
        val rows = client.from("giorni_bloccati").select {
            filter {
                lte("data_inizio", day)
                gte("data_fine", day)
            }
        }.decodeList<JsonObject>()

        return rows.mapNotNull { row ->
            val type = calendarAbsenceLabel(row.text("motivo")) ?: return@mapNotNull null
            val userIds = when (val rawUserIds = row["user_ids"]) {
                null, JsonNull -> null
                is JsonArray -> rawUserIds.mapNotNull { item ->
                    runCatching { item.jsonPrimitive.contentOrNull }.getOrNull()
                }
                else -> return@mapNotNull null
            }
            if (row["user_ids"] is JsonArray && row["user_ids"]?.jsonArray?.isNotEmpty() == true && userIds.orEmpty().isEmpty()) {
                return@mapNotNull null
            }
            if (!calendarAbsenceAppliesToEmployee(userIds, employeeId)) return@mapNotNull null
            CalendarAbsence(type, row.text("data_fine"))
        }.maxByOrNull { it.endDate }
    }

    suspend fun loadOpenAttendance(employeeId: String): List<AttendanceEntry> {
        return client.from("timbrature").select {
            filter {
                eq("user_id", employeeId)
                exact("ora_uscita", null)
                neq("stato", "rejected")
            }
        }.decodeList<JsonObject>().map(::attendanceFromRow).filter { it.checkIn.isNotBlank() }
            .sortedWith(compareByDescending<AttendanceEntry> { it.shiftDate }
                .thenByDescending { it.checkIn }.thenBy { it.id })
    }

    suspend fun loadAttendance(employeeId: String, monthStart: String): List<AttendanceEntry> {
        val rows = mutableListOf<JsonObject>()
        while (true) {
            val page = client.from("timbrature_giornaliere").select {
                filter { attendanceMonth(employeeId, monthStart) }
                order("giorno", io.github.jan.supabase.postgrest.query.Order.DESCENDING)
                order("id", io.github.jan.supabase.postgrest.query.Order.DESCENDING)
                range(rows.size.toLong(), rows.size.toLong() + 499)
            }.decodeList<JsonObject>()
            rows.addAll(page)
            if (page.size < 500) break
        }
        return rows.map { row ->
            attendanceFromRow(row).copy(
                date = row.text("giorno"),
                workedHours = row["ore_giornaliere"]?.jsonPrimitive?.contentOrNull?.toDoubleOrNull() ?: 0.0
            )
        }
            .sortedWith(compareByDescending<AttendanceEntry> { it.date }
                .thenBy { it.checkIn.isBlank() }
                .thenBy { it.checkOut.isNotBlank() })
    }

    suspend fun clockIn(employeeId: String, gps: GpsCoordinates? = null) {
        loadCurrentCalendarAbsence(employeeId)?.let { absence ->
            error("Timbratura non richiesta: ${absence.type} fino al ${absence.endDate}.")
        }
        val instant = java.time.Instant.now()
        val rome = instant.atZone(java.time.ZoneId.of("Europe/Rome"))
        client.from("timbrature").insert(buildJsonObject {
            put("user_id", employeeId)
            put("data", rome.toLocalDate().toString())
            put("ingresso_at", instant.toString())
            put("calcolo_versione", 2)
            put("pausa_minuti", 0)
            put("tipo", "normale")
            put("stato", "approved")
            if (gps != null) put("posizione_gps", buildJsonObject {
                put("latitude", gps.latitude)
                put("longitude", gps.longitude)
                put("accuratezza", gps.accuracy)
                put("timestamp", java.time.Instant.now().toString())
            })
        })
    }

    suspend fun clockOut(attendanceId: String, gps: GpsCoordinates? = null) {
        updateAttendance(attendanceId) {
            put("uscita_at", java.time.Instant.now().toString())
            if (gps != null) {
                put("posizione_gps_uscita", buildJsonObject {
                    put("latitude", gps.latitude)
                    put("longitude", gps.longitude)
                    put("accuratezza", gps.accuracy)
                    put("timestamp", java.time.Instant.now().toString())
                })
                put("latitudine_uscita", gps.latitude)
                put("longitudine_uscita", gps.longitude)
            }
        }
    }

    suspend fun startBreak(attendanceId: String) {
        updateAttendance(attendanceId) {
            put("pausa_inizio_at", java.time.Instant.now().toString())
        }
    }

    suspend fun endBreak(attendanceId: String) {
        updateAttendance(attendanceId) {
            put("pausa_fine_at", java.time.Instant.now().toString())
        }
    }

    suspend fun loadVehicles(employeeId: String): List<EmployeeVehicle> {
        val vehicles = client.from("vehicles").select {
            filter { isIn("stato", listOf("disponibile", "in_uso")) }
            order("nome", io.github.jan.supabase.postgrest.query.Order.ASCENDING)
        }.decodeList<JsonObject>()
        val assignments = client.from("vehicle_assignments").select(
            columns = Columns.list(
                "id", "vehicle_id", "user_id", "stato", "data_inizio", "ora_inizio",
                "destinazione", "km_partenza", "note", "user:users(nome,cognome)"
            )
        ) {
            filter { eq("stato", "attiva") }
        }.decodeList<JsonObject>()
        val assignmentsByVehicle = assignments.associateBy { it.text("vehicle_id") }
        return vehicles.map { vehicle ->
            val assignment = assignmentsByVehicle[vehicle.text("id")]
            val user = assignment?.get("user") as? JsonObject
            EmployeeVehicle(
                id = vehicle.text("id"),
                name = vehicle.text("nome"),
                plate = vehicle.text("targa"),
                type = vehicle.text("tipo"),
                brand = vehicle.text("marca"),
                model = vehicle.text("modello"),
                ownership = vehicle.text("proprieta"),
                status = vehicle.text("stato"),
                assignmentStartDate = assignment?.text("data_inizio"),
                assignmentStartTime = assignment?.text("ora_inizio"),
                assignmentDestination = assignment?.text("destinazione"),
                startingKilometers = assignment?.text("km_partenza"),
                assignmentNote = assignment?.text("note"),
                assignmentId = assignment?.text("id"),
                assignedUserId = assignment?.text("user_id"),
                assignedUserName = user?.let { listOf(it.text("nome"), it.text("cognome")).filter(String::isNotBlank).joinToString(" ") }
            )
        }
    }

    suspend fun takeVehicle(vehicleId: String, employeeId: String, note: String) {
        val active = client.from("vehicle_assignments").select(
            columns = Columns.list("id", "vehicle_id", "note")
        ) {
            filter { eq("user_id", employeeId); eq("stato", "attiva") }
        }.decodeList<JsonObject>()
        val now = LocalTime.now().format(DateTimeFormatter.ofPattern("HH:mm:ss"))
        val today = LocalDate.now().toString()
        active.forEach { assignment ->
            client.from("vehicle_assignments").update(buildJsonObject {
                put("data_fine", today)
                put("ora_fine", now)
                put("stato", "completata")
                put("note", listOf(assignment.text("note"), "Chiuso automaticamente per nuova presa mezzo").filter(String::isNotBlank).joinToString("\n"))
            }) { filter { eq("id", assignment.text("id")) } }
            client.from("vehicles").update(buildJsonObject { put("stato", "disponibile") }) {
                filter { eq("id", assignment.text("vehicle_id")) }
            }
        }
        client.from("vehicle_assignments").insert(buildJsonObject {
            put("vehicle_id", vehicleId)
            put("user_id", employeeId)
            put("data_inizio", today)
            put("ora_inizio", now)
            put("note", note.takeIf(String::isNotBlank))
            put("stato", "attiva")
        })
        client.from("vehicles").update(buildJsonObject { put("stato", "in_uso") }) {
            filter { eq("id", vehicleId) }
        }
    }

    suspend fun finishVehicle(assignmentId: String, vehicleId: String) {
        client.from("vehicle_assignments").update(buildJsonObject {
            put("data_fine", LocalDate.now().toString())
            put("ora_fine", LocalTime.now().format(DateTimeFormatter.ofPattern("HH:mm:ss")))
            put("stato", "completata")
        }) { filter { eq("id", assignmentId) } }
        client.from("vehicles").update(buildJsonObject { put("stato", "disponibile") }) {
            filter { eq("id", vehicleId) }
        }
    }

    suspend fun changeVehicleDriver(vehicleId: String, previousAssignmentId: String, employeeId: String) {
        val now = LocalTime.now().format(DateTimeFormatter.ofPattern("HH:mm:ss"))
        val today = LocalDate.now().toString()
        client.from("vehicle_assignments").update(buildJsonObject {
            put("data_fine", today)
            put("ora_fine", now)
            put("stato", "completata")
            put("note", "Cambio autista automatico")
        }) { filter { eq("id", previousAssignmentId) } }
        client.from("vehicle_assignments").insert(buildJsonObject {
            put("vehicle_id", vehicleId)
            put("user_id", employeeId)
            put("data_inizio", today)
            put("ora_inizio", now)
            put("stato", "attiva")
            put("note", "Cambio autista")
        })
    }

    suspend fun updateTaskDetails(task: EmployeeTask, notes: String, startTime: String, endTime: String) {
        client.from("tasks").update(employeeTaskDetailsPayload(notes, startTime, endTime)) {
            filter { eq("id", task.id) }
        }
    }

    suspend fun saveTaskSignature(task: EmployeeTask, signatureDataUrl: String): String? {
        client.from("tasks").update(employeeTaskSignaturePayload(signatureDataUrl)) {
            filter { eq("id", task.id) }
        }

        return runCatching {
            val reportBytes = createTaskReportPdf(task, signatureDataUrl)
            val filename = "Lavorazione_${task.id}_${LocalDate.now()}.pdf"
            val path = "lavorazioni/${task.id}/$filename"
            client.storage.from("reports").upload(path, reportBytes) { upsert = true }
            val url = client.storage.from("reports").publicUrl(path)
            client.from("tasks").update(buildJsonObject { put("pdf_report_url", url) }) {
                filter { eq("id", task.id) }
            }
            url
        }.getOrNull()
    }

    private fun createTaskReportPdf(task: EmployeeTask, signatureDataUrl: String): ByteArray {
        val document = PdfDocument()
        val page = document.startPage(PdfDocument.PageInfo.Builder(595, 842, 1).create())
        val canvas = page.canvas
        val paint = AndroidPaint(AndroidPaint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.BLACK }
        canvas.drawColor(android.graphics.Color.WHITE)
        paint.color = android.graphics.Color.rgb(23, 107, 82)
        paint.textSize = 26f
        paint.typeface = android.graphics.Typeface.create("sans-serif", android.graphics.Typeface.BOLD)
        canvas.drawText("AST PANEL", 42f, 58f, paint)
        paint.color = android.graphics.Color.BLACK
        paint.textSize = 18f
        canvas.drawText("Report lavorazione", 42f, 96f, paint)
        paint.textSize = 14f
        paint.typeface = android.graphics.Typeface.create("sans-serif", android.graphics.Typeface.NORMAL)
        listOf(
            "Lavorazione: ${task.title.take(55)}",
            "Cliente: ${task.clientName.take(60)}",
            "Indirizzo: ${listOf(task.clientAddress, task.clientCity).filter(String::isNotBlank).joinToString(", ").take(80)}",
            "Stato: ${task.status}",
            "Scadenza: ${task.deadline.orEmpty().take(10).ifBlank { "Non specificata" }}",
            "Descrizione: ${task.description.take(110)}",
            "Note: ${task.progressNotes.take(110)}",
            "Firmato digitalmente il ${java.time.Instant.now()}"
        ).forEachIndexed { index, line -> canvas.drawText(line, 42f, (142 + index * 28).toFloat(), paint) }
        runCatching {
            val encoded = signatureDataUrl.substringAfter("base64,", signatureDataUrl)
            val bytes = Base64.decode(encoded, Base64.DEFAULT)
            val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            val resized = Bitmap.createScaledBitmap(bitmap, 470, 150, true)
            canvas.drawRect(RectF(42f, 360f, 512f, 510f), AndroidPaint().apply {
                color = android.graphics.Color.LTGRAY
                style = AndroidPaint.Style.STROKE
                strokeWidth = 1f
            })
            canvas.drawBitmap(resized, 42f, 360f, null)
            resized.recycle()
            bitmap.recycle()
        }
        paint.textSize = 10f
        paint.color = android.graphics.Color.GRAY
        canvas.drawText("Documento generato automaticamente · ID ${task.id}", 42f, 810f, paint)
        document.finishPage(page)
        return ByteArrayOutputStream().use { output ->
            document.writeTo(output)
            document.close()
            output.toByteArray()
        }
    }

    suspend fun findKit(code: String): EmployeeKit? {
        val normalized = code.trim()
        if (normalized.isBlank()) return null
        val view = client.from("v_kits_completi")
        val row = view.select { filter { eq("codice_consegna", normalized) }; limit(1) }.decodeList<JsonObject>().firstOrNull()
            ?: view.select { filter { eq("codice_kit", normalized) }; limit(1) }.decodeList<JsonObject>().firstOrNull()
            ?: (if (normalized.matches(Regex("[0-9a-fA-F-]{36}"))) {
                view.select { filter { eq("id", normalized) }; limit(1) }.decodeList<JsonObject>().firstOrNull()
            } else null)
            ?: return null
        return EmployeeKit(
            id = row.requiredText("id"),
            name = row.text("nome_kit").ifBlank { "Kit" },
            code = row.text("codice_kit"),
            deliveryCode = row.text("codice_consegna"),
            recipientName = row.text("destinatario_nome"),
            status = row.text("stato")
        )
    }

    suspend fun loadKitComponents(kitId: String): List<KitComponent> {
        val rows = client.from("kit_items").select(
            columns = Columns.raw("id,prodotto_id,quantita,seriali,components!prodotto_id(id,nome,codice,barcode,descrizione,ha_seriale)")
        ) {
            filter { eq("kit_id", kitId) }
        }.decodeList<JsonObject>()
        return rows.map { row ->
            val component = row["components"] as? JsonObject
            KitComponent(
                id = row.requiredText("id"),
                name = component?.text("nome").orEmpty().ifBlank { component?.text("descrizione").orEmpty().ifBlank { "Componente" } },
                code = component?.text("codice").orEmpty(),
                barcode = component?.text("barcode").orEmpty(),
                quantity = row["quantita"]?.jsonPrimitive?.intOrNull ?: 1,
                serialRequired = component?.get("ha_seriale")?.jsonPrimitive?.booleanOrNull == true,
                expectedSerials = runCatching { row["seriali"]?.jsonArray?.mapNotNull { it.jsonPrimitive.contentOrNull } }.getOrNull().orEmpty()
            )
        }
    }

    suspend fun confirmKitDelivery(kitId: String, employeeId: String, employeeName: String, gps: GpsCoordinates? = null) {
        client.from("kits").update(buildJsonObject {
            put("stato", "consegnato")
            put("consegnato_a", java.time.Instant.now().toString())
            put("consegnato_da_user", employeeId)
            put("consegnato_da_nome", employeeName)
            if (gps != null) {
                put("consegna_latitudine", gps.latitude)
                put("consegna_longitudine", gps.longitude)
            }
        }) { filter { eq("id", kitId) } }
    }

    private suspend fun getCommunication(id: String): JsonObject =
        client.from("communications").select {
            filter { eq("id", id) }
            limit(1)
        }.decodeList<JsonObject>().single()

    private suspend fun updateCommunicationArray(id: String, key: String, value: JsonElement) {
        client.from("communications").update(buildJsonObject { put(key, value) }) {
            filter { eq("id", id) }
        }
    }

    private suspend fun updateAttendance(id: String, block: kotlinx.serialization.json.JsonObjectBuilder.() -> Unit) {
        val values = buildJsonObject {
            block()
            put("updated_at", java.time.Instant.now().toString())
        }
        val updated = client.from("timbrature").update(values) {
            select()
            filter {
                eq("id", id)
                exact("ora_uscita", null)
                if ("pausa_inizio_at" in values) {
                    exact("pausa_inizio", null)
                    exact("pausa_fine", null)
                }
                if ("pausa_fine_at" in values) {
                    filterNot("pausa_inizio", io.github.jan.supabase.postgrest.query.filter.FilterOperator.IS, null)
                    exact("pausa_fine", null)
                }
            }
        }.decodeList<JsonObject>()
        check(updated.size == 1) { "Il turno è già stato chiuso o non è più disponibile. Aggiorna le timbrature." }
    }

    private fun attendanceFromRow(row: JsonObject): AttendanceEntry = AttendanceEntry(
        id = row.text("id"),
        date = row.text("data"),
        type = row.text("tipo").ifBlank { "normale" },
        approvalStatus = row.text("stato"),
        checkIn = row.text("ora_ingresso"),
        checkOut = row.text("ora_uscita"),
        breakStart = row.text("pausa_inizio"),
        breakEnd = row.text("pausa_fine"),
        breakMinutes = row["pausa_minuti"]?.jsonPrimitive?.intOrNull ?: 0,
        workedHours = row["ore_lavorate"]?.jsonPrimitive?.contentOrNull?.toDoubleOrNull() ?: 0.0,
        startedAt = row.text("ingresso_at"),
        endedAt = row.text("uscita_at"),
        exitDate = row.text("data_uscita"),
        calculationVersion = row["calcolo_versione"]?.jsonPrimitive?.intOrNull ?: 1,
        breakStartedAt = row.text("pausa_inizio_at"),
        breakEndedAt = row.text("pausa_fine_at")
    )

    private fun calendarDates(row: JsonObject): List<String> {
        if (row.text("visibile") == "false") return emptyList()
        return decodeTaskSchedules(
            row["giornate_json"], row.text("data_inizio"), row.text("scadenza"),
            row.text("ora_inizio"), row.text("ora_fine")
        ).map(TaskSchedule::date).distinct().sorted()
    }

    private fun JsonObject.text(key: String): String =
        this[key]?.jsonPrimitive?.contentOrNull.orEmpty()

    private fun JsonObject.decimal(key: String): Double =
        this[key]?.jsonPrimitive?.contentOrNull?.toDoubleOrNull() ?: 0.0

    private fun JsonObject.requiredText(key: String): String =
        text(key).ifBlank { error("Il profilo dipendente non contiene il campo $key.") }

    private fun JsonObject.stringArray(key: String): List<String> =
        runCatching { this[key]?.jsonArray?.mapNotNull { it.jsonPrimitive.contentOrNull } }.getOrNull().orEmpty()

    private fun JsonObject.deletedUserIds(): List<String> =
        runCatching { this["eliminata_da"]?.jsonArray?.mapNotNull { (it as? JsonObject)?.text("user_id") } }.getOrNull().orEmpty()

    private fun JsonObject.attachments(): List<EmployeeAttachment> = runCatching {
        val raw = this["allegati"] ?: return@runCatching emptyList()
        val parsed = if (raw is JsonPrimitive && raw.isString) Json.parseToJsonElement(raw.content) else raw
        parsed.jsonArray.mapNotNull { element ->
            when (element) {
                is JsonPrimitive -> element.contentOrNull?.let { EmployeeAttachment(it, null) }
                is JsonObject -> EmployeeAttachment(
                    name = element.text("name").ifBlank { element.text("filename").ifBlank { "Allegato" } },
                    url = element.text("url").ifBlank { null }
                )
                else -> null
            }
        }
    }.getOrDefault(emptyList())
}