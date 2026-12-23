package it.zgimpianti.amministratori

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@Serializable
data class TaskWorkSummary(
    @SerialName("root_task_id") val rootTaskId: String,
    @SerialName("visibility_unverified") val visibilityUnverified: Boolean,
    val sessions: List<TaskWorkSession>
)

@Serializable
data class TaskWorkSession(
    val id: String,
    @SerialName("task_id") val taskId: String,
    @SerialName("task_title") val taskTitle: String?,
    @SerialName("user_id") val userId: String,
    @SerialName("user_name") val userName: String?,
    @SerialName("started_at") val startedAt: String,
    @SerialName("ended_at") val endedAt: String?,
    val pauses: List<TaskWorkPause>,
    @SerialName("visit_kind") val visitKind: String? = null
)

@Serializable
data class TaskWorkPause(
    @SerialName("started_at") val startedAt: String,
    @SerialName("ended_at") val endedAt: String?
)

private val workZone = ZoneId.of("Europe/Rome")
private val workTime = DateTimeFormatter.ofPattern("HH:mm:ss XXX").withZone(workZone)

internal enum class WorkSliceKind { WORK, PAUSE, OPEN }
internal data class WorkSlice(
    val session: TaskWorkSession, val day: LocalDate, val start: Instant, val end: Instant?,
    val kind: WorkSliceKind
) {
    val seconds: Long get() = if (kind == WorkSliceKind.WORK && end != null) Duration.between(start, end).seconds else 0
}
internal data class WorkPerson(val id: String, val name: String, val slices: List<WorkSlice>) {
    val seconds: Long get() = slices.sumOf { it.seconds }
    val partial: Boolean get() = slices.any { it.session.endedAt == null }
}
internal data class WorkDayTotal(val day: LocalDate, val seconds: Long, val partial: Boolean)

internal fun workDayTotals(people: List<WorkPerson>): List<WorkDayTotal> =
    people.flatMap { it.slices }.groupBy { it.day }.toSortedMap().map { (day, slices) ->
        WorkDayTotal(day, slices.sumOf { it.seconds }, slices.any { it.session.endedAt == null })
    }

internal fun summarizeTaskWork(summary: TaskWorkSummary): List<WorkPerson> {
    require(summary.rootTaskId.isNotBlank())
    val slices = summary.sessions.flatMap { session ->
        require(session.id.isNotBlank() && session.taskId.isNotBlank() && session.userId.isNotBlank())
        val start = Instant.parse(session.startedAt)
        val end = session.endedAt?.let(Instant::parse)
        require(end == null || !end.isBefore(start))
        val result = mutableListOf<WorkSlice>()
        fun split(from: Instant, until: Instant, kind: WorkSliceKind) {
            var cursor = from
            while (cursor < until) {
                val day = cursor.atZone(workZone).toLocalDate()
                val boundary = minOf(until, day.plusDays(1).atStartOfDay(workZone).toInstant())
                result += WorkSlice(session, day, cursor, boundary, kind)
                cursor = boundary
            }
        }
        var cursor = start
        var pauseOpen = false
        session.pauses.forEach { pause ->
            val from = Instant.parse(pause.startedAt)
            val until = pause.endedAt?.let(Instant::parse)
            require(!pauseOpen && !from.isBefore(cursor) && (end == null || !from.isAfter(end)))
            require(until == null || (!until.isBefore(from) && (end == null || !until.isAfter(end))))
            split(cursor, from, WorkSliceKind.WORK)
            if (until == null) {
                require(end == null)
                result += WorkSlice(session, from.atZone(workZone).toLocalDate(), from, null, WorkSliceKind.PAUSE)
                pauseOpen = true
                cursor = from
            } else {
                split(from, until, WorkSliceKind.PAUSE)
                cursor = until
            }
        }
        if (end != null) {
            split(cursor, end, WorkSliceKind.WORK)
            if (result.isEmpty()) result += WorkSlice(session, start.atZone(workZone).toLocalDate(), start, end, WorkSliceKind.WORK)
        } else {
            result += WorkSlice(session, cursor.atZone(workZone).toLocalDate(), cursor, null, WorkSliceKind.OPEN)
        }
        result
    }
    return slices.groupBy { it.session.userId }.map { (id, entries) ->
        WorkPerson(id, entries.first().session.userName?.takeIf { it.isNotBlank() } ?: "Utente non disponibile ($id)",
            entries.sortedWith(compareBy<WorkSlice> { it.day }.thenBy { it.start }.thenBy { it.kind }))
    }.sortedBy { it.name.lowercase() }
}

internal fun workDuration(seconds: Long): String =
    "${seconds / 3600}h ${seconds % 3600 / 60}m ${seconds % 60}s"

internal fun visitLabel(kind: String?): String = when (kind) {
    "return" -> "Rientro"
    "maintenance" -> "Manutenzione"
    "initial" -> "Iniziale"
    else -> "Intervento storico"
}

