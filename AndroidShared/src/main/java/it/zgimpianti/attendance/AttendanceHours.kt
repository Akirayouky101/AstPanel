package it.zgimpianti.attendance

import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.OffsetDateTime
import java.time.ZoneId

private val attendanceZone = ZoneId.of("Europe/Rome")

data class AttendanceHoursRow(
    val userId: String,
    val day: String,
    val shiftDay: String,
    val entry: String,
    val exit: String,
    val exitDay: String,
    val startedAt: String,
    val endedAt: String,
    val breakStart: String,
    val breakEnd: String,
    val breakMinutes: Int,
    val breakStartedAt: String,
    val breakEndedAt: String,
    val calculationVersion: Int,
    val hours: Double
)

data class AttendanceHoursBreakdown(
    val total: Double = 0.0,
    val ordinary: Double = 0.0,
    val overtime: Double = 0.0,
    val festive: Double = 0.0,
    val night: Double = 0.0,
    val festiveNight: Double = 0.0,
    val unverifiedRows: Int = 0,
    val unverifiedHours: Double = 0.0
)

private data class MutableAttendanceDay(
    var total: Double = 0.0,
    var daytime: Double = 0.0,
    var night: Double = 0.0,
    var unverified: Boolean = false
)

fun attendanceHoursBreakdown(rows: List<AttendanceHoursRow>): AttendanceHoursBreakdown {
    var total = 0.0
    var unverifiedRows = 0
    var unverifiedHours = 0.0
    val days = linkedMapOf<Pair<String, LocalDate>, MutableAttendanceDay>()

    rows.forEach { row ->
        if (row.entry.isBlank() && row.startedAt.isBlank()) return@forEach
        require(row.hours.isFinite() && row.hours >= 0.0) { "Durata giornaliera non valida." }
        val day = runCatching { LocalDate.parse(row.day) }.getOrNull() ?: return@forEach
        total += row.hours
        val grouped = days.getOrPut(row.userId to day) { MutableAttendanceDay() }
        grouped.total += row.hours

        val night = nightHours(row)
        if (night == null) {
            unverifiedRows++
            unverifiedHours += row.hours
            grouped.unverified = true
        } else {
            val nightForDay = minOf(row.hours, night)
            grouped.daytime += maxOf(0.0, row.hours - nightForDay)
            grouped.night += nightForDay
        }
    }

    var ordinary = 0.0
    var overtime = 0.0
    var festive = 0.0
    var night = 0.0
    var festiveNight = 0.0
    days.forEach { (key, day) ->
        val weekday = key.second.dayOfWeek.value
        night += day.night
        if (weekday == 6 || weekday == 7) {
            festive += day.total
            festiveNight += day.night
        } else if (!day.unverified) {
            ordinary += minOf(day.daytime, 8.0)
            overtime += maxOf(0.0, day.daytime - 8.0)
        }
    }
    return AttendanceHoursBreakdown(
        total, ordinary, overtime, festive, night, festiveNight, unverifiedRows, unverifiedHours
    )
}

private fun nightHours(row: AttendanceHoursRow): Double? {
    if (row.entry.isBlank() && row.startedAt.isBlank()) return 0.0
    if (row.exit.isBlank() && row.endedAt.isBlank()) return null
    val shiftDay = runCatching { LocalDate.parse(row.shiftDay) }.getOrNull() ?: return null
    val start = (if (row.startedAt.isNotBlank()) parseInstant(row.startedAt) else localInstant(shiftDay, row.entry))
        ?: return null
    var exitDay = row.exitDay.takeIf(String::isNotBlank)?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
        ?: shiftDay
    var end = (if (row.endedAt.isNotBlank()) parseInstant(row.endedAt) else localInstant(exitDay, row.exit))
        ?: return null
    if (row.endedAt.isBlank() && row.exitDay.isBlank() && end <= start) {
        exitDay = exitDay.plusDays(1)
        end = localInstant(exitDay, row.exit) ?: return null
    }
    if (end <= start) return null

    var from = start
    var to = end
    if (row.calculationVersion == 2 && row.day.isNotBlank()) {
        val segmentDay = runCatching { LocalDate.parse(row.day) }.getOrNull() ?: return null
        from = maxOf(from, segmentDay.atStartOfDay(attendanceZone).toInstant())
        to = minOf(to, segmentDay.plusDays(1).atStartOfDay(attendanceZone).toInstant())
    }

    val windows = mutableListOf<Pair<Instant, Instant>>()
    var date = from.atZone(attendanceZone).toLocalDate().minusDays(1)
    val lastDate = to.atZone(attendanceZone).toLocalDate()
    while (!date.isAfter(lastDate)) {
        windows += date.atTime(22, 0).atZone(attendanceZone).toInstant() to
            date.plusDays(1).atTime(6, 0).atZone(attendanceZone).toInstant()
        date = date.plusDays(1)
    }
    val gross = windows.sumOf { (windowStart, windowEnd) ->
        overlapMillis(from, to, windowStart, windowEnd)
    }
    if (gross == 0L) return 0.0

    val pauseStart = when {
        row.breakStartedAt.isNotBlank() -> parseInstant(row.breakStartedAt) ?: return null
        row.breakStart.isNotBlank() -> {
            var value = localInstant(shiftDay, row.breakStart) ?: return null
            if (value < start) value = localInstant(shiftDay.plusDays(1), row.breakStart) ?: return null
            value
        }
        else -> null
    }
    if (pauseStart == null) {
        return if (row.breakMinutes > 0) null else gross / 3_600_000.0
    }
    val pauseStartInstant = pauseStart
    val pauseEnd = when {
        row.breakEndedAt.isNotBlank() -> parseInstant(row.breakEndedAt) ?: return null
        row.breakEnd.isNotBlank() -> {
            val pauseDay = pauseStartInstant.atZone(attendanceZone).toLocalDate()
            var value = localInstant(pauseDay, row.breakEnd) ?: return null
            if (value < pauseStartInstant) value = localInstant(pauseDay.plusDays(1), row.breakEnd) ?: return null
            value
        }
        else -> return null
    }
    if (pauseEnd < pauseStartInstant) return null

    val deduction = windows.sumOf { (windowStart, windowEnd) ->
        overlapMillis(maxOf(from, pauseStartInstant), minOf(to, pauseEnd), windowStart, windowEnd)
    }
    return maxOf(0L, gross - deduction) / 3_600_000.0
}

private fun localInstant(day: LocalDate, clock: String): Instant? {
    val time = runCatching { LocalTime.parse(clock.take(8)) }.getOrNull() ?: return null
    return runCatching { LocalDateTime.of(day, time).atZone(attendanceZone).toInstant() }.getOrNull()
}

private fun parseInstant(value: String): Instant? =
    runCatching { OffsetDateTime.parse(value).toInstant() }.getOrNull()
        ?: runCatching { Instant.parse(value) }.getOrNull()

private fun overlapMillis(from: Instant, to: Instant, windowStart: Instant, windowEnd: Instant): Long {
    val start = maxOf(from, windowStart)
    val end = minOf(to, windowEnd)
    return if (end <= start) 0L else Duration.between(start, end).toMillis()
}
