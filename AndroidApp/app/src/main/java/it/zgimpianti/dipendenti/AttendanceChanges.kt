package it.zgimpianti.dipendenti

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.exceptions.RestException
import io.github.jan.supabase.postgrest.exception.PostgrestRestException
import io.github.jan.supabase.postgrest.query.Order
import io.github.jan.supabase.postgrest.query.filter.PostgrestFilterBuilder
import it.zgimpianti.dipendenti.data.AttendanceEntry
import it.zgimpianti.dipendenti.data.SupabaseRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.*
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

internal data class AttendanceProposal(
    val id: String, val attendanceId: String?, val day: String, val status: String,
    val revision: Int, val kind: String, val source: String, val reason: String, val employeeNote: String,
    val before: JsonElement, val after: JsonElement?, val requested: JsonObject?,
    val alignmentPayload: JsonObject? = null
)

internal fun attendanceProposalAcceptanceMessage(message: String): String =
    if (message.contains("timbratura è cambiata", ignoreCase = true) ||
        message.contains("proposta non è più disponibile", ignoreCase = true) ||
        message.contains("proposta è cambiata", ignoreCase = true)) {
        "Questa proposta è superata perché la timbratura è stata aggiornata. Chiedi all'ufficio una nuova proposta."
    } else "Approvazione non riuscita: $message"

private suspend fun <T> attendanceDiagnostic(
    phase: String, proposal: AttendanceProposal, operation: suspend () -> T
): T {
    val started = System.nanoTime()
    if (BuildConfig.ATTENDANCE_DIAGNOSTICS) {
        Log.d("AttendanceAccept", "fase=$phase id=${proposal.id} revisione=${proposal.revision} utc=${Instant.now()} inizio")
    }
    try {
        val result = operation()
        if (BuildConfig.ATTENDANCE_DIAGNOSTICS) {
            Log.d("AttendanceAccept", "fase=$phase id=${proposal.id} revisione=${proposal.revision} utc=${Instant.now()} durata_ms=${(System.nanoTime() - started) / 1_000_000} http=2xx")
        }
        return result
    } catch (e: Exception) {
        if (BuildConfig.ATTENDANCE_DIAGNOSTICS) {
            val rest = e as? RestException
            val code = (e as? PostgrestRestException)?.code?.takeIf { it.matches(Regex("[A-Za-z0-9]{1,16}")) } ?: "non_disponibile"
            val knownMessages = setOf(
                "La proposta non è più disponibile. Aggiorna e riprova.",
                "La timbratura è cambiata: chiedi all’ufficio una nuova proposta.",
                "Le timbrature sono cambiate: chiedi all’ufficio una nuova proposta."
            )
            val message = rest?.error?.takeIf { it in knownMessages } ?: "omesso_per_privacy"
            val requestId = listOf("sb-request-id", "x-request-id", "cf-ray")
                .firstNotNullOfOrNull { rest?.response?.headers?.get(it) }
                ?.takeIf { it.matches(Regex("[A-Za-z0-9._-]{1,128}")) } ?: "non_disponibile"
            Log.d("AttendanceAccept", "fase=$phase id=${proposal.id} revisione=${proposal.revision} utc=${Instant.now()} durata_ms=${(System.nanoTime() - started) / 1_000_000} http=${rest?.statusCode ?: "non_disponibile"} codice=$code messaggio=$message richiesta=$requestId tipo=${e.javaClass.simpleName}")
        }
        throw e
    }
}

private fun JsonObject.requiredText(key: String) = getValue(key).jsonPrimitive.content
private fun JsonObject.optionalText(key: String) = (get(key) as? JsonPrimitive)?.contentOrNull.orEmpty()

internal fun decodeAttendanceProposal(row: JsonObject): AttendanceProposal =
    AttendanceProposal(row.requiredText("id"), row["attendance_id"]?.jsonPrimitive?.contentOrNull, row.requiredText("day"),
        row.requiredText("status"), row.getValue("revision").jsonPrimitive.int, row.requiredText("kind"), row.optionalText("source_name"),
        row.requiredText("reason"), row.optionalText("employee_note"), row.getValue("before_values"),
        row["after_values"]?.takeUnless { it is JsonNull }, row["requested_values"] as? JsonObject,
        row["alignment_payload"] as? JsonObject)

internal data class AttendanceMonthShift(
    val index: Int, val before: JsonElement, val after: JsonElement, val decision: JsonObject?
)

internal fun attendanceMonthShifts(proposal: AttendanceProposal): List<AttendanceMonthShift>? {
    val before = proposal.before as? JsonArray ?: return null
    val after = proposal.after as? JsonArray ?: return null
    val operations = proposal.alignmentPayload?.get("operations") as? JsonArray ?: return null
    val decisionsValue = proposal.alignmentPayload["shift_decisions"]
    if (decisionsValue != null && decisionsValue !is JsonObject) return null
    val decisions = decisionsValue
    if (before.isEmpty() || before.size != after.size || before.size != operations.size) return null
    return before.indices.map { index ->
        val operation = operations[index] as? JsonObject ?: return null
        val decisionValue = decisions?.get(index.toString())
        if (operation["after"] != after[index] || (decisionValue != null && decisionValue !is JsonObject)) return null
        AttendanceMonthShift(index, before[index], after[index], decisionValue)
    }
}

