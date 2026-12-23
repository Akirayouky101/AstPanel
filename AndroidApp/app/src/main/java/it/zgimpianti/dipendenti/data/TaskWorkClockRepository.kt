package it.zgimpianti.dipendenti.data

import android.content.Context
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.exception.PostgrestRestException
import it.zgimpianti.dipendenti.WorkActionRejected
import it.zgimpianti.dipendenti.WorkClock
import it.zgimpianti.dipendenti.WorkClockApi
import it.zgimpianti.dipendenti.WorkPending
import it.zgimpianti.dipendenti.WorkPendingStore
import it.zgimpianti.dipendenti.WorkState
import kotlinx.coroutines.sync.Mutex
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.time.Instant
import java.util.UUID

internal fun validateWorkReceipt(receipt: JsonObject, pending: WorkPending) {
    check(receipt["task_id"]?.jsonPrimitive?.content == pending.taskId &&
        receipt["action"]?.jsonPrimitive?.content == pending.action) { "Risposta di timbratura non valida." }
    val sessionId = UUID.fromString(receipt["session_id"]?.jsonPrimitive?.content)
    if (pending.action == "start") {
        check(sessionId == UUID.fromString(pending.requestId)) { "Sessione di timbratura non corrispondente." }
    }
    Instant.parse(receipt["at"]?.jsonPrimitive?.content)
}

internal fun definitiveWorkRejection(code: String?, message: String, status: Int): String? {
    val expectedStatus = when (code) {
        "42501" -> 403
        "22023" -> 400
        "23505" -> 409
        else -> return null
    }
    if (status != expectedStatus) return null
    val messages = when (code) {
        "42501" -> setOf("Accesso non consentito.", "Lavorazione non assegnata.")
        "22023" -> setOf(
            "Azione non valida.", "La lavorazione non è aperta.",
            "Nessuna sessione aperta su questa lavorazione.",
            "La sessione è già in pausa.", "La sessione non è in pausa."
        )
        else -> setOf("È già aperta una sessione su una lavorazione.")
    }
    return message.takeIf { it in messages }
}

internal object TaskWorkClockRepository {
    private val mutex = Mutex()
    private val json = Json { ignoreUnknownKeys = true }

    fun clock(context: Context, employeeId: String): WorkClock {
        val client = SupabaseRepository.client
        val authId = checkNotNull(client.auth.currentUserOrNull()?.id) { "Accedi nuovamente." }
        val preferences = context.applicationContext.getSharedPreferences(
            "task_work_clock_${authId}_$employeeId", Context.MODE_PRIVATE
        )
        val store = object : WorkPendingStore {
            override fun read(): WorkPending? = preferences.getString("pending", null)?.let {
                json.decodeFromString<WorkPending>(it).validate()
            }
            override fun write(pending: WorkPending) {
                check(preferences.edit().putString("pending", json.encodeToString(pending)).commit()) {
                    "Impossibile salvare la timbratura sul dispositivo. Nessuna chiamata inviata."
                }
            }
            override fun clear() {
                val previous = preferences.getString("pending", null)
                if (!preferences.edit().remove("pending").commit()) {
                    // SharedPreferences also changes its memory cache when a disk commit fails.
                    if (previous != null) preferences.edit().putString("pending", previous).commit()
                    error("Impossibile salvare la conferma sul dispositivo.")
                }
            }
        }
        val api = object : WorkClockApi {
            private fun checkAccount() {
                check(client.auth.currentUserOrNull()?.id == authId) { "Account cambiato. Riapri la lavorazione." }
            }
            override suspend fun state(taskId: String): WorkState {
                checkAccount()
                val result = client.postgrest.rpc("task_work_my_state", buildJsonObject {
                    put("p_task_id", taskId)
                }).decodeAs<JsonObject>()
                return json.decodeFromString<WorkState>(result.toString())
            }
            override suspend fun action(pending: WorkPending) {
                checkAccount()
                val result = try {
                    client.postgrest.rpc("task_work_action", buildJsonObject {
                        put("p_request_id", pending.requestId)
                        put("p_task_id", pending.taskId)
                        put("p_action", pending.action)
                    })
                } catch (e: PostgrestRestException) {
                    val reason = definitiveWorkRejection(e.code, e.error, e.statusCode)
                    if (reason != null) throw WorkActionRejected(reason)
                    throw e
                }
                val receipt = result.decodeAs<JsonObject>()
                validateWorkReceipt(receipt, pending)
            }
        }
        return WorkClock(store, api, mutex)
    }
}
