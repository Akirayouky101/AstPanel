package it.zgimpianti.dipendenti

import it.zgimpianti.dipendenti.data.AttendanceEntry
import it.zgimpianti.dipendenti.data.EmployeeTask
import it.zgimpianti.dipendenti.data.TaskSchedule
import it.zgimpianti.dipendenti.data.decodeTaskSchedules
import it.zgimpianti.dipendenti.data.isMissingVisitKindColumn
import it.zgimpianti.dipendenti.data.nextTaskSchedule
import it.zgimpianti.dipendenti.data.taskInterventionLabel
import it.zgimpianti.dipendenti.data.attendanceMonth
import it.zgimpianti.dipendenti.data.calendarAbsenceAppliesToEmployee
import it.zgimpianti.dipendenti.data.calendarAbsenceLabel
import it.zgimpianti.attendance.AttendanceHoursRow
import it.zgimpianti.attendance.attendanceHoursBreakdown
import io.github.jan.supabase.postgrest.PropertyConversionMethod
import io.github.jan.supabase.postgrest.query.filter.PostgrestFilterBuilder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.YearMonth
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.Instant

class EmployeePresentationTest {
    @Test fun historyTimestampUsesItalianTimeAndKeepsUnparseableValues() {
        assertEquals("03/12/2026 alle 17:03", attendanceHistoryTimestamp("2026-12-03T16:03:12.236786+00:00"))
        assertEquals("01/07/2026 alle 12:00", attendanceHistoryTimestamp("2026-07-01T10:00:00Z"))
        assertEquals("Data non disponibile", attendanceHistoryTimestamp(""))
        assertEquals("non disponibile", attendanceHistoryTimestamp("non disponibile"))
    }

    @Test fun alignmentProposalDecodesMultipleShiftsAndOptionalAttendanceId() {
        val row = Json.parseToJsonElement("""{
            "id":"proposal","attendance_id":null,"day":"2026-11-18","status":"pending",
            "revision":1,"kind":"alignment_day","source_name":"Lorenzo Test","reason":"Allineamento",
            "before_values":[{"ora_ingresso":"08:00:00"}],
            "after_values":[{"ora_ingresso":"22:00:00"},{"ora_ingresso":"09:00:00"}]
        }""").jsonObject
        val proposal = decodeAttendanceProposal(row)
        assertEquals(null, proposal.attendanceId)
        assertEquals("Lorenzo Test", proposal.source)
        assertEquals("08:00:00", (proposal.before as JsonArray)[0].jsonObject["ora_ingresso"]?.jsonPrimitive?.content)
        assertEquals(2, (proposal.after as JsonArray).size)
    }

    @Test fun monthlyShiftCardsPairValuesAndKeepDecisionsSeparate() {
        val row = Json.parseToJsonElement("""{
            "id":"proposal","attendance_id":null,"day":"2026-11-01","status":"pending",
            "revision":2,"kind":"alignment_month","reason":"Allineamento",
            "before_values":[{"data":"2026-11-18","ora_ingresso":"08:15"},{"missing":true,"data":"2026-11-19"}],
            "after_values":[{"data":"2026-11-18","ora_ingresso":"08:00"},{"data":"2026-11-19","ora_ingresso":"09:00"}],
            "alignment_payload":{"operations":[{"after":{"data":"2026-11-18","ora_ingresso":"08:00"}},
                {"after":{"data":"2026-11-19","ora_ingresso":"09:00"}}],
                "shift_decisions":{"0":{"status":"accepted"}}}
        }""").jsonObject
        val proposal = decodeAttendanceProposal(row)
        val shifts = requireNotNull(attendanceMonthShifts(proposal))
        assertEquals(2, shifts.size)
        assertEquals("accepted", shifts[0].decision?.get("status")?.jsonPrimitive?.content)
        assertEquals(null, shifts[1].decision)
        assertEquals("true", shifts[1].before.jsonObject["missing"]?.jsonPrimitive?.content)
        assertEquals("09:00", shifts[1].after.jsonObject["ora_ingresso"]?.jsonPrimitive?.content)
        assertEquals(null, attendanceMonthShifts(proposal.copy(after = JsonArray(emptyList()))))
    }