internal fun PostgrestFilterBuilder.attendanceChangesMonth(employeeId: String, month: YearMonth) {
    eq("employee_id", employeeId)
    and {
        gte("day", month.atDay(1).toString())
        lt("day", month.plusMonths(1).atDay(1).toString())
    }
}

private object AttendanceProposalsRepository {
    suspend fun loadOne(employeeId: String, proposalId: String): AttendanceProposal {
        val rows = SupabaseRepository.client.from("attendance_proposals").select {
            filter {
                eq("employee_id", employeeId)
                eq("id", proposalId)
            }
        }.decodeList<JsonObject>()
        check(rows.size == 1) { "Proposta non disponibile." }
        return decodeAttendanceProposal(rows.single())
    }

    suspend fun unreadEvents(): List<JsonObject> =
        SupabaseRepository.client.postgrest.rpc("unread_attendance_proposal_events", buildJsonObject {
            put("p_employee_only", true)
        }).decodeList<JsonObject>()

    suspend fun acknowledgeEvent(eventId: Long) {
        SupabaseRepository.client.postgrest.rpc("acknowledge_attendance_proposal_event", buildJsonObject {
            put("p_event_id", eventId)
        })
    }

    suspend fun historyEvents(proposals: List<AttendanceProposal>): Map<String, List<JsonObject>> {
        val result = mutableListOf<JsonObject>()
        proposals.map { it.id }.chunked(100).forEach { ids ->
            var offset = 0L
            while (true) {
                val page = SupabaseRepository.client.from("attendance_proposal_events").select {
                    filter {
                        isIn("proposal_id", ids)
                        isIn("action", listOf("requested", "proposed", "revision_requested", "accepted", "cancelled", "kept", "deleted_snapshot"))
                    }
                    order("id", Order.ASCENDING)
                    range(offset, offset + 499)
                }.decodeList<JsonObject>()
                result += page
                if (page.size < 500) break
                offset += page.size
            }
        }
        return result.groupBy { it.requiredText("proposal_id") }
    }

    suspend fun legacyHistory(month: YearMonth): List<JsonObject> {
        val result = mutableListOf<JsonObject>()
        while (true) {
            val page = SupabaseRepository.client.postgrest.rpc("attendance_legacy_history", buildJsonObject {
                put("p_from", month.atDay(1).toString())
                put("p_to", month.atEndOfMonth().toString())
                put("p_offset", result.size)
                put("p_limit", 200)
            }).decodeList<JsonObject>()
            result += page
            if (page.size < 200) return result
        }
    }

    suspend fun load(employeeId: String, month: YearMonth? = null): List<AttendanceProposal> {
        val result = mutableListOf<AttendanceProposal>()
        while (true) {
            val rows = SupabaseRepository.client.from("attendance_proposals").select {
                filter {
                    if (month == null) {
                        eq("employee_id", employeeId)
                        isIn("status", listOf("requested", "pending", "revision_requested"))
                    } else attendanceChangesMonth(employeeId, month)
                }
                order("created_at", Order.DESCENDING)
                order("id", Order.DESCENDING)
                range(result.size.toLong(), result.size.toLong() + 499)
            }.decodeList<JsonObject>()
            result += rows.map(::decodeAttendanceProposal)
            if (rows.size < 500) return result
        }
    }

    suspend fun accept(proposal: AttendanceProposal) {
        SupabaseRepository.client.postgrest.rpc("accept_attendance_proposal", buildJsonObject {
            put("p_id", proposal.id)
            put("p_revision", proposal.revision)
        })
    }

    suspend fun decideShift(proposal: AttendanceProposal, index: Int, accept: Boolean, note: String? = null) {
        SupabaseRepository.client.postgrest.rpc("decide_attendance_month_shift", buildJsonObject {
            put("p_id", proposal.id)
            put("p_revision", proposal.revision)
            put("p_index", index)
            put("p_accept", accept)
            if (note != null) put("p_note", note)
        })
    }

    suspend fun request(attendanceId: String?, proposal: AttendanceProposal?, values: JsonObject, note: String) {
        val args = buildJsonObject {
            if (proposal == null) put("p_attendance_id", requireNotNull(attendanceId)) else {
                put("p_id", proposal.id)
                put("p_revision", proposal.revision)
            }
            put("p_values", values)
            put("p_note", note)
        }
        SupabaseRepository.client.postgrest.rpc(
            if (proposal == null) "request_attendance_correction" else "review_attendance_proposal", args)
    }
}