internal fun groupedTaskWork(summary: TaskWorkSummary): List<Pair<String, List<WorkPerson>>> {
    val historical = summary.sessions.filter {
        it.taskId != summary.rootTaskId && it.visitKind !in listOf("initial", "return", "maintenance")
    }
    val work = summary.sessions.filter {
        it.taskId == summary.rootTaskId || it.visitKind in listOf("initial", "return")
    }
    val maintenance = summary.sessions.filter { it.taskId != summary.rootTaskId && it.visitKind == "maintenance" }
    return listOf("Lavorazione" to work, "Manutenzione · ore separate" to maintenance, "Interventi storici non classificati · ore separate" to historical)
        .filter { it.second.isNotEmpty() }
        .map { (label, sessions) -> label to summarizeTaskWork(summary.copy(sessions = sessions)) }
}

@Composable
internal fun TaskWorkSummaryContent(taskId: String, load: suspend (String) -> TaskWorkSummary,
                                    onReady: (Boolean) -> Unit = {}) {
    var attempt by remember(taskId) { mutableIntStateOf(0) }
    var snapshot by remember(taskId) { mutableStateOf<TaskWorkSummary?>(null) }
    var people by remember(taskId) { mutableStateOf<List<WorkPerson>?>(null) }
    var error by remember(taskId) { mutableStateOf(false) }
    LaunchedEffect(taskId, attempt) {
        snapshot = null
        people = null
        error = false
        onReady(false)
        try {
            val response = withTimeoutOrNull(15_000) { load(taskId) }
                ?: throw IllegalStateException("Riepilogo scaduto")
            people = summarizeTaskWork(response)
            snapshot = response
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            error = true
        }
        onReady(true)
    }
    Text("Ore effettive", fontWeight = FontWeight.Bold)
    Text("Attendibilità non verificata: la visibilità di tutti i rientri non è garantita; i totali potrebbero essere incompleti.")
    when {
        error -> {
            Text("Riepilogo ore effettive non disponibile: impossibile leggere la RPC o dati non validi. La chiusura resta disponibile.",
                color = MaterialTheme.colorScheme.error)
            TextButton(onClick = { onReady(false); attempt++ }) { Text("Riprova riepilogo") }
        }
        snapshot == null -> Text("Caricamento ore effettive…")
        else -> {
            val summary = snapshot!!
            Text("Europe/Rome · Solo intervalli delimitati da orari registrati. I totali delle sessioni aperte sono parziali.")
            if (people.orEmpty().isEmpty()) Text("Nessuna sessione visibile.")
            groupedTaskWork(summary).forEach { (groupLabel, groupPeople) ->
            Text(groupLabel, fontWeight = FontWeight.Bold)
            workDayTotals(groupPeople).forEach { total ->
                Text("${total.day.format(DateTimeFormatter.ofPattern("dd/MM/yyyy"))} · Totale netto ${if (total.partial) "parziale " else ""}${workDuration(total.seconds)}",
                    fontWeight = FontWeight.Bold)
            }
            groupPeople.forEach { person ->
                var expanded by remember(taskId, groupLabel, person.id) { mutableStateOf(false) }
                TextButton(onClick = { expanded = !expanded }) {
                    Text("${person.name} · Totale ${if (person.partial) "parziale " else ""}${workDuration(person.seconds)} · ${if (expanded) "Nascondi dettagli" else "Mostra dettagli"}",
                        fontWeight = FontWeight.Bold)
                }
                person.slices.filter { it.kind == WorkSliceKind.OPEN }.forEach { slice ->
                    val session = slice.session
                    val title = session.taskTitle?.takeIf { it.isNotBlank() } ?: "Intervento non disponibile"
                    Text("${person.name} · $title: sessione aperta${if (session.pauses.any { it.endedAt == null }) " · in pausa" else ""} (senza fine registrata)")
                }
                if (expanded) person.slices.groupBy { it.day }.toSortedMap().forEach { (day, slices) ->
                    Text("${day.format(DateTimeFormatter.ofPattern("dd/MM/yyyy"))} · Totale netto ${if (slices.any { it.session.endedAt == null }) "parziale " else ""}${workDuration(slices.sumOf { it.seconds })}",
                        fontWeight = FontWeight.Bold)
                    slices.forEach { slice ->
                        val session = slice.session
                        val intervention = if (session.taskId == summary.rootTaskId) "Iniziale" else visitLabel(session.visitKind)
                        val title = session.taskTitle?.takeIf { it.isNotBlank() } ?: "Intervento non disponibile"
                        when (slice.kind) {
                            WorkSliceKind.WORK -> Text("$intervention · $title · Lavoro: ${workTime.format(slice.start)} – ${workTime.format(slice.end!!)} · ${workDuration(slice.seconds)}")
                            WorkSliceKind.PAUSE -> Text("$intervention · $title · Pausa: ${workTime.format(slice.start)} – ${slice.end?.let(workTime::format) ?: "in corso"}")
                            WorkSliceKind.OPEN -> Text("$intervention · $title · Sessione aperta dal ${DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm:ss XXX").withZone(workZone).format(Instant.parse(session.startedAt))}${if (session.pauses.any { it.endedAt == null }) " · in pausa" else ""} · senza fine registrata")
                        }
                    }
                    }
                }
            }
        }
    }
}