    @Test fun attendanceChangesMonthUsesBothDateBoundsAndEmployee() {
        val filter = PostgrestFilterBuilder(PropertyConversionMethod.NONE)
        filter.attendanceChangesMonth("employee-1", YearMonth.of(2028, 2))
        assertEquals(mapOf(
            "employee_id" to "eq.employee-1",
            "and" to "(day.gte.2028-02-01,day.lt.2028-03-01)"
        ), filter.params.mapValues { it.value.first() })
    }

    @Test fun attendanceMonthPreservesBothDateBoundsInTransmittedParameters() {
        for ((month, nextMonth) in listOf(
            "2026-10-01" to "2026-11-01",
            "2026-09-01" to "2026-10-01",
            "2026-12-01" to "2027-01-01",
            "2028-02-01" to "2028-03-01"
        )) {
            val filter = PostgrestFilterBuilder(PropertyConversionMethod.NONE)
            filter.attendanceMonth("employee-1", month)
            val transmitted = filter.params.mapValues { it.value.first() }
            assertEquals(mapOf(
                "user_id" to "eq.employee-1",
                "and" to "(giorno.gte.$month,giorno.lt.$nextMonth)"
            ), transmitted)
        }
    }

    @Test fun calendarAbsenceTypesMatchTheWebAttendanceRules() {
        assertEquals("Mutua", calendarAbsenceLabel("Mutua"))
        assertEquals("Mutua", calendarAbsenceLabel("Malattia"))
        assertEquals("Permesso", calendarAbsenceLabel("Permesso retribuito"))
        assertEquals("Ferie", calendarAbsenceLabel("Ferie estive"))
        assertEquals("Aspettativa", calendarAbsenceLabel("Aspettativa"))
        assertEquals("Maternità", calendarAbsenceLabel("Congedo maternità"))
        assertEquals(null, calendarAbsenceLabel("Chiusura aziendale"))
        assertEquals(null, calendarAbsenceLabel("Permessivo"))
    }

    @Test fun calendarAbsenceRespectsEmployeeTargeting() {
        assertEquals(true, calendarAbsenceAppliesToEmployee(null, "employee-1"))
        assertEquals(true, calendarAbsenceAppliesToEmployee(emptyList(), "employee-1"))
        assertEquals(true, calendarAbsenceAppliesToEmployee(listOf("employee-1"), "employee-1"))
        assertEquals(false, calendarAbsenceAppliesToEmployee(listOf("employee-2"), "employee-1"))
    }

    @Test fun attendanceHourBandsMatchWebsiteAcrossShortShiftsMultiplePunchesAndMidnight() {
        fun row(
            day: String,
            shiftDay: String,
            entry: String,
            exit: String,
            startedAt: String,
            endedAt: String,
            hours: Double,
            breakMinutes: Int = 0,
            calculationVersion: Int = 2,
            breakStart: String = "",
            breakEnd: String = ""
        ) = AttendanceHoursRow(
            userId = "employee-1",
            day = day,
            shiftDay = shiftDay,
            entry = entry,
            exit = exit,
            exitDay = shiftDay,
            startedAt = startedAt,
            endedAt = endedAt,
            breakStart = breakStart,
            breakEnd = breakEnd,
            breakMinutes = breakMinutes,
            breakStartedAt = "",
            breakEndedAt = "",
            calculationVersion = calculationVersion,
            hours = hours
        )

        val short = attendanceHoursBreakdown(listOf(
            row("2026-11-06", "2026-11-06", "17:00", "18:30",
                "2026-11-06T16:00:00Z", "2026-11-06T17:30:00Z", 1.5)
        ))
        assertEquals(1.5, short.ordinary, 0.001)
        assertEquals(0.0, short.overtime, 0.001)

        val fullDay = attendanceHoursBreakdown(listOf(
            row("2026-11-06", "2026-11-06", "08:00", "16:00",
                "2026-11-06T07:00:00Z", "2026-11-06T15:00:00Z", 8.0),
            row("2026-11-06", "2026-11-06", "17:00", "18:30",
                "2026-11-06T16:00:00Z", "2026-11-06T17:30:00Z", 1.5)
        ))
        assertEquals(8.0, fullDay.ordinary, 0.001)
        assertEquals(1.5, fullDay.overtime, 0.001)

        val weekendNight = attendanceHoursBreakdown(listOf(
            row("2026-11-07", "2026-11-07", "23:00", "01:00",
                "2026-11-07T22:00:00Z", "2026-11-08T00:00:00Z", 1.0),
            row("2026-11-08", "2026-11-07", "23:00", "01:00",
                "2026-11-07T22:00:00Z", "2026-11-08T00:00:00Z", 1.0)
        ))
        assertEquals(2.0, weekendNight.festive, 0.001)
        assertEquals(2.0, weekendNight.night, 0.001)
        assertEquals(2.0, weekendNight.festiveNight, 0.001)
        assertEquals(2.0, weekendNight.total, 0.001)

        val unknownPause = attendanceHoursBreakdown(listOf(
            row("2026-11-06", "2026-11-06", "20:00", "06:00",
                "2026-11-06T19:00:00Z", "2026-11-07T05:00:00Z", 9.0,
                breakMinutes = 60, calculationVersion = 1)
        ))
        assertEquals(1, unknownPause.unverifiedRows)
        assertEquals(9.0, unknownPause.unverifiedHours, 0.001)
        assertEquals(0.0, unknownPause.ordinary, 0.001)
        assertEquals(0.0, unknownPause.overtime, 0.001)
    }