internal class AttendanceProposalsState(
    private val employeeId: String,
    private val preferences: SharedPreferences,
    private val loadOne: suspend (String, String) -> AttendanceProposal = AttendanceProposalsRepository::loadOne,
    private val send: suspend (AttendanceProposal, Int?) -> Unit = { proposal, index ->
        if (index == null) AttendanceProposalsRepository.accept(proposal)
        else AttendanceProposalsRepository.decideShift(proposal, index, true)
    },
    private val loadPending: suspend (String) -> List<AttendanceProposal> = { AttendanceProposalsRepository.load(it) },
    private val loadEvents: suspend () -> List<JsonObject> = AttendanceProposalsRepository::unreadEvents
) {
    var pending by mutableStateOf<List<AttendanceProposal>>(emptyList())
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var events by mutableStateOf<List<JsonObject>>(emptyList())
        private set
    var changesVersion by mutableIntStateOf(0)
        private set
    var confirmation by mutableStateOf<String?>(null)
        private set
    var attendanceVersion by mutableIntStateOf(0)
        private set
    private val lock = Mutex()
    private val acceptanceLock = Mutex()

    suspend fun accept(proposal: AttendanceProposal, index: Int?) = acceptanceLock.withLock {
        val key = "$employeeId:${proposal.id}:${index?.toString() ?: "all"}"
        val wasUncertain = preferences.contains(key)
        var failureMessage: String? = null
        if (!wasUncertain) {
            confirmation = null
            check(preferences.edit().putBoolean(key, true).commit()) {
                "Impossibile salvare lo stato della conferma. Riprova."
            }
            try {
                attendanceDiagnostic(if (index == null) "rpc:accept_attendance_proposal" else "rpc:decide_attendance_month_shift", proposal) {
                    send(proposal, index)
                }
                check(preferences.edit().remove(key).commit()) {
                    "Conferma ricevuta; impossibile salvare lo stato locale. Verifica prima di riprovare."
                }
                confirmation = "Modifica orario accettata."
                attendanceVersion++
                refreshAfterAcceptance(proposal)
                return@withLock
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                failureMessage = e.message
            }
        }

        val current = try {
            attendanceDiagnostic("rilettura_proposta", proposal) { loadOne(employeeId, proposal.id) }
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            throw IllegalStateException("Non è stato possibile verificare la conferma. Controlla la connessione e riprova la verifica.")
        }
        val accepted = if (index == null) current.status == "accepted" else {
            attendanceMonthShifts(current)?.firstOrNull { it.index == index }
                ?.decision?.optionalText("status") == "accepted"
        }
        check(preferences.edit().remove(key).commit()) {
            "Impossibile salvare lo stato della verifica. Riprova."
        }
        if (accepted) {
            confirmation = "Modifica orario accettata. Aggiornamento degli orari in corso."
            attendanceVersion++
            refreshAfterAcceptance(proposal)
        } else {
            refreshAfterDecision()
            if (current.status == "pending" && current.revision == proposal.revision) {
                if (failureMessage?.contains("timbratura è cambiata", ignoreCase = true) == true) {
                    throw IllegalStateException(attendanceProposalAcceptanceMessage(failureMessage))
                }
                throw IllegalStateException("La proposta risulta ancora in sospeso. Attendi qualche istante e riprova.")
            }
            throw IllegalStateException("La proposta è cambiata. Aggiorna lo storico e chiedi all'ufficio una nuova proposta se necessario.")
        }
    }
    suspend fun refresh() = lock.withLock {
        try {
            pending = loadPending(employeeId)
            events = loadEvents().filter { it.optionalText("action") == "kept" }
            error = null
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            Log.w("AttendanceChanges", "Caricamento modifiche non riuscito (${e.javaClass.simpleName})")
            error = "Impossibile caricare le modifiche. Controlla la connessione e riprova."
        }
    }
    suspend fun acknowledge(event: JsonObject) {
        AttendanceProposalsRepository.acknowledgeEvent(event.getValue("event_id").jsonPrimitive.long)
        refresh()
    }
    suspend fun refreshAfterDecision() {
        refresh()
        changesVersion++
    }
    private suspend fun refreshAfterAcceptance(proposal: AttendanceProposal) {
        val started = System.nanoTime()
        if (BuildConfig.ATTENDANCE_DIAGNOSTICS) {
            Log.d("AttendanceAccept", "fase=ricaricamento_successivo id=${proposal.id} revisione=${proposal.revision} utc=${Instant.now()} inizio")
        }
        refreshAfterDecision()
        if (BuildConfig.ATTENDANCE_DIAGNOSTICS) {
            val outcome = if (error == null) "completato" else "fallito"
            Log.d("AttendanceAccept", "fase=ricaricamento_successivo id=${proposal.id} revisione=${proposal.revision} utc=${Instant.now()} durata_ms=${(System.nanoTime() - started) / 1_000_000} esito=$outcome")
        }
    }
    fun reportError(message: String) { error = message }
}

@Composable
internal fun rememberAttendanceProposals(employeeId: String): AttendanceProposalsState {
    val context = LocalContext.current
    val state = remember(employeeId, context) {
        AttendanceProposalsState(employeeId, context.getSharedPreferences("attendance-confirmation", Context.MODE_PRIVATE))
    }
    LaunchedEffect(employeeId) {
        while (true) { state.refresh(); delay(30_000) }
    }
    return state
}

private val changeFields = listOf(
    "data" to "Data ingresso", "data_uscita" to "Data uscita",
    "ora_ingresso" to "Ingresso", "ora_uscita" to "Uscita",
    "pausa_inizio" to "Inizio pausa", "pausa_fine" to "Fine pausa",
    "pausa_minuti" to "Pausa (minuti)", "tipo" to "Tipo", "note" to "Note", "stato" to "Stato"
)

private fun changeValue(value: JsonElement?): String = (value as? JsonPrimitive)?.contentOrNull ?: "—"
private fun displayChangeValue(key: String, value: JsonElement?): String {
    val text = changeValue(value)
    return when (key) {
        "data", "data_uscita" ->
            if (Regex("^\\d{4}-\\d{2}-\\d{2}$").matches(text)) text.split("-").reversed().joinToString("/") else text
        "ora_ingresso", "ora_uscita", "pausa_inizio", "pausa_fine" ->
            if (Regex("^\\d{2}:\\d{2}(:\\d{2}(\\.\\d+)?)?$").matches(text)) text.take(5) else text
        else -> text
    }
}
private fun statusLabel(status: String) = when (status) {
    "pending" -> "Da approvare"
    "requested" -> "Richiesta inviata"
    "revision_requested" -> "Revisione richiesta"
    "accepted" -> "Approvata"
    "cancelled" -> "Annullata"
    else -> status
}

