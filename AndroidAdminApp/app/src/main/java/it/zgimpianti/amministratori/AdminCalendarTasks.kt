package it.zgimpianti.amministratori

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.*
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.format.DateTimeParseException
import java.time.temporal.ChronoUnit

internal data class CalendarTaskDay(val task: JsonObject, val start: String, val end: String)
internal data class CalendarTaskResult(val events: List<CalendarTaskDay>, val invalid: List<JsonObject>)

internal fun calendarTaskDay(tasks: List<JsonObject>, date: LocalDate): CalendarTaskResult {
    val events = mutableListOf<CalendarTaskDay>()
    val invalid = mutableListOf<JsonObject>()
    fun day(value: String): LocalDate? = try {
        LocalDate.parse(value).takeIf { it.toString() == value }
    } catch (_: DateTimeParseException) { null }
    for (task in tasks) {
        val raw = task["giornate_json"]
        val parsed = when (raw) {
            null, JsonNull -> JsonArray(emptyList())
            is JsonArray -> raw
            is JsonPrimitive -> try {
                Json.parseToJsonElement(raw.content) as? JsonArray
            } catch (_: SerializationException) { null }
            else -> null
        }
        val schedule = parsed?.map { it as? JsonObject }
        val malformed = schedule == null || schedule.any { it == null || day(it.text("data")) == null }
        if (malformed) invalid.add(task)
        if (!malformed && !schedule.isNullOrEmpty()) {
            schedule.filterNotNull().filter { it.text("data") == date.toString() }.forEach {
                events.add(CalendarTaskDay(task, it.text("ora_inizio"), it.text("ora_fine")))
            }
            continue
        }
        val start = day(task.text("data_inizio").ifBlank { task.text("scadenza") })
        val end = day(task.text("scadenza"))
        if (start == null || end == null || end.isBefore(start)) {
            if (task !in invalid) invalid.add(task)
            continue
        }
        if (date < start || date > end) continue
        val span = ChronoUnit.DAYS.between(start, end)
        val hasWeekday = span > 2 || (0..span.toInt()).any {
            start.plusDays(it.toLong()).dayOfWeek !in listOf(DayOfWeek.SATURDAY, DayOfWeek.SUNDAY)
        }
        if (start == end || !hasWeekday || date.dayOfWeek !in listOf(DayOfWeek.SATURDAY, DayOfWeek.SUNDAY)) {
            events.add(CalendarTaskDay(task, task.text("ora_inizio"), task.text("ora_fine")))
        }
    }
    return CalendarTaskResult(events.sortedWith(compareBy({ it.start }, { it.task.text("titolo") })), invalid)
}
