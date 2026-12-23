package it.zgimpianti.amministratori

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.time.ZoneId

enum class AccessGate { STARTING, CHECKING, LOGIN, PASSWORD, READY, BLOCKED }
enum class AdminPage { HOME, USERS, USER_FORM, PASSWORD, DIRECTORY, DIRECTORY_FORM, SUPPLIER_PRODUCTS, RESERVATIONS, WAREHOUSE, REQUESTS, SITES, TASKS, REPORTS, INTERNAL_COMMUNICATIONS, CALENDAR, HOURS, VEHICLES }

enum class WarehouseModule(val action: String, val title: String) {
    ORDERS("orders", "Ordini fornitori"), PRODUCTS("products", "Prodotti"), KITS("kits", "Kit")
}

data class AdminState(
    val gate: AccessGate = AccessGate.STARTING,
    val page: AdminPage = AdminPage.HOME,
    val profile: AdminUser? = null,
    val users: List<AdminUser> = emptyList(),
    val editing: AdminUser? = null,
    val verification: VerificationAccess? = null,
    val verificationError: String? = null,
    val busy: Boolean = false,
    val error: String? = null,
    val notice: String? = null,
    val accessDialog: String? = null,
    val temporaryPassword: String? = null,
    val directoryKind: DirectoryKind = DirectoryKind.CLIENTS,
    val directoryRecords: List<JsonObject> = emptyList(),
    val directoryDraft: JsonObject = buildJsonObject {},
    val directoryEditingId: String? = null,
    val activeTasks: Int? = null,
    val supplierProducts: List<SupplierProduct> = emptyList(),
    val supplierLogo: SupplierLogo? = null,
    val removeSupplierLogo: Boolean = false,
    val addressCandidates: List<AddressCandidate> = emptyList(),
    val sameLegalAddress: Boolean = false,
    val reservations: List<WarehouseReservation> = emptyList(),
    val reservationToRelease: WarehouseReservation? = null,
    val warehouseModule: WarehouseModule = WarehouseModule.ORDERS,
    val warehouseData: JsonObject = buildJsonObject {},
    val warehouseMutationSucceeded: Boolean = false,
    val requestsData: JsonObject = buildJsonObject {},
    val requestsOpenId: String? = null,
    val internalOpenId: String? = null,
    val sitesData: JsonObject = buildJsonObject {},
    val tasksData: JsonObject = buildJsonObject {},
    val taskCreatePending: String = "",
    val calendarData: JsonObject = buildJsonObject {},
    val hoursData: JsonObject = buildJsonObject {},
    val hoursDataStale: Boolean = false,
    val hoursLive: JsonObject? = null,
    val hoursLiveError: String? = null,
    val vehiclesData: JsonObject = buildJsonObject {},
    val hoursStart: String = LocalDate.now(ZoneId.of("Europe/Rome")).withDayOfMonth(1).toString(),
    val hoursEnd: String = LocalDate.now(ZoneId.of("Europe/Rome")).let { it.withDayOfMonth(it.lengthOfMonth()).toString() },
    val reportsData: JsonObject = buildJsonObject {}
)

class AdminViewModel(internal val repository: AdminRepository, private val beforeSignOut: suspend () -> String? = { null }) : ViewModel() {
    private val mutableState = MutableStateFlow(AdminState())
    val state = mutableState.asStateFlow()

    init {
        perform(blockOnError = true) {
            if (repository.hasSession()) acceptSession(repository.session())
            else mutableState.update { it.copy(gate = AccessGate.LOGIN) }
        }
    }

    fun signIn(email: String, password: String) {
        if (email.isBlank() || password.isBlank()) {
            mutableState.update { it.copy(error = "Inserire email e password.") }
            return
        }
        perform(blockOnError = true) {
            repository.signIn(email, password)
            acceptSession(repository.session())
        }
    }

    fun refreshAccess(hideUntilChecked: Boolean = false) {
        if (state.value.gate !in listOf(AccessGate.READY, AccessGate.PASSWORD, AccessGate.BLOCKED)) return
        perform(blockOnError = true, showProgress = false) {
            if (hideUntilChecked && state.value.gate != AccessGate.BLOCKED) {
                mutableState.update { it.copy(gate = AccessGate.CHECKING) }
            }
            if (repository.hasSession()) acceptSession(repository.session())
            else mutableState.value = AdminState(gate = AccessGate.LOGIN)
        }
    }

    fun signOut() = perform {
        val warning = beforeSignOut()
        repository.signOut()
        mutableState.value = AdminState(gate = AccessGate.LOGIN, notice = warning)
    }

    fun openUsers() = perform {
        val users = repository.users()
        mutableState.update { it.copy(page = AdminPage.USERS, users = users, editing = null, notice = null) }
    }

    fun openWarehouse(module: WarehouseModule) = perform {
        val data = repository.warehouse("${module.action}-load", buildJsonObject {})
        mutableState.update { it.copy(page = AdminPage.WAREHOUSE, warehouseModule = module,
            warehouseData = data, warehouseMutationSucceeded = false, error = null, notice = null) }
    }

    fun runWarehouse(action: String, fields: JsonObject, onSuccess: (JsonObject) -> Unit) {
        var readResult: JsonObject? = null
        perform(afterSuccess = { readResult?.let(onSuccess) }) {
            val module = state.value.warehouseModule
            require(action.startsWith("${module.action}-")) { "Operazione non valida per questa sezione." }
            val mutation = action != "${module.action}-load" && action !in warehouseReadActions
            mutableState.update { it.copy(warehouseMutationSucceeded = false,
                notice = if (mutation || action == "${module.action}-load") null else it.notice) }
            val result = repository.warehouse(action, fields)
            if (mutation) {
                mutableState.update { it.copy(warehouseMutationSucceeded = true,
                    notice = result.text("message").ifBlank { "Operazione completata." },
                    error = result.text("warning").takeIf(String::isNotBlank)) }
            }
            if (action in warehouseReadActions) readResult = result else onSuccess(result)
            if (action == "${module.action}-load") {
                mutableState.update { it.copy(warehouseData = result) }
            } else if (mutation) {
                val data = repository.warehouse("${module.action}-load", buildJsonObject {})
                mutableState.update { it.copy(warehouseData = data) }
            }
        }
    }