internal fun attendanceHistoryTimestamp(value: String): String {
    if (value.isBlank()) return "Data non disponibile"
    return try {
        Instant.parse(value).atZone(ZoneId.of("Europe/Rome"))
            .format(DateTimeFormatter.ofPattern("dd/MM/yyyy 'alle' HH:mm", Locale.ITALIAN))
    } catch (_: java.time.format.DateTimeParseException) {
        value
    }
}

@Composable
private fun ProposalSchedule(title: String, value: JsonElement?, highlighted: Boolean) {
    val rows = when (value) {
        is JsonArray -> value.toList()
        is JsonObject -> listOf(value)
        else -> null
    }
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        color = if (highlighted) Color(0xFFECFDF3) else Color(0xFFFFF1F1),
        border = BorderStroke(1.dp, if (highlighted) Color(0xFFA6E4BE) else Color(0xFFFFC7C7))
    ) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold,
                color = if (highlighted) Color(0xFF176B39) else Color(0xFFA12C2C))
            when {
                rows == null -> Text("Dati non disponibili", color = EmployeeColors.Muted)
                rows.isEmpty() -> Text("Nessuna timbratura", color = EmployeeColors.Muted)
                else -> rows.forEachIndexed { index, value ->
                    val row = value as? JsonObject
                    Surface(shape = RoundedCornerShape(10.dp), color = Color.White, modifier = Modifier.fillMaxWidth()) {
                        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            if (rows.size > 1) Text("Turno ${index + 1}", fontWeight = FontWeight.Bold,
                                style = MaterialTheme.typography.labelLarge)
                            if (row == null) {
                                Text("Dati del turno non disponibili", color = EmployeeColors.Muted)
                            } else if (row["missing"]?.jsonPrimitive?.booleanOrNull == true) {
                                Text("Nessuna timbratura" +
                                    (row["data"]?.let { " · ${displayChangeValue("data", it)}" } ?: ""))
                            } else {
                                val fields = changeFields.filter { row.containsKey(it.first) }
                                if (fields.isEmpty()) Text("Dati non disponibili", color = EmployeeColors.Muted)
                                fields.chunked(2).forEach { pair ->
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                        pair.forEach { (key, label) ->
                                            Column(Modifier.weight(1f)) {
                                                Text(label, color = EmployeeColors.Muted, style = MaterialTheme.typography.labelMedium)
                                                Text(displayChangeValue(key, row[key]), fontWeight = FontWeight.SemiBold,
                                                    color = EmployeeColors.Ink, style = MaterialTheme.typography.bodyMedium)
                                            }
                                        }
                                        if (pair.size == 1) Spacer(Modifier.weight(1f))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun HistoricalFieldChanges(history: JsonArray) {
    if (history.isEmpty()) return
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        color = EmployeeColors.Canvas,
        border = BorderStroke(1.dp, EmployeeColors.Line)
    ) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Modifiche del turno", style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.Bold, color = EmployeeColors.Ink)
            history.forEach { value ->
                val row = value as? JsonObject
                if (row == null) {
                    Text("Dettaglio della modifica non disponibile", color = EmployeeColors.Muted)
                } else {
                    val key = row.optionalText("campo_modificato")
                    val label = changeFields.firstOrNull { it.first == key }?.second
                        ?: key.replace('_', ' ').ifBlank { "Campo" }
                    Text("$label: ${displayChangeValue(key, row["valore_vecchio"])} → ${displayChangeValue(key, row["valore_nuovo"])}",
                        style = MaterialTheme.typography.bodyMedium, color = EmployeeColors.Ink)
                    row.optionalText("motivo").takeIf { it.isNotBlank() }?.let {
                        Text("Motivo: $it", style = MaterialTheme.typography.bodySmall, color = EmployeeColors.Muted)
                    }
                }
            }
        }
    }
}

@Composable
private fun ProposalHistory(events: List<JsonObject>) {
    if (events.isEmpty()) return
    var expanded by remember { mutableStateOf(false) }
    val labels = mapOf("requested" to "Richiesta", "proposed" to "Proposta", "revision_requested" to "Rifiutata",
        "accepted" to "Accettata", "cancelled" to "Annullata", "kept" to "Turno mantenuto",
        "deleted_snapshot" to "Storico del turno eliminato")
    TextButton(onClick = { expanded = !expanded }) {
        Text(if (expanded) "Nascondi cronologia" else "Mostra cronologia")
    }
    if (!expanded) return
    events.forEach { event ->
        val detail = event["detail"] as? JsonObject
        val action = event.optionalText("action")
        Surface(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(16.dp),
            color = EmployeeColors.Canvas,
            border = BorderStroke(1.dp, EmployeeColors.Line)
        ) {
            Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(labels[action] ?: action.ifBlank { "Evento" }, fontWeight = FontWeight.Bold,
                        color = EmployeeColors.Ink, style = MaterialTheme.typography.titleSmall)
                    Text(attendanceHistoryTimestamp(event.optionalText("created_at")),
                        color = EmployeeColors.Muted, style = MaterialTheme.typography.bodySmall)
                    (detail?.get("shift_index") as? JsonPrimitive)?.intOrNull?.takeIf { it >= 0 }?.let {
                        Text("Turno ${it + 1}", color = EmployeeColors.Muted, style = MaterialTheme.typography.labelMedium)
                    }
                }
                (detail?.get("before") ?: detail?.get("row"))?.let {
                    ProposalSchedule("Orario precedente", it, highlighted = false)
                }
                detail?.get("after")?.let {
                    ProposalSchedule(if (action == "accepted") "Nuovo orario approvato" else "Nuovo orario proposto",
                        it, highlighted = true)
                }
                (detail?.get("values") as? JsonObject)?.takeIf { it.isNotEmpty() }?.let {
                    ProposalSchedule("Modifiche richieste", it, highlighted = true)
                }
                (detail?.get("history") as? JsonArray)?.let { HistoricalFieldChanges(it) }
                detail?.optionalText("note")?.takeIf { it.isNotBlank() }?.let {
                    Text("Motivo dipendente: $it", style = MaterialTheme.typography.bodySmall, color = EmployeeColors.Ink)
                }
                detail?.optionalText("reason")?.takeIf { it.isNotBlank() }?.let {
                    Text("Motivo ufficio: $it", style = MaterialTheme.typography.bodySmall, color = EmployeeColors.Ink)
                }
            }
        }
    }
}