    @Test fun attendanceTimesHideSecondsAndFractions() {
        for (value in listOf("08:15", "08:15:23", "08:15:23.123456")) {
            assertEquals("08:15", attendanceTime(value))
        }
        assertEquals("", attendanceTime(null))
        assertEquals("", attendanceTime(""))
        assertEquals("00:00", attendanceTime("00:00:59.999999"))
    }

    private val date = LocalDate.of(2026, 10, 25)
    private val entry = AttendanceEntry("attendance", date.toString(), "normale", "approved", "08:00:00", "", "", "", 0, 0.0)

    private fun task(id: String, status: String = "da_fare", dates: List<String> = listOf(date.toString()), time: String = "") =
        EmployeeTask(id, id, "", "", "", "", "", "", emptyList(), status, "media", null, null, time, "", dates, 0, "", "")

    @Test fun emptyAttendanceOffersEntry() {
        assertEquals(AttendancePhase.NOT_STARTED, attendancePhase(null))
        assertEquals(AttendancePhase.NOT_STARTED, attendancePhase(entry.copy(checkIn = "")))
    }

    @Test fun openAttendanceOffersExit() {
        assertEquals(AttendancePhase.WORKING, attendancePhase(entry))
    }

    @Test fun openBreakOffersResume() {
        assertEquals(AttendancePhase.ON_BREAK, attendancePhase(entry.copy(breakStart = "12:00")))
    }

    @Test fun completedBreakOffersExit() {
        assertEquals(AttendancePhase.WORKING, attendancePhase(entry.copy(breakStart = "12:00", breakEnd = "13:00")))
    }

    @Test fun manualBreakStopsNetTimerAndResumesWithoutAnotherEntry() {
        val pause = entry.copy(
            date = "2026-10-31", shiftDate = "2026-10-31", checkIn = "20:00:00",
            startedAt = "2026-10-31T19:00:00Z", calculationVersion = 2,
            breakStart = "23:45:00", breakStartedAt = "2026-10-31T22:45:00Z"
        )
        assertEquals(AttendancePhase.ON_BREAK, attendancePhase(pause))
        assertEquals(225L, workedMinutes(pause, Instant.parse("2026-11-01T00:15:00Z")))
        assertEquals(225L, workedMinutes(pause, Instant.parse("2026-11-01T00:45:00Z")))
        val resumed = pause.copy(breakEnd = "00:15:00", breakEndedAt = "2026-10-31T23:15:00Z", breakMinutes = 30)
        assertEquals(AttendancePhase.WORKING, attendancePhase(resumed))
        assertEquals(330L, workedMinutes(resumed, Instant.parse("2026-11-01T01:00:00Z")))
    }

    @Test fun manualBreakUsesActualDurationAcrossRepeatedDstHour() {
        val pause = entry.copy(
            shiftDate = "2026-10-24", checkIn = "20:00:00", startedAt = "2026-10-24T18:00:00Z",
            calculationVersion = 2, breakStart = "02:30:00", breakEnd = "02:30:00",
            breakStartedAt = "2026-10-25T00:30:00Z", breakEndedAt = "2026-10-25T01:30:00Z", breakMinutes = 60
        )
        assertEquals(480L, workedMinutes(pause, Instant.parse("2026-10-25T03:00:00Z")))
    }