    fun openReservations() = perform {
        val records = repository.reservations()
        mutableState.update { it.copy(page = AdminPage.RESERVATIONS, reservations = records,
            reservationToRelease = null, notice = null) }
    }

    fun openRequests(requestId: String? = null) = perform {
        val data = repository.requests("requests-load", buildJsonObject {})
        val missing = requestId != null && data.wkRows("requests").none { it.text("id") == requestId }
        mutableState.update { it.copy(page = AdminPage.REQUESTS, requestsData = data, requestsOpenId = requestId,
            error = null, notice = if (missing) "Richiesta non disponibile. L'elenco e stato aggiornato." else null) }
    }

    fun openSites() = perform {
        val data = repository.sites()
        mutableState.update { it.copy(page = AdminPage.SITES, sitesData = data, error = null, notice = null) }
    }

    fun openTasks() = perform {
        val data = repository.calendar("tasks-load", buildJsonObject {})
        check(listOf("users", "tasks").all { data[it] is JsonArray }) { "Risposta lavorazioni non valida." }
        mutableState.update { it.copy(page = AdminPage.TASKS, tasksData = data, error = null, notice = null) }
    }

    fun loadTaskCreateOptions(onLoaded: () -> Unit) = perform {
        val options = repository.calendar("tasks-create-options", buildJsonObject {})
        check(listOf("clients", "products", "quotes").all { options[it] is JsonArray }) { "Cataloghi lavorazioni non validi." }
        mutableState.update { it.copy(tasksData = JsonObject(it.tasksData + options)) }
        onLoaded()
    }

    fun setTaskCreatePending(value: String) {
        mutableState.update { it.copy(taskCreatePending = value) }
    }

    fun updateTask(action: String, fields: JsonObject, onSaved: () -> Unit) = perform {
        require(action in setOf("calendar-task-edit", "tasks-visibility", "tasks-status", "tasks-dates", "tasks-create"))
        val result = repository.calendar(action, fields)
        val saved = result["record"] as? JsonObject ?: error("Risposta lavorazione non valida.")
        val id = fields.text("id")
        check(id.isNotBlank() && saved.text("id") == id) { "Risposta lavorazione non valida." }
        mutableState.update { current ->
            val existing = current.tasksData.wkRows("tasks")
            var tasks = existing.map { task ->
                if (task.text("id") == id) JsonObject(task + saved) else task
            }
            if (action == "tasks-create" && existing.none { it.text("id") == id }) {
                val payload = fields["data"] as? JsonObject ?: error("Dati lavorazione non validi.")
                val client = current.tasksData.wkRows("clients").firstOrNull { it.text("id") == payload.text("cliente_id") }
                val products = current.tasksData.wkRows("products").associateBy { it.text("id") }
                val materials = payload.wkRows("materiali").map { line ->
                    JsonObject(line + ("components" to (products[line.text("component_id")] ?: JsonNull)))
                }
                val local = JsonObject(saved + mapOf(
                    "clients" to (client ?: JsonNull),
                    "assigned_ids" to (payload["dipendenti"] ?: JsonArray(emptyList())),
                    "materials" to JsonArray(materials)
                ))
                tasks = listOf(local) + tasks
            }
            current.copy(tasksData = JsonObject(current.tasksData + ("tasks" to JsonArray(tasks))),
                notice = result.text("message"))
        }
        onSaved()
        val data = repository.calendar("tasks-load", buildJsonObject {})
        check(listOf("users", "tasks").all { data[it] is JsonArray }) { "Risposta lavorazioni non valida." }
        mutableState.update { it.copy(tasksData = data) }
    }

    fun openCalendar() = perform {
        val data = repository.calendar("calendar-load", buildJsonObject {})
        check(listOf("blocks", "users", "tasks").all { data[it] is JsonArray }) { "Risposta calendario non valida." }
        mutableState.update { it.copy(page = AdminPage.CALENDAR, calendarData = data, error = null, notice = null) }
    }

    fun prepareCalendarTaskCreation(onLoaded: () -> Unit) = perform {
        val tasks = repository.calendar("tasks-load", buildJsonObject {})
        val options = repository.calendar("tasks-create-options", buildJsonObject {})
        check(listOf("users", "tasks").all { tasks[it] is JsonArray } &&
            listOf("clients", "products", "quotes").all { options[it] is JsonArray }) {
            "Dati lavorazioni non validi."
        }
        mutableState.update { it.copy(tasksData = JsonObject(tasks + options)) }
        onLoaded()
    }