@Composable
private fun ProposalDetails(proposal: AttendanceProposal) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(if (proposal.kind == "alignment_month") "Mese: " + YearMonth.parse(proposal.day.take(7))
            .format(DateTimeFormatter.ofPattern("MMMM yyyy", Locale.ITALIAN))
            else LocalDate.parse(proposal.day).format(DateTimeFormatter.ofPattern("dd/MM/yyyy")), fontWeight = FontWeight.Bold)
        Text(statusLabel(proposal.status), fontWeight = FontWeight.SemiBold)
        when (proposal.kind) {
            "create" -> Text("Proposta di inserimento di un turno")
            "delete" -> Text("Proposta di eliminazione del turno")
            "decision" -> Text("Proposta di decisione sulla timbratura")
        }
        if (proposal.source.isNotBlank()) Text("Allineamento con ${proposal.source}",
            color = EmployeeColors.Primary, fontWeight = FontWeight.SemiBold)
        if (proposal.kind == "alignment_day")
            Text("La risposta riguarda tutti i turni della giornata.", color = EmployeeColors.Muted,
                style = MaterialTheme.typography.bodySmall)
        ProposalSchedule("Orario precedente", proposal.before, highlighted = false)
        if (proposal.after != null) ProposalSchedule(
            if (proposal.status == "accepted") "Nuovo orario approvato" else "Nuovo orario proposto",
            proposal.after, highlighted = true
        )
        proposal.requested?.let { requested ->
            if (requested.isNotEmpty()) Text("Orari richiesti: " + changeFields.filter { requested.containsKey(it.first) }
                .joinToString(" · ") { "${it.second}: ${changeValue(requested[it.first])}" })
        }
        Text("Motivo: ${proposal.reason}", style = MaterialTheme.typography.bodySmall)
        if (proposal.employeeNote.isNotBlank()) Text("Nota: ${proposal.employeeNote}", style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
internal fun AttendanceProposalCards(
    proposal: AttendanceProposal,
    events: List<JsonObject>,
    saving: Boolean,
    onAccept: (AttendanceProposal, Int?) -> Unit,
    onReject: (AttendanceProposal, Int?) -> Unit,
    onRetry: () -> Unit,
    showHistory: Boolean = true,
    actionErrors: Map<String, String> = emptyMap(),
    savingProposalId: String? = null,
    savingIndex: Int? = null
) {
    val monthly = proposal.kind == "alignment_month"
    val shifts = if (monthly) attendanceMonthShifts(proposal) else null
    if (monthly && shifts == null) {
        FeedbackCard("Dettagli dei turni non disponibili. Contatta l'ufficio.", onRetry = onRetry)
    }
    val cards: List<AttendanceMonthShift?> = if (monthly) shifts.orEmpty() else listOf(null)
    cards.forEach { shift ->
        val index = shift?.index
        val decision = shift?.decision
        val cardSaving = saving && proposal.id == savingProposalId && index == savingIndex
        val shown = if (shift == null) proposal else proposal.copy(
            before = shift.before, after = shift.after,
            status = decision?.optionalText("status")?.takeIf { it.isNotBlank() } ?: proposal.status,
            employeeNote = decision?.optionalText("note").orEmpty())
        Surface(Modifier.fillMaxWidth().padding(vertical = 6.dp), shape = RoundedCornerShape(16.dp),
            color = Color.White, border = BorderStroke(1.dp, EmployeeColors.Line)) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Modifica orario", modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                ProposalDetails(shown)
                if (showHistory && (index == null || index == 0)) ProposalHistory(events)
                if (proposal.status == "pending" && decision == null) {
                    Button(
                        onClick = { onAccept(proposal, index) },
                        enabled = !saving,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = EmployeeColors.Primary, contentColor = Color.White)
                    ) {
                        if (cardSaving) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                        Text(if (cardSaving) "Conferma in corso…" else "Accetta", fontWeight = FontWeight.Bold)
                    }
                    actionErrors[index?.toString() ?: "all"]?.let {
                        Text(it, color = EmployeeColors.Error, style = MaterialTheme.typography.bodySmall)
                    }
                    OutlinedButton(
                        onClick = { onReject(proposal, index) },
                        enabled = !saving,
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                        border = BorderStroke(1.dp, EmployeeColors.Error),
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = EmployeeColors.Error)
                    ) { Text("Rifiuta con motivo", fontWeight = FontWeight.Bold) }
                }
            }
        }
    }
}