    @Test fun finishedAttendanceCannotBeClockedAgain() {
        assertEquals(AttendancePhase.FINISHED, attendancePhase(entry.copy(checkOut = "17:00", breakStart = "12:00")))
    }

    @Test fun todayExcludesCompletedAndCancelledTasks() {
        val tasks = listOf(task("active"), task("complete", "completato"), task("complete2", "completata"), task("cancel", "annullato"), task("cancel2", "annullata"))
        assertEquals(listOf("active"), tasksForDay(tasks, date).map { it.id })
    }

    @Test fun todayIncludesInProgressTasksWithoutPlannedDates() {
        assertEquals(listOf("legacy", "ongoing"), tasksForDay(listOf(task("ongoing", "in_corso", emptyList()), task("legacy", "in-corso", emptyList())), date).map { it.id })
    }

    @Test fun todayDoesNotIncludeUnscheduledOrFutureTasks() {
        assertEquals(emptyList<EmployeeTask>(), tasksForDay(listOf(task("none", dates = emptyList()), task("future", dates = listOf(date.plusDays(1).toString()))), date))
    }

    @Test fun ongoingTasksComeFirstThenPlannedTime() {
        val tasks = listOf(task("late", time = "14:00"), task("no-time"), task("early", time = "08:00"), task("ongoing", "in_corso", time = "18:00"))
        assertEquals(listOf("ongoing", "early", "late", "no-time"), tasksForDay(tasks, date).map { it.id })
    }

    @Test fun finishedTaskFlagDoesNotHideReview() {
        assertFalse(task("review", "revisione").isFinished)
    }

    @Test fun dateIsFormattedForItalianReaders() {
        assertEquals("25 ott 2026", displayDate("2026-10-25T09:00:00"))
        assertEquals("invalid-date", displayDate("invalid-date"))
    }

    @Test fun taskSchedulesKeepPerDateTimesAndFindOnlyTheNextUpcomingVisit() {
        val schedules = decodeTaskSchedules(
            Json.parseToJsonElement(
                """[{"data":"2026-12-14","ora_inizio":"08:00","ora_fine":"09:00"},
                    {"data":"2026-12-16","ora_inizio":"10:30","ora_fine":"12:00"},
                    {"data":"2026-12-18","giornata_intera":true}]"""
            ),
            "2026-12-14",
            "2026-12-18",
            "",
            ""
        )
        assertEquals(3, schedules.size)
        assertEquals("09:00", schedules.first().endTime)
        assertEquals("2026-12-16", nextTaskSchedule(schedules, LocalDateTime.parse("2026-12-16T10:00:00"))?.date)
        assertEquals("2026-12-18", nextTaskSchedule(schedules, LocalDateTime.parse("2026-12-16T10:30:01"))?.date)
        assertEquals("2026-12-18", nextTaskSchedule(schedules, LocalDateTime.parse("2026-12-18T16:00:00"))?.date)
        assertEquals(null, nextTaskSchedule(schedules, LocalDateTime.parse("2026-12-19T00:00:00")))
        val legacy = decodeTaskSchedules(null, "2026-12-21", "2026-12-21", "08:00:00", "09:00:00")
        assertEquals(TaskSchedule("2026-12-21", "08:00", "09:00"), legacy.single())
        assertEquals("Manutenzione", taskInterventionLabel("maintenance", "Controllo"))
        assertEquals("Rientro", taskInterventionLabel("return", "Intervento"))
        assertEquals("Rientro", taskInterventionLabel("", "Rientro - Impianto"))
        assertEquals("Intervento collegato", taskInterventionLabel("", "Intervento"))
        assertEquals("Manutenzione", taskInterventionLabel("", "Manutenzione annuale"))
    }