    fun createCalendarTask(action: String, fields: JsonObject, onSaved: () -> Unit) = perform {
        require(action == "tasks-create")
        val result = repository.calendar(action, fields)
        val saved = result["record"] as? JsonObject ?: error("Risposta lavorazione non valida.")
        val id = fields.text("id")
        check(id.isNotBlank() && saved.text("id") == id) { "Risposta lavorazione non valida." }
        val payload = fields["data"] as? JsonObject ?: error("Dati lavorazione non validi.")
        mutableState.update { current ->
            val client = current.tasksData.wkRows("clients").firstOrNull { it.text("id") == payload.text("cliente_id") }
            val local = JsonObject(saved + mapOf(
                "clients" to (client ?: JsonNull),
                "assigned_ids" to (payload["dipendenti"] ?: JsonArray(emptyList()))
            ))
            val tasks = current.calendarData.wkRows("tasks").filterNot { it.text("id") == id } + local
            current.copy(calendarData = JsonObject(current.calendarData + ("tasks" to JsonArray(tasks))),
                notice = result.text("message"))
        }
        onSaved()
        val data = repository.calendar("calendar-load", buildJsonObject {})
        check(listOf("blocks", "users", "tasks").all { data[it] is JsonArray }) { "Risposta calendario non valida." }
        mutableState.update { it.copy(calendarData = data) }
    }

    fun runCalendar(action: String, fields: JsonObject, onSaved: () -> Unit) = perform {
        require(action in setOf("calendar-block-create", "calendar-block-delete", "calendar-task-edit"))
        val result = repository.calendar(action, fields)
        val saved = result["record"] as? JsonObject
        val savedId = if (action != "calendar-block-delete")
            saved?.text("id").orEmpty() else result.text("id")
        check(savedId.isNotBlank() && (action == "calendar-block-create" || savedId == fields.text("id"))) {
            "Risposta calendario non valida."
        }
        mutableState.update { current ->
            val data = if (action == "calendar-task-edit") {
                val tasks = current.calendarData.wkRows("tasks").map { task ->
                    if (task.text("id") != savedId) task
                    else JsonObject(task + checkNotNull(saved))
                }
                JsonObject(current.calendarData + ("tasks" to JsonArray(tasks)))
            } else {
                val blocks = current.calendarData.wkRows("blocks").filterNot { it.text("id") == savedId } +
                    if (action == "calendar-block-create") listOf(checkNotNull(saved)) else emptyList()
                JsonObject(current.calendarData + ("blocks" to JsonArray(blocks)))
            }
            current.copy(calendarData = data, notice = result.text("message"))
        }
        onSaved()
        val data = repository.calendar("calendar-load", buildJsonObject {})
        check(listOf("blocks", "users", "tasks").all { data[it] is JsonArray }) { "Risposta calendario non valida." }
        mutableState.update { it.copy(calendarData = data) }
    }

    fun openReports() = perform {
        val data = repository.reports("reports-load", buildJsonObject {})
        mutableState.update { it.copy(page = AdminPage.REPORTS, reportsData = data, error = null, notice = null) }
    }

    fun openHours(start: String = state.value.hoursStart, end: String = state.value.hoursEnd) = perform {
        val data = repository.hours("hours-load", buildJsonObject { put("start", start); put("end", end) })
        check(listOf("records", "daily", "pending", "users").all { data[it] is JsonArray }) { "Risposta orari non valida." }
        mutableState.update { it.copy(page = AdminPage.HOURS, hoursData = data, hoursStart = start, hoursEnd = end,
            hoursDataStale = false, hoursLive = if (it.page == AdminPage.HOURS) it.hoursLive else null, error = null, notice = null) }
    }