private suspend fun acceptAttendanceChange(proposal: AttendanceProposal, index: Int?, state: AttendanceProposalsState) {
    state.accept(proposal, index)
}

@Composable
internal fun AttendancePendingDialog(
    pending: List<AttendanceProposal>,
    events: List<JsonObject>,
    saving: Boolean,
    error: String?,
    onClose: () -> Unit,
    onOpen: () -> Unit,
    onAccept: (AttendanceProposal, Int?) -> Unit,
    onReject: (AttendanceProposal, Int?) -> Unit,
    onAcknowledge: (JsonObject) -> Unit,
    onRetry: () -> Unit,
    failedProposalId: String? = null,
    failedIndex: Int? = null,
    savingProposalId: String? = null,
    savingIndex: Int? = null
) {
    Dialog(onDismissRequest = { if (!saving) onClose() }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        BoxWithConstraints(Modifier.fillMaxSize().padding(16.dp), contentAlignment = Alignment.Center) {
            Surface(Modifier.fillMaxWidth().heightIn(max = maxHeight * 0.9f),
                shape = RoundedCornerShape(24.dp), color = EmployeeColors.Canvas) {
                Column {
                    Column(Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 8.dp)) {
                        Text("Modifiche orari in sospeso", style = MaterialTheme.typography.titleLarge,
                            color = EmployeeColors.Ink, fontWeight = FontWeight.Bold)
                        Text("Controlla ogni proposta prima di rispondere.", style = MaterialTheme.typography.bodySmall,
                            color = EmployeeColors.Muted, modifier = Modifier.padding(top = 4.dp))
                    }
                    Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
                        pending.forEach { proposal ->
                            AttendanceProposalCards(
                                proposal, emptyList(), saving, onAccept, onReject, onRetry,
                                showHistory = false,
                                actionErrors = if (proposal.id == failedProposalId && error != null) {
                                    mapOf((failedIndex?.toString() ?: "all") to error)
                                } else emptyMap(),
                                savingProposalId = savingProposalId,
                                savingIndex = savingIndex
                            )
                        }
                        events.forEach { event ->
                            val detail = event["detail"] as? JsonObject
                            Surface(Modifier.fillMaxWidth().padding(vertical = 6.dp), shape = RoundedCornerShape(16.dp),
                                color = Color.White, border = BorderStroke(1.dp, EmployeeColors.Line)) {
                                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text("Giornata ${event.optionalText("day")}: l'ufficio ha chiuso la pratica. Controlla l'esito di ogni turno nello storico.", fontWeight = FontWeight.SemiBold)
                                    detail?.optionalText("reason")?.takeIf { it.isNotBlank() }?.let { Text("Motivo: $it") }
                                    OutlinedButton(onClick = { onAcknowledge(event) }, enabled = !saving,
                                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text("Ho letto") }
                                }
                            }
                        }
                    }
                    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        error?.takeIf { failedProposalId == null }?.let { FeedbackCard(it, onRetry = onRetry) }
                        OutlinedButton(onClick = onOpen, enabled = !saving,
                            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text("Apri storico modifiche") }
                        TextButton(onClick = onClose, enabled = !saving, modifier = Modifier.fillMaxWidth()) { Text("Continua") }
                    }
                }
            }
        }
    }
}

@Composable
internal fun AttendanceChangeAlerts(state: AttendanceProposalsState, onOpen: () -> Unit) {
    val scope = rememberCoroutineScope()
    var showing by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf<Pair<AttendanceProposal, Int?>?>(null) }
    var actionError by remember { mutableStateOf<String?>(null) }
    var failedProposal by remember { mutableStateOf<Pair<String, Int?>?>(null) }
    var savingProposal by remember { mutableStateOf<Pair<String, Int?>?>(null) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        scope.launch { state.refresh(); showing = state.pending.isNotEmpty() || state.events.isNotEmpty() }
    }
    state.confirmation?.let { FeedbackCard(it, isError = false) }
    if (state.error != null) FeedbackCard(state.error!!, onRetry = { scope.launch { state.refresh() } })
    if (showing && (state.pending.isNotEmpty() || state.events.isNotEmpty())) {
        AttendancePendingDialog(
            state.pending, state.events, saving, actionError ?: state.error,
            onClose = { showing = false },
            onOpen = { showing = false; onOpen() },
            onAccept = { proposal, index ->
                scope.launch {
                    saving = true
                    actionError = null
                    failedProposal = proposal.id to index
                    savingProposal = proposal.id to index
                    try { acceptAttendanceChange(proposal, index, state) }
                    catch (e: Exception) {
                        if (e is CancellationException) throw e
                        actionError = attendanceProposalAcceptanceMessage(e.message ?: "riprova")
                    } finally { saving = false; savingProposal = null }
                }
            },
            onReject = { proposal, index -> selected = proposal to index },
            onAcknowledge = { event ->
                scope.launch {
                    saving = true
                    actionError = null
                    try { state.acknowledge(event) }
                    catch (e: Exception) {
                        if (e is CancellationException) throw e
                        actionError = "Impossibile confermare l'avviso: ${e.message ?: "riprova"}"
                    } finally { saving = false }
                }
            },
            onRetry = { scope.launch { actionError = null; state.refresh() } },
            failedProposalId = failedProposal?.first,
            failedIndex = failedProposal?.second,
            savingProposalId = savingProposal?.first,
            savingIndex = savingProposal?.second
        )
    }
    selected?.let { (proposal, index) ->
        AttendanceCorrectionDialog(proposal.attendanceId, proposal,
            (proposal.after ?: proposal.before) as? JsonObject ?: buildJsonObject { },
            onDismiss = { selected = null },
            onSaved = { selected = null; scope.launch { state.refreshAfterDecision() } },
            shiftIndex = index)
    }
}