    @Test fun malformedTaskSchedulesAndOversizedDateRangesFailExplicitly() {
        assertThrows(IllegalArgumentException::class.java) {
            decodeTaskSchedules(JsonPrimitive("non-json"), null, null, "", "")
        }
        assertThrows(IllegalArgumentException::class.java) {
            decodeTaskSchedules(
                Json.parseToJsonElement("""[{"data":"2026-02-30","ora_inizio":"08:00"}]"""),
                null, null, "", ""
            )
        }
        assertThrows(IllegalArgumentException::class.java) {
            decodeTaskSchedules(
                Json.parseToJsonElement("""[{"data":"2026-12-01","ora_inizio":"venticinque"}]"""),
                null, null, "", ""
            )
        }
        assertThrows(IllegalArgumentException::class.java) {
            decodeTaskSchedules(null, "2024-01-01", "2026-01-01", "", "")
        }
        val tooManyDays = JsonArray(List(368) { Json.parseToJsonElement("""{"data":"2026-01-01"}""") })
        assertThrows(IllegalArgumentException::class.java) {
            decodeTaskSchedules(tooManyDays, null, null, "", "")
        }
    }

    @Test fun visitKindFallbackRequiresAnExactMissingVisitKindColumnError() {
        assertTrue(isMissingVisitKindColumn(
            "PGRST204", "Could not find the 'visit_kind' column of 'tasks' in the schema cache"
        ))
        assertTrue(isMissingVisitKindColumn("42703", "column tasks.visit_kind does not exist"))
        assertFalse(isMissingVisitKindColumn("PGRST204", "Could not find the 'assigned_user' column"))
        assertFalse(isMissingVisitKindColumn("42703", "column tasks.titolo does not exist"))
        assertFalse(isMissingVisitKindColumn("42501", "column tasks.visit_kind does not exist"))
    }

    private fun at(hour: Int, minute: Int = 0) = date.atTime(hour, minute).atZone(ZoneId.of("Europe/Rome")).toInstant()

    @Test fun liveHoursNeverDeductConfiguredBreak() {
        assertEquals(300L, workedMinutes(entry, at(13)))
    }

    @Test fun completedZeroMinuteBreakDoesNotDeductConfiguredBreak() {
        assertEquals(300L, workedMinutes(entry.copy(breakStart = "12:00", breakEnd = "12:00", breakMinutes = 0), at(13)))
    }

    @Test fun longOpenBreakDoesNotCountAsWork() {
        assertEquals(240L, workedMinutes(entry.copy(breakStart = "12:00"), at(14)))
    }

    @Test fun finishedHoursComeFromRecordedValue() {
        assertEquals(480L, workedMinutes(entry.copy(checkOut = "17:00", workedHours = 8.0), at(12)))
    }

    @Test fun netHoursNeverBecomeNegative() {
        assertEquals(15L, workedMinutes(entry, at(8, 15)))
    }

    @Test fun overnightShiftUsesCompleteTimestamps() {
        val night = entry.copy(startedAt = "2026-10-27T19:00:00Z", calculationVersion = 2)
        assertEquals(360L, workedMinutes(night, Instant.parse("2026-10-28T01:00:00Z")))
    }

    @Test fun dstUsesElapsedTimeRatherThanClockDifference() {
        assertEquals(540L, workedMinutes(entry.copy(startedAt = "2026-10-24T18:00:00Z"), Instant.parse("2026-10-25T03:00:00Z")))
        assertEquals(420L, workedMinutes(entry.copy(startedAt = "2026-03-28T19:00:00Z"), Instant.parse("2026-03-29T02:00:00Z")))
    }

    @Test fun legacyOpenSelectionSurvivesRefreshAndFallsBackAfterClosure() {
        val latest = entry.copy(id = "latest")
        val older = entry.copy(id = "older", date = "2026-09-23")
        assertEquals(latest, selectedOpenAttendance(listOf(latest, older), null))
        assertEquals(older, selectedOpenAttendance(listOf(latest, older), "older"))
        assertEquals(latest, selectedOpenAttendance(listOf(latest), "older"))
        assertEquals(null, selectedOpenAttendance(emptyList(), "older"))
    }

    @Test fun oldOpenShiftsAreNotPresentedAsConfirmedWorkingHours() {
        val night = entry.copy(startedAt = "2026-10-27T19:00:00Z")
        assertFalse(attendanceNeedsReview(night, Instant.parse("2026-10-28T01:00:00Z")))
        assertEquals(true, attendanceNeedsReview(night, Instant.parse("2026-10-28T15:00:00Z")))
        assertFalse(attendanceNeedsReview(night.copy(checkOut = "02:00"), Instant.parse("2026-10-29T01:00:00Z")))
    }
}