    fun refreshHoursLive(): Boolean {
        val current = state.value
        if (current.busy || current.gate != AccessGate.READY || current.page != AdminPage.HOURS) return false
        perform(showProgress = false) {
            mutableState.update { it.copy(hoursLive = null) }
            try {
                val data = repository.hours("hours-live", buildJsonObject {})
                val employees = data["employees"] as? JsonArray ?: error("Risposta stato live non valida.")
                check(employees.all { it is JsonObject && it["user"] is JsonObject } &&
                    data.text("updated_at").isNotBlank()) { "Risposta stato live non valida." }
                mutableState.update {
                    if (it.page == AdminPage.HOURS) it.copy(hoursLive = data,
                        error = if (it.hoursLiveError != null && it.error == it.hoursLiveError) null else it.error,
                        hoursLiveError = null) else it
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                mutableState.update { it.copy(hoursLiveError = readableError(error)) }
                throw error
            }
        }
        return true
    }

    fun openVehicles() = perform {
        val data = repository.vehicles("vehicles-load", buildJsonObject {})
        check(listOf("vehicles", "assignments", "users").all { data[it] is JsonArray }) { "Risposta mezzi non valida." }
        mutableState.update { it.copy(page = AdminPage.VEHICLES, vehiclesData = data, error = null, notice = null) }
    }

    fun vehicleDetails(id: String, onLoaded: (JsonObject) -> Unit) = perform {
        val data = repository.vehicles("vehicles-detail", buildJsonObject { put("id", id) })
        check(listOf("maintenance", "deadlines", "documents").all { data[it] is JsonArray }) { "Risposta dettaglio mezzo non valida." }
        onLoaded(data)
    }

    fun addVehicleMaintenance(fields: JsonObject, onSaved: (JsonObject) -> Unit, onRefreshed: (JsonObject) -> Unit) = perform {
        val result = repository.vehicles("vehicles-add-maintenance", fields)
        val saved = result["record"] as? JsonObject ?: error("Risposta manutenzione non valida.")
        check(saved.text("id") == fields.text("id") && saved.text("vehicle_id") == fields.text("vehicle_id")) { "Risposta manutenzione non valida." }
        mutableState.update { it.copy(notice = result.text("message")) }
        onSaved(saved)
        val refreshed = repository.vehicles("vehicles-detail", buildJsonObject { put("id", fields.text("vehicle_id")) })
        check(listOf("maintenance", "deadlines", "documents").all { refreshed[it] is JsonArray }) { "Risposta dettaglio mezzo non valida." }
        onRefreshed(refreshed)
    }

    fun openVehicleDocument(context: Context, vehicleId: String, documentId: String) = perform {
        val (bytes, type) = AdminVehicleFiles(repository).read(vehicleId, documentId)
        val extension = when (type) {
            "application/pdf" -> "pdf"
            "image/jpeg" -> "jpg"
            "image/png" -> "png"
            "image/gif" -> "gif"
            "image/webp" -> "webp"
            else -> error("Formato documento non valido.")
        }
        openCachedAttachment(context, bytes, extension, type)
    }

    fun saveVehicle(fields: JsonObject, onSaved: () -> Unit) = perform {
        val result = repository.vehicles("vehicles-save", fields)
        val saved = result["record"] as? JsonObject ?: error("Risposta mezzo non valida.")
        check(saved.text("id") == fields.text("id")) { "Risposta mezzo non valida." }
        mutableState.update { current ->
            val rows = current.vehiclesData.wkRows("vehicles").filterNot { it.text("id") == saved.text("id") } + saved
            current.copy(vehiclesData = JsonObject(current.vehiclesData + ("vehicles" to JsonArray(rows))), notice = result.text("message"))
        }
        onSaved()
        val refreshed = repository.vehicles("vehicles-load", buildJsonObject {})
        check(listOf("vehicles", "assignments", "users").all { refreshed[it] is JsonArray }) { "Risposta mezzi non valida." }
        mutableState.update { it.copy(vehiclesData = refreshed) }
    }

    fun completeVehicleAssignment(assignment: JsonObject, onSaved: () -> Unit) = perform {
        val id = assignment.text("id")
        val result = repository.vehicles("vehicles-complete-assignment", buildJsonObject {
            put("id", id); put("expected_updated_at", assignment["updated_at"] ?: JsonNull)
        })
        val saved = result["record"] as? JsonObject ?: error("Risposta assegnazione non valida.")
        check(saved.text("id") == id && saved.text("stato") == "completata") { "Risposta assegnazione non valida." }
        mutableState.update { current ->
            val rows = current.vehiclesData.wkRows("assignments").map { if (it.text("id") == id) saved else it }
            current.copy(vehiclesData = JsonObject(current.vehiclesData + ("assignments" to JsonArray(rows))), notice = result.text("message"))
        }
        onSaved()
        val refreshed = repository.vehicles("vehicles-load", buildJsonObject {})
        check(listOf("vehicles", "assignments", "users").all { refreshed[it] is JsonArray }) { "Risposta mezzi non valida." }
        mutableState.update { it.copy(vehiclesData = refreshed) }
    }

    fun editVehicleAssignment(fields: JsonObject, onSaved: () -> Unit) = perform {
        val result = repository.vehicles("vehicles-edit-assignment", fields)
        val saved = result["record"] as? JsonObject ?: error("Risposta assegnazione non valida.")
        check(saved.text("id") == fields.text("id")) { "Risposta assegnazione non valida." }
        mutableState.update { current ->
            val rows = current.vehiclesData.wkRows("assignments").map { if (it.text("id") == saved.text("id")) saved else it }
            current.copy(vehiclesData = JsonObject(current.vehiclesData + ("assignments" to JsonArray(rows))), notice = result.text("message"))
        }
        onSaved()
        val refreshed = repository.vehicles("vehicles-load", buildJsonObject {})
        check(listOf("vehicles", "assignments", "users").all { refreshed[it] is JsonArray }) { "Risposta mezzi non valida." }
        mutableState.update { it.copy(vehiclesData = refreshed) }
    }

    fun decideHours(record: JsonObject, decision: String, reason: String, onSaved: () -> Unit) = perform {
        val result = repository.hours("hours-decide", buildJsonObject {
            put("id", record.text("id")); put("decision", decision); put("reason", reason)
            put("expected_updated_at", record["updated_at"] ?: JsonNull)
        })
        check(result.text("proposal_id").isNotBlank()) { "Risposta del server non valida." }
        mutableState.update { it.copy(hoursDataStale = true, notice = result.text("message")) }
        onSaved()
        val current = state.value
        val refreshed = repository.hours("hours-load", buildJsonObject { put("start", current.hoursStart); put("end", current.hoursEnd) })
        check(listOf("records", "daily", "pending", "users").all { refreshed[it] is JsonArray }) { "Risposta orari non valida." }
        mutableState.update { it.copy(hoursData = refreshed, hoursDataStale = false) }
    }

    fun createHours(fields: JsonObject, onSaved: () -> Unit) = perform {
        val result = repository.hours("hours-create", fields)
        check(result.text("proposal_id").isNotBlank()) { "Risposta del server non valida." }
        mutableState.update { it.copy(notice = result.text("message")) }
        onSaved()
        val current = state.value
        val refreshed = repository.hours("hours-load", buildJsonObject { put("start", current.hoursStart); put("end", current.hoursEnd) })
        check(listOf("records", "daily", "pending", "users").all { refreshed[it] is JsonArray }) { "Risposta orari non valida." }
        mutableState.update { it.copy(hoursData = refreshed, hoursDataStale = false) }
    }

    fun editHours(fields: JsonObject, onSaved: () -> Unit) = perform {
        val result = repository.hours("hours-edit", fields)
        check(result.text("proposal_id").isNotBlank()) { "Risposta del server non valida." }
        mutableState.update { it.copy(hoursDataStale = true, notice = result.text("message")) }
        onSaved()
        val current = state.value
        val refreshed = repository.hours("hours-load", buildJsonObject { put("start", current.hoursStart); put("end", current.hoursEnd) })
        check(listOf("records", "daily", "pending", "users").all { refreshed[it] is JsonArray }) { "Risposta orari non valida." }
        mutableState.update { it.copy(hoursData = refreshed, hoursDataStale = false) }
    }

    fun historyHours(record: JsonObject, onLoaded: (JsonArray) -> Unit) = perform {
        val result = repository.hours("hours-history", buildJsonObject { put("id", record.text("id")) })
        val changes = result["changes"] as? JsonArray ?: error("Risposta storico non valida.")
        check(changes.all { it is JsonObject }) { "Risposta storico non valida." }
        onLoaded(changes)
    }

    fun deleteHours(record: JsonObject, reason: String, onDeleted: () -> Unit) = perform {
        val id = record.text("id")
        val result = repository.hours("hours-delete", buildJsonObject {
            put("id", id)
            put("expected_updated_at", record["updated_at"] ?: JsonNull)
            put("reason", reason)
        })
        check(result.text("proposal_id").isNotBlank()) { "Risposta del server non valida." }
        mutableState.update { it.copy(hoursDataStale = true, notice = result.text("message")) }
        onDeleted()
        val current = state.value
        val refreshed = repository.hours("hours-load", buildJsonObject { put("start", current.hoursStart); put("end", current.hoursEnd) })
        check(listOf("records", "daily", "pending", "users").all { refreshed[it] is JsonArray }) { "Risposta orari non valida." }
        mutableState.update { it.copy(hoursData = refreshed, hoursDataStale = false) }
    }

    fun openInternalCommunications(threadId: String? = null) = perform {
        val response = repository.internalCommunications("internal-threads", buildJsonObject {})
        check(response["result"] is JsonArray) { "Risposta delle comunicazioni non valida." }
        mutableState.update { it.copy(page = AdminPage.INTERNAL_COMMUNICATIONS, internalOpenId = threadId, error = null, notice = null) }
    }

    fun saveReport(record: JsonObject, original: JsonObject?, onSaved: (JsonObject) -> Unit) = perform {
        val fields = buildJsonObject {
            put("record", record)
            original?.let { put("id", it.text("id")); put("expected_updated_at", it.text("updated_at")) }
        }
        val result = repository.reports(if (original == null) "reports-create" else "reports-update", fields)
        val saved = result["record"] as? JsonObject ?: error("Risposta del server non valida.")
        mutableState.update { current ->
            val records = current.reportsData.wkRows("reports").filterNot { it.text("id") == saved.text("id") }
            current.copy(reportsData = JsonObject(current.reportsData + ("reports" to JsonArray(listOf(saved) + records))),
                notice = result.text("message"))
        }
        onSaved(saved)
        val data = repository.reports("reports-load", buildJsonObject {})
        mutableState.update { it.copy(reportsData = data) }
    }

    fun deleteReport(record: JsonObject, onDeleted: () -> Unit) = perform {
        val result = repository.reports("reports-delete", buildJsonObject {
            put("id", record.text("id"))
            put("expected_updated_at", record.text("updated_at"))
        })
        if (result.text("id") != record.text("id")) error("Risposta del server non valida.")
        mutableState.update { current ->
            val records = current.reportsData.wkRows("reports").filterNot { it.text("id") == record.text("id") }
            current.copy(reportsData = JsonObject(current.reportsData + ("reports" to JsonArray(records))),
                notice = result.text("message"))
        }
        onDeleted()
    }

    fun createReportClient(record: JsonObject, onSaved: (JsonObject) -> Unit) = perform {
        val saved = repository.saveDirectory(DirectoryKind.CLIENTS, null, record, null, false)
        mutableState.update { current ->
            val clients = current.reportsData.wkRows("clients") + saved
            current.copy(reportsData = JsonObject(current.reportsData + ("clients" to JsonArray(clients))),
                notice = "Cliente creato e collegato.")
        }
        onSaved(saved)
    }

    fun decideRequest(record: JsonObject, decision: String, note: String, onSaved: () -> Unit) = perform {
        require(decision in listOf("approvata", "rifiutata")) { "Decisione non valida." }
        val result = repository.requests("requests-decide", buildJsonObject {
            put("id", record.text("id"))
            put("expected_state", record.text("stato"))
            put("expected_updated_at", record["updated_at"] ?: JsonNull)
            put("decision", decision)
            put("note", note)
        })
        val updated = result["record"] as? JsonObject ?: error("Risposta del server non valida.")
        mutableState.update { current ->
            val records = current.requestsData.wkRows("requests").map { if (it.text("id") == updated.text("id")) updated else it }
            current.copy(requestsData = JsonObject(current.requestsData + ("requests" to JsonArray(records))),
                notice = result.text("message").ifBlank { "Richiesta aggiornata." })
        }
        onSaved()
        val data = repository.requests("requests-load", buildJsonObject {})
        mutableState.update { it.copy(requestsData = data) }
    }

    fun confirmReservationRelease(record: WarehouseReservation) {
        if (state.value.busy || state.value.gate != AccessGate.READY || record.status != "attivo") return
        mutableState.update { it.copy(reservationToRelease = record, error = null, notice = null) }
    }

    fun dismissReservationRelease() {
        if (!state.value.busy) mutableState.update { it.copy(reservationToRelease = null, error = null) }
    }

    fun releaseReservation() {
        val record = state.value.reservationToRelease ?: return
        perform {
            repository.releaseReservation(record.id)
            // Conserva l'esito anche se la rilettura successiva non riesce.
            mutableState.update { current ->
                current.copy(reservationToRelease = null,
                    reservations = current.reservations.map { if (it.id == record.id) it.copy(status = "annullato") else it },
                    notice = "Impegno liberato. La quantita non e piu riservata; la giacenza fisica non cambia.")
            }
            val records = repository.reservations()
            mutableState.update { it.copy(reservations = records) }
        }
    }

    fun openDirectory(kind: DirectoryKind) = perform {
        val response = repository.directory(kind)
        mutableState.update { it.copy(page = AdminPage.DIRECTORY, directoryKind = kind,
            directoryRecords = response.records, activeTasks = response.activeTasks,
            directoryDraft = buildJsonObject {}, directoryEditingId = null, supplierLogo = null,
            supplierProducts = emptyList(), notice = null) }
    }

    fun editDirectory(record: JsonObject?) {
        if (state.value.busy) return
        val kind = state.value.directoryKind
        val draft = record ?: buildJsonObject {
            if (kind == DirectoryKind.CLIENTS) put("tipo_cliente", "azienda")
            else { put("attivo", true); put("giorni_consegna", 7) }
        }
        val sameAddress = draft.text("indirizzo").isNotBlank() &&
            listOf("indirizzo", "citta", "provincia", "cap").all { draft.text(it) == draft.text("sede_legale_$it") }
        mutableState.update { it.copy(page = AdminPage.DIRECTORY_FORM, directoryDraft = draft,
            directoryEditingId = record?.text("id"), supplierLogo = null, removeSupplierLogo = false,
            sameLegalAddress = sameAddress, addressCandidates = emptyList(), error = null, notice = null) }
    }

    fun updateDirectoryField(key: String, value: String) {
        if (state.value.busy) return
        mutableState.update {
            var draft = it.directoryDraft.withText(key, value)
            if (key == "tipo_cliente") {
                draft = JsonObject(draft + listOf("amministratore_id", "azienda_id", "comune_id").associateWith { JsonNull })
            }
            if (it.sameLegalAddress && key in listOf("indirizzo", "citta", "provincia", "cap")) {
                draft = draft.withText("sede_legale_$key", value)
            }
            it.copy(directoryDraft = draft)
        }
    }

    fun setSupplierActive(active: Boolean) {
        if (!state.value.busy) mutableState.update { it.copy(directoryDraft = JsonObject(it.directoryDraft + ("attivo" to JsonPrimitive(active)))) }
    }

    fun sameLegalAddress(same: Boolean) {
        if (state.value.busy) return
        mutableState.update {
            var draft = it.directoryDraft
            if (same) for (key in listOf("indirizzo", "citta", "provincia", "cap"))
                draft = draft.withText("sede_legale_$key", draft.text(key))
            it.copy(sameLegalAddress = same, directoryDraft = draft)
        }
    }

    fun linkDirectory(key: String, related: JsonObject?) {
        if (state.value.busy) return
        mutableState.update {
            var draft = it.directoryDraft.withText(key, related?.text("id").orEmpty())
            fun copy(source: String, target: String = source, onlyIfEmpty: Boolean = false) {
                if (!onlyIfEmpty || draft.text(target).isBlank()) draft = draft.withText(target, related?.text(source).orEmpty())
            }
            when (key) {
                "amministratore_id" -> for (field in listOf("nome", "cognome", "telefono", "email", "pec")) copy(field, "${field}_amministratore")
                "comune_id" -> for (field in listOf("telefono", "email", "pec")) copy(field)
                "azienda_id" -> if (related != null) {
                    for (field in listOf("indirizzo", "citta", "provincia", "cap")) copy(field, "sede_legale_$field", true)
                    for (field in listOf("pec", "partita_iva", "codice_fiscale")) copy(field, onlyIfEmpty = true)
                    copy("telefono", "telefono_referente", true)
                }
            }
            it.copy(directoryDraft = draft, sameLegalAddress = if (key == "azienda_id") false else it.sameLegalAddress)
        }
    }

    fun selectLogo(load: suspend () -> SupplierLogo) = perform {
        val logo = load()
        mutableState.update { it.copy(supplierLogo = logo, removeSupplierLogo = false) }
    }

    fun removeLogo() {
        if (!state.value.busy) mutableState.update { it.copy(supplierLogo = null, removeSupplierLogo = true) }
    }

    fun searchAddress(resolve: suspend (String) -> List<AddressCandidate>) = perform {
        val draft = state.value.directoryDraft
        val query = listOf("indirizzo", "cap", "citta", "provincia").map { draft.text(it) }.filter { it.isNotBlank() }.joinToString(", ")
        if (query.isBlank()) throw IllegalArgumentException("Inserire prima un indirizzo da cercare.")
        val candidates = resolve(query)
        if (candidates.isEmpty()) throw IllegalArgumentException("Nessun indirizzo trovato. Inserire le coordinate o scegliere il punto sulla mappa.")
        mutableState.update { it.copy(addressCandidates = candidates) }
    }

    fun dismissAddresses() { mutableState.update { it.copy(addressCandidates = emptyList()) } }

    fun selectAddress(address: AddressCandidate) {
        if (state.value.busy) return
        updateDirectoryField("indirizzo", address.street)
        updateDirectoryField("citta", address.city)
        if (address.province.isNotBlank()) updateDirectoryField("provincia", address.province)
        updateDirectoryField("cap", address.postalCode)
        setCoordinates(address.latitude, address.longitude)
        dismissAddresses()
        mutableState.update { it.copy(notice = "Indirizzo selezionato. Verificare civico e sigla della provincia prima di salvare.") }
    }

    fun setCoordinates(latitude: Double, longitude: Double) {
        if (state.value.busy) return
        mutableState.update { it.copy(directoryDraft = it.directoryDraft.withText("latitudine", latitude.toString()).withText("longitudine", longitude.toString())) }
    }

    fun saveDirectory() {
        val snapshot = state.value
        directoryValidation(snapshot.directoryKind, snapshot.directoryDraft)?.let { message ->
            mutableState.update { it.copy(error = message) }
            return
        }
        perform {
            val saved = repository.saveDirectory(snapshot.directoryKind, snapshot.directoryEditingId,
                directoryPayload(snapshot.directoryKind, snapshot.directoryDraft), snapshot.supplierLogo, snapshot.removeSupplierLogo)
            mutableState.update {
                it.copy(page = AdminPage.DIRECTORY, directoryRecords =
                    (it.directoryRecords.filterNot { row -> row.text("id") == saved.text("id") } + saved)
                        .sortedBy { row -> row.displayName().lowercase() },
                    directoryEditingId = null, directoryDraft = buildJsonObject {}, supplierLogo = null,
                    notice = "Anagrafica salvata.")
            }
        }
    }

    fun deleteDirectory() {
        val snapshot = state.value
        val id = snapshot.directoryEditingId ?: return
        perform {
            repository.deleteDirectory(snapshot.directoryKind, id)
            mutableState.update { it.copy(page = AdminPage.DIRECTORY,
                directoryRecords = it.directoryRecords.filterNot { row -> row.text("id") == id },
                directoryEditingId = null, directoryDraft = buildJsonObject {}, supplierLogo = null,
                notice = "Anagrafica eliminata.") }
        }
    }

    fun openSupplierProducts() = perform {
        val id = state.value.directoryEditingId ?: throw IllegalArgumentException("Salvare prima il fornitore.")
        val products = repository.supplierProducts(id)
        mutableState.update { it.copy(page = AdminPage.SUPPLIER_PRODUCTS, supplierProducts = products) }
    }

    fun exportUsers(write: suspend (String) -> Unit) {
        if (state.value.busy || state.value.gate != AccessGate.READY) {
            mutableState.update { it.copy(error = "Attendere la verifica dell'accesso, poi riprovare l'esportazione.") }
            return
        }
        perform {
            val profile = repository.session()
            acceptSession(profile)
            if (profile.firstLogin) throw AdminApiException(403, "PASSWORD_CHANGE_REQUIRED", "Cambiare prima la password.")
            val users = repository.users()
            write(usersCsv(users))
            mutableState.update { it.copy(notice = "Esportazione CSV completata.") }
        }
    }

    fun exportHours(start: String, end: String, search: String, type: String, status: String,
                    successMessage: String = "Esportazione CSV completata.", write: suspend (String) -> Unit) {
        val snapshot = state.value
        if (snapshot.busy || snapshot.gate != AccessGate.READY || snapshot.page != AdminPage.HOURS ||
            snapshot.hoursStart != start || snapshot.hoursEnd != end) {
            mutableState.update { it.copy(error = "Attendere la verifica dell'accesso, poi riprovare l'esportazione.") }
            return
        }
        perform {
            mutableState.update { it.copy(notice = null) }
            val result = repository.hours("hours-export", buildJsonObject {
                put("start", start); put("end", end)
            })
            val rows = (result["rows"] as? JsonArray)?.map { it as? JsonObject ?: error("Timbratura non valida.") }
                ?: error("Risposta esportazione non valida.")
            val users = (result["users"] as? JsonArray)?.map { it as? JsonObject ?: error("Utente non valido.") }
                ?: error("Risposta esportazione non valida.")
            check(rows.all { row -> users.any { it.text("id") == row.text("user_id") } }) {
                "Dipendente non disponibile per l'esportazione."
            }
            write(hoursCsv(rows, users, search, type, status))
            mutableState.update { it.copy(notice = successMessage) }
        }
    }

    fun editUser(user: AdminUser?) {
        if (state.value.busy) return
        mutableState.update {
            it.copy(page = AdminPage.USER_FORM, editing = user, verification = null, verificationError = null, error = null, notice = null)
        }
        if (user == null || user.ruolo == "esterno") return
        perform {
            try {
                val access = repository.verificationAccess(user.id)
                mutableState.update { it.copy(verification = access) }
            } catch (error: AdminApiException) {
                if (error.status == 401 || error.code == "ADMIN_APP_ACCESS_DENIED") throw error
                mutableState.update { it.copy(verificationError = error.message) }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                mutableState.update { it.copy(verificationError = readableError(error)) }
            }
        }
    }

    fun saveUser(input: UserInput) {
        val editing = state.value.editing
        input.validationError(editing != null)?.let { message ->
            mutableState.update { it.copy(error = message) }
            return
        }
        perform {
            val result = repository.saveUser(editing?.id, input)
            if (editing?.id == state.value.profile?.id &&
                (input.email.trim() != editing?.email || input.password.isNotEmpty())) {
                mutableState.value = AdminState(gate = AccessGate.LOGIN, busy = true,
                    notice = "Credenziali aggiornate. Accedere nuovamente con email e password aggiornate.")
                return@perform
            }
            // Conserva l'esito anche se il successivo aggiornamento della lista fallisce.
            mutableState.update {
                it.copy(page = AdminPage.USERS, editing = null, verification = null,
                    notice = "Utente salvato.", temporaryPassword = result.temporaryPassword)
            }
            acceptSession(repository.session())
            val users = repository.users()
            mutableState.update { it.copy(users = users) }
        }
    }

    fun deleteUser(user: AdminUser) = perform {
        repository.deleteUser(user.id)
        mutableState.update { it.copy(page = AdminPage.USERS, editing = null,
            users = it.users.filterNot { row -> row.id == user.id }, notice = "Utente eliminato.") }
        val users = repository.users()
        mutableState.update { it.copy(users = users) }
    }

    fun setAppAccess(user: AdminUser, enabled: Boolean) = perform {
        repository.setAppAccess(user.id, enabled)
        mutableState.update { current ->
            current.copy(
                editing = current.editing?.copy(appEnabled = enabled),
                users = current.users.map { if (it.id == user.id) it.copy(appEnabled = enabled) else it },
                notice = if (enabled) "App amministratori abilitata." else "Accesso app amministratori revocato."
            )
        }
        acceptSession(repository.session())
    }

    fun setVerificationAccess(user: AdminUser, enabled: Boolean) = perform {
        repository.setVerificationAccess(user.id, enabled)
        mutableState.update { it.copy(verification = VerificationAccess(true, enabled), notice = "Abilitazione Verifiche salvata.") }
    }

    fun openPassword() {
        if (!state.value.busy) mutableState.update { it.copy(page = AdminPage.PASSWORD, error = null, notice = null) }
    }

    fun changePassword(password: String, confirmation: String) {
        if (password.length < 8 || password != confirmation) {
            mutableState.update { it.copy(error = "Inserire almeno 8 caratteri e una conferma identica.") }
            return
        }
        perform {
            repository.changePassword(password)
            acceptSession(repository.session())
            mutableState.update { it.copy(page = AdminPage.HOME, notice = "Password aggiornata.") }
        }
    }

    fun back() {
        if (state.value.busy) return
        mutableState.update {
            it.copy(page = when (it.page) {
                AdminPage.USER_FORM -> AdminPage.USERS
                AdminPage.DIRECTORY_FORM -> AdminPage.DIRECTORY
                AdminPage.SUPPLIER_PRODUCTS -> AdminPage.DIRECTORY_FORM
                else -> AdminPage.HOME
            }, editing = null, verification = null, error = null, notice = null,
                directoryDraft = if (it.page == AdminPage.SUPPLIER_PRODUCTS) it.directoryDraft else buildJsonObject {},
                supplierLogo = if (it.page == AdminPage.SUPPLIER_PRODUCTS) it.supplierLogo else null,
                addressCandidates = emptyList(), supplierProducts = emptyList(), reservationToRelease = null,
                warehouseData = buildJsonObject {}, warehouseMutationSucceeded = false, requestsData = buildJsonObject {},
                requestsOpenId = null, sitesData = buildJsonObject {}, tasksData = buildJsonObject {}, reportsData = buildJsonObject {}, vehiclesData = buildJsonObject {})
        }
    }

    fun dismissTemporaryPassword() {
        mutableState.update { it.copy(temporaryPassword = null) }
    }

    fun dismissAccessDialog() {
        mutableState.update { it.copy(accessDialog = null) }
    }

    fun dismissError() {
        mutableState.update { it.copy(error = null) }
    }

    private fun acceptSession(profile: AdminUser) {
        mutableState.update {
            if (profile.firstLogin || it.gate == AccessGate.BLOCKED || it.gate == AccessGate.LOGIN || it.gate == AccessGate.STARTING) {
                AdminState(gate = if (profile.firstLogin) AccessGate.PASSWORD else AccessGate.READY, profile = profile, busy = it.busy)
            } else {
                it.copy(gate = if (profile.firstLogin) AccessGate.PASSWORD else AccessGate.READY, profile = profile)
            }
        }
    }

    private fun perform(blockOnError: Boolean = false, showProgress: Boolean = true,
                        afterSuccess: (() -> Unit)? = null, action: suspend () -> Unit) {
        if (state.value.busy) return
        mutableState.update { it.copy(busy = true, error = if (showProgress) null else it.error) }
        viewModelScope.launch {
            var released = false
            try {
                action()
                if (afterSuccess != null) {
                    mutableState.update { it.copy(busy = false) }
                    released = true
                    afterSuccess()
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                val api = error as? AdminApiException
                when {
                    api?.code == "PASSWORD_CHANGED_RELOGIN" -> {
                        mutableState.value = AdminState(gate = AccessGate.LOGIN, busy = true, notice = api.message)
                    }
                    api?.code in listOf("ADMIN_APP_ACCESS_DENIED", "ADMIN_APP_SERVICE_NOT_READY") -> {
                        val detail = if (api?.code == "ADMIN_APP_SERVICE_NOT_READY")
                            "\n\nIl servizio di accesso non e ancora disponibile. Contatta l'ufficio anche se hai gia richiesto l'abilitazione." else ""
                        mutableState.value = AdminState(gate = AccessGate.BLOCKED, busy = true,
                            accessDialog = "Per accedere all'app amministratori bisogna richiedere l'abilitazione all'ufficio.$detail")
                    }
                    api?.code == "PASSWORD_CHANGE_REQUIRED" -> {
                        mutableState.value = AdminState(gate = AccessGate.PASSWORD, profile = state.value.profile, busy = true, error = api.message)
                    }
                    api?.status == 401 ||
                        (blockOnError && state.value.gate != AccessGate.LOGIN) -> {
                        mutableState.value = AdminState(gate = AccessGate.BLOCKED, error = readableError(error), busy = true)
                    }
                    else -> mutableState.update {
                        val detail = readableError(error)
                        it.copy(error = if (it.page == AdminPage.WAREHOUSE && it.warehouseMutationSucceeded && !it.error.isNullOrBlank())
                            "${it.error}\n\n$detail" else detail)
                    }
                }
            } finally {
                if (!released) mutableState.update { it.copy(busy = false) }
            }
        }
    }
}

internal val warehouseReadActions = setOf("orders-detail", "products-history", "products-reservations", "products-photo-upload") +
    warehouseKitReadActions

internal fun readableError(error: Exception): String = when (error) {
    is AdminApiException -> error.message ?: "Operazione non riuscita."
    is IllegalArgumentException -> error.message ?: "Dati non validi."
    is java.io.IOException -> "Connessione non disponibile. Controllare la rete e riprovare."
    else -> when {
        error.message?.contains("Invalid login credentials", true) == true -> "Email o password non corrette."
        error.message?.contains("Email not confirmed", true) == true -> "Email non confermata."
        else -> "Operazione non riuscita. Riprovare; se il problema persiste, contattare l'assistenza."
    }
}