@Composable
internal fun AttendanceChangesScreen(employeeId: String, state: AttendanceProposalsState) {
    val scope = rememberCoroutineScope()
    var monthText by rememberSaveable { mutableStateOf(YearMonth.now(ZoneId.of("Europe/Rome")).toString()) }
    val month = YearMonth.parse(monthText)
    var changes by remember(employeeId, monthText) { mutableStateOf<List<AttendanceProposal>>(emptyList()) }
    var historyEvents by remember(employeeId, monthText) { mutableStateOf<Map<String, List<JsonObject>>>(emptyMap()) }
    var legacyHistory by remember(employeeId, monthText) { mutableStateOf<List<JsonObject>>(emptyList()) }
    var error by remember(employeeId, monthText) { mutableStateOf<String?>(null) }
    var acceptanceErrors by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var loading by remember(employeeId, monthText) { mutableStateOf(true) }
    var saving by remember { mutableStateOf(false) }
    var savingProposal by remember { mutableStateOf<Pair<String, Int?>?>(null) }
    var selected by remember { mutableStateOf<Pair<AttendanceProposal, Int?>?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(employeeId, monthText, retry, state.changesVersion) {
        loading = true
        try {
            val loaded = AttendanceProposalsRepository.load(employeeId, month)
            val events = AttendanceProposalsRepository.historyEvents(loaded)
            val legacy = AttendanceProposalsRepository.legacyHistory(month)
            changes = loaded
            historyEvents = events
            legacyHistory = legacy
            error = null
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            error = "Impossibile caricare le modifiche: ${e.message ?: "riprova"}"
        } finally { loading = false }
    }
    SectionHeading("Orari modificati", "Proposte e richieste delle tue timbrature.")
    state.events.forEach { event ->
        val detail = event["detail"] as? JsonObject
        Text("Giornata ${event.optionalText("day")}: l'ufficio ha chiuso la pratica. Controlla l'esito di ogni turno nello storico.")
        Text("Motivo: ${detail?.optionalText("reason").orEmpty()}")
        TextButton(onClick = {
            scope.launch {
                try { state.acknowledge(event) }
                catch (e: Exception) {
                    if (e is CancellationException) throw e
                    state.reportError("Impossibile confermare l'avviso: ${e.message ?: "riprova"}")
                }
            }
        }) { Text("Ho letto") }
    }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        IconButton(onClick = { monthText = month.minusMonths(1).toString() }) { Icon(Icons.Default.ChevronLeft, "Mese precedente") }
        Text(month.format(DateTimeFormatter.ofPattern("MMMM yyyy", Locale.ITALIAN)))
        IconButton(onClick = { monthText = month.plusMonths(1).toString() }) { Icon(Icons.Default.ChevronRight, "Mese successivo") }
    }
    when {
        loading -> CircularProgressIndicator()
        error != null -> FeedbackCard(error!!, onRetry = { retry++ })
        changes.isEmpty() && legacyHistory.isEmpty() -> Text("Nessuna modifica in questo mese.")
        else -> {
            listOf(
                "Pratiche in sospeso" to changes.filter { it.status in setOf("pending", "requested", "revision_requested") },
                "Pratiche approvate" to changes.filter { it.status == "accepted" },
                "Pratiche chiuse" to changes.filter { it.status == "cancelled" }
            ).forEach { (title, items) ->
                if (items.isNotEmpty()) Text(title, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 12.dp))
                items.forEach { proposal ->
                    AttendanceProposalCards(
                        proposal, historyEvents[proposal.id].orEmpty(), saving,
                        onAccept = { selectedProposal, index ->
                            val cardKey = "${selectedProposal.id}:${index ?: "all"}"
                            scope.launch {
                                saving = true
                                savingProposal = selectedProposal.id to index
                                acceptanceErrors = acceptanceErrors - cardKey
                                try {
                                    acceptAttendanceChange(selectedProposal, index, state)
                                } catch (e: Exception) {
                                    if (e is CancellationException) throw e
                                    acceptanceErrors = acceptanceErrors + (cardKey to
                                        attendanceProposalAcceptanceMessage(e.message ?: "riprova"))
                                } finally { saving = false; savingProposal = null }
                            }
                        },
                        onReject = { selectedProposal, index -> selected = selectedProposal to index },
                        onRetry = { retry++ },
                        actionErrors = acceptanceErrors.mapNotNull { (key, message) ->
                            val prefix = "${proposal.id}:"
                            if (key.startsWith(prefix)) key.removePrefix(prefix) to message else null
                        }.toMap(),
                        savingProposalId = savingProposal?.first,
                        savingIndex = savingProposal?.second
                    )
                }
            }
            if (legacyHistory.isNotEmpty()) {
                Text("Storico precedente", fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 12.dp))
                legacyHistory.forEach { entry ->
                    Surface(Modifier.fillMaxWidth().padding(vertical = 6.dp), shape = RoundedCornerShape(16.dp),
                        color = Color.White, border = BorderStroke(1.dp, EmployeeColors.Line)) {
                        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text("Giornata ${displayChangeValue("data", entry["day"])}", fontWeight = FontWeight.Bold,
                                color = EmployeeColors.Ink)
                            Text(attendanceHistoryTimestamp(entry.optionalText("created_at")),
                                style = MaterialTheme.typography.bodySmall, color = EmployeeColors.Muted)
                            entry.optionalText("source_name").takeIf { it.isNotBlank() }?.let { Text("Allineamento con $it") }
                            entry["before_values"]?.let { ProposalSchedule("Orario precedente", it, highlighted = false) }
                            entry["after_values"]?.let { ProposalSchedule("Nuovo orario", it, highlighted = true) }
                            entry.optionalText("reason").takeIf { it.isNotBlank() }?.let { Text("Motivo: $it") }
                            (entry["history"] as? JsonArray)?.let { HistoricalFieldChanges(it) }
                        }
                    }
                }
            }
        }
    }
    selected?.let { (proposal, index) ->
        AttendanceCorrectionDialog(proposal.attendanceId, proposal,
            (proposal.after ?: proposal.before) as? JsonObject ?: buildJsonObject { },
            onDismiss = { selected = null }, onSaved = { selected = null; scope.launch { state.refreshAfterDecision() } },
            shiftIndex = index)
    }
}

