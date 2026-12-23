package it.zgimpianti.dipendenti.data

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.SerializationException
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

data class TaskSchedule(
    val date: String,
    val startTime: String = "",
    val endTime: String = "",
    val allDay: Boolean = false
)

data class TaskIntervention(
    val id: String,
    val title: String,
    val visitKind: String,
    val status: String,
    val note: String,
    val schedules: List<TaskSchedule>,
    val assigneeNames: List<String>
)

internal fun decodeTaskSchedules(
    raw: JsonElement?,
    startDate: String?,
    deadline: String?,
    startTime: String,
    endTime: String
): List<TaskSchedule> {
    val days = when (raw) {
        null, JsonNull -> JsonArray(emptyList())
        is JsonArray -> raw
        is JsonPrimitive -> {
            require(raw.isString) { "Giornate programmate non valide: formato JSON inatteso." }
            require(raw.content.length <= MAX_TASK_SCHEDULE_JSON_CHARS) {
                "Giornate programmate troppo lunghe."
            }
            val decoded = try {
                Json.parseToJsonElement(raw.content)
            } catch (error: SerializationException) {
                throw IllegalArgumentException("Giornate programmate non leggibili.", error)
            }
            decoded as? JsonArray
                ?: throw IllegalArgumentException("Giornate programmate non valide: era atteso un elenco.")
        }
        else -> throw IllegalArgumentException("Giornate programmate non valide: era atteso un elenco.")
    }
    require(days.size <= MAX_TASK_SCHEDULE_COUNT) {
        "Troppe giornate programmate: massimo $MAX_TASK_SCHEDULE_COUNT."
    }
    val parsed = days.map { item ->
        val row = item as? JsonObject
            ?: throw IllegalArgumentException("Una giornata programmata non è un oggetto valido.")
        val date = parseTaskDate(row.taskText("data"), "Data della giornata")
            ?: throw IllegalArgumentException("Data della giornata mancante.")
        val start = normalizeTaskTime(row.taskText("ora_inizio"), "Ora di inizio")
        val end = normalizeTaskTime(row.taskText("ora_fine"), "Ora di fine")
        require(start.isBlank() || end.isBlank() || start < end) {
            "Intervallo orario non valido per il $date."
        }
        val allDayValue = row["giornata_intera"]
        val allDay = allDayValue?.let {
            (it as? JsonPrimitive)?.booleanOrNull
                ?: throw IllegalArgumentException("Indicatore giornata intera non valido.")
        } ?: false
        TaskSchedule(
            date = date.toString(),
            startTime = start,
            endTime = end,
            allDay = allDay
        )
    }.distinctBy { listOf(it.date, it.startTime, it.endTime, it.allDay.toString()) }
        .sortedWith(compareBy<TaskSchedule> { it.date }.thenBy { it.startTime })
    if (parsed.isNotEmpty()) return parsed

    val parsedStart = parseTaskDate(startDate.orEmpty(), "Data di inizio")
    val parsedEnd = parseTaskDate(deadline.orEmpty(), "Scadenza")
    val first = parsedStart ?: parsedEnd ?: return emptyList()
    val last = parsedEnd ?: first
    require(!last.isBefore(first)) { "La scadenza precede la data di inizio." }
    require(ChronoUnit.DAYS.between(first, last) <= MAX_TASK_SCHEDULE_SPAN_DAYS) {
        "Intervallo di date troppo ampio: massimo un anno."
    }
    val normalizedStart = normalizeTaskTime(startTime, "Ora di inizio")
    val normalizedEnd = normalizeTaskTime(endTime, "Ora di fine")
    require(normalizedStart.isBlank() || normalizedEnd.isBlank() || normalizedStart < normalizedEnd) {
        "Intervallo orario pianificato non valido."
    }
    val dates = generateSequence(first) { day ->
        day.plusDays(1).takeIf { !it.isAfter(last) }
    }.filter { it.dayOfWeek.value in 1..5 }.map(LocalDate::toString).toList()
        .ifEmpty { listOf(first.toString()) }
    return dates.map { TaskSchedule(it, normalizedStart, normalizedEnd) }
}

internal const val MAX_TASK_SCHEDULE_SPAN_DAYS = 366L
internal const val MAX_TASK_SCHEDULE_COUNT = 367
private const val MAX_TASK_SCHEDULE_JSON_CHARS = 262_144

private val taskTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")

private fun parseTaskDate(value: String, label: String): LocalDate? {
    if (value.isBlank()) return null
    val normalized = value.trim()
    require(normalized.matches(Regex("""\d{4}-\d{2}-\d{2}(?:$|[T ].*)"""))) {
        "$label non valida: $value."
    }
    return try {
        LocalDate.parse(normalized.take(10))
    } catch (error: Exception) {
        throw IllegalArgumentException("$label non valida: $value.", error)
    }
}

private fun normalizeTaskTime(value: String, label: String): String {
    if (value.isBlank()) return ""
    return try {
        LocalTime.parse(value.trim()).format(taskTimeFormatter)
    } catch (error: Exception) {
        throw IllegalArgumentException("$label non valida: $value.", error)
    }
}

internal fun nextTaskSchedule(
    schedules: List<TaskSchedule>,
    now: LocalDateTime = LocalDateTime.now()
): TaskSchedule? = schedules.asSequence()
    .mapNotNull { schedule ->
        val date = parseTaskDate(schedule.date, "Data programmata")
            ?: throw IllegalArgumentException("Data programmata mancante.")
        val normalizedStart = normalizeTaskTime(schedule.startTime, "Ora di inizio")
        val time = normalizedStart.takeIf(String::isNotBlank)?.let { LocalTime.parse(it) }
        val starts = date.atTime(time ?: LocalTime.MIN)
        val isUpcoming = if (schedule.allDay || schedule.startTime.isBlank()) {
            !date.isBefore(now.toLocalDate())
        } else {
            !starts.isBefore(now)
        }
        schedule.takeIf { isUpcoming }
    }
    .minWithOrNull(compareBy<TaskSchedule> { it.date }.thenBy { it.startTime })

internal fun taskInterventionLabel(visitKind: String, title: String): String = when {
    visitKind.equals("maintenance", ignoreCase = true) -> "Manutenzione"
    visitKind.equals("return", ignoreCase = true) -> "Rientro"
    title.trim().startsWith("manutenzione", ignoreCase = true) -> "Manutenzione"
    title.trim().startsWith("rientro", ignoreCase = true) -> "Rientro"
    else -> "Intervento collegato"
}

internal fun isMissingVisitKindColumn(code: String?, message: String): Boolean {
    val normalizedMessage = message.lowercase()
    val namesColumn = normalizedMessage.contains("visit_kind") &&
        (normalizedMessage.contains("column") || normalizedMessage.contains("schema cache"))
    return namesColumn && code?.uppercase()?.let { it in setOf("42703", "PGRST204") } == true
}

private fun JsonObject.taskText(key: String): String =
    when (val value = this[key]) {
        null, JsonNull -> ""
        is JsonPrimitive -> value.contentOrNull.orEmpty()
        else -> throw IllegalArgumentException("Campo '$key' della giornata programmata non valido.")
    }