@Composable
internal fun AttendanceCorrectionDialog(
    attendanceId: String?, proposal: AttendanceProposal?, initial: JsonObject,
    onDismiss: () -> Unit, onSaved: () -> Unit, shiftIndex: Int? = null
) {
    val scope = rememberCoroutineScope()
    val labels = if (proposal?.before is JsonArray || proposal?.kind in setOf("create", "delete", "decision")) emptyList() else listOf(
        "ora_ingresso" to "Ingresso", "ora_uscita" to "Uscita",
        "pausa_inizio" to "Inizio pausa", "pausa_fine" to "Fine pausa")
    val values = remember(attendanceId, proposal?.id) {
        mutableStateMapOf<String, String>().apply {
            labels.forEach { (key, _) -> put(key, initial.optionalText(key).take(5)) }
        }
    }
    val initialValues = remember(attendanceId, proposal?.id) { values.toMap() }
    var note by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = { if (!saving) onDismiss() },
        title = { Text(if (proposal == null) "Richiedi correzione" else "Rifiuta proposta") },
        text = {
            Column(Modifier.heightIn(max = 430.dp).verticalScroll(rememberScrollState())) {
                Text(if (labels.isEmpty()) "Descrivi nella nota i turni e gli orari da rivedere."
                    else "Inserisci gli orari corretti e, se necessario, una nota.")
                labels.forEach { (key, label) ->
                    OutlinedTextField(value = values[key].orEmpty(), onValueChange = { values[key] = it },
                        label = { Text("$label (HH:mm)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                }
                OutlinedTextField(value = note, onValueChange = { note = it },
                    label = { Text(if (proposal != null || labels.isEmpty()) "Motivo obbligatorio" else "Nota facoltativa") },
                    modifier = Modifier.fillMaxWidth())
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            Button(enabled = !saving, colors = ButtonDefaults.buttonColors(
                containerColor = if (proposal != null) EmployeeColors.Error else EmployeeColors.Primary
            ), onClick = {
                scope.launch {
                    saving = true
                    try {
                        val payload = buildJsonObject {
                            labels.forEach { (key, _) ->
                                val value = values[key].orEmpty().trim()
                                if (value != initialValues[key].orEmpty()) {
                                    if (value.isEmpty()) put(key, JsonNull)
                                    else {
                                        require(Regex("^(?:[01]\\d|2[0-3]):[0-5]\\d$").matches(value)) {
                                            "Usa il formato HH:mm per gli orari."
                                        }
                                        LocalTime.parse(value)
                                        put(key, value)
                                    }
                                }
                            }
                        }
                        if (proposal != null) require(note.isNotBlank()) { "Inserisci il motivo del rifiuto." }
                        else require(payload.isNotEmpty() || note.isNotBlank()) { "Modifica un orario oppure inserisci una nota." }
                        if (shiftIndex != null && proposal != null)
                            AttendanceProposalsRepository.decideShift(proposal, shiftIndex, false, note.trim())
                        else AttendanceProposalsRepository.request(attendanceId, proposal, payload, note.trim())
                        onSaved()
                    } catch (e: Exception) {
                        if (e is CancellationException) throw e
                        error = e.message ?: "Impossibile inviare la richiesta."
                    } finally { saving = false }
                }
            }) { Text(if (saving) "Invio..." else if (proposal != null) "Invia rifiuto" else "Invia") }
        },
        dismissButton = { OutlinedButton(enabled = !saving, onClick = onDismiss) { Text("Annulla") } }
    )
}

internal fun attendanceCorrectionInitial(entry: AttendanceEntry): JsonObject = buildJsonObject {
    put("ora_ingresso", entry.checkIn)
    put("ora_uscita", entry.checkOut)
    put("pausa_inizio", entry.breakStart)
    put("pausa_fine", entry.breakEnd)
}
