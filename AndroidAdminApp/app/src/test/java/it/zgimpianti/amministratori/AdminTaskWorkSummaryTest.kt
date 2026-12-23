package it.zgimpianti.amministratori

import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

class AdminTaskWorkSummaryTest {
    @Test fun historicalHoursAreNotMixedWithClassifiedHours() {
        val common = session("1", "root", "Anna", "2026-12-11T07:00:00Z", "2026-12-11T08:00:00Z")
        val summary = TaskWorkSummary("root", true, listOf(common, common.copy(id = "2", taskId = "old"),
            common.copy(id = "3", taskId = "maintenance", visitKind = "maintenance")))
        val groups = groupedTaskWork(summary)
        assertEquals(listOf(3600L, 3600L, 3600L), groups.map { it.second.single().seconds })
        assertEquals("Intervento storico", visitLabel(null))
        assertEquals("Manutenzione", visitLabel("maintenance"))
    }
    private fun session(id: String, task: String, user: String, start: String, end: String?,
                        pauses: List<TaskWorkPause> = emptyList()) =
        TaskWorkSession(id, task, task, user, user, start, end, pauses)

    @Test fun totalsIncludeInitialReturnsOtherPeopleAndNetDays() {
        val summary = TaskWorkSummary("root", true, listOf(
            session("1", "root", "Anna", "2026-12-11T07:00:00Z", "2026-12-11T11:00:00Z",
                listOf(TaskWorkPause("2026-12-11T09:00:00Z", "2026-12-11T09:30:00Z"))),
            session("2", "return", "Anna", "2026-12-10T07:00:00Z", "2026-12-10T09:00:00Z"),
            session("3", "return", "Mario", "2026-12-10T07:00:00Z", "2026-12-10T08:00:00Z")
        ))
        val people = summarizeTaskWork(summary)
        val byId = people.associateBy { it.id }
        assertEquals(19800L, byId.getValue("Anna").seconds)
        assertEquals(3600L, byId.getValue("Mario").seconds)
        assertFalse(byId.getValue("Anna").partial)
        assertEquals(setOf("root", "return"), byId.getValue("Anna").slices.map { it.session.taskId }.toSet())
        assertEquals(listOf(10800L, 12600L), workDayTotals(people).map { it.seconds })
    }

    @Test fun openSessionsCountOnlyWorkBoundedByRecordedPauseStarts() {
        val summary = TaskWorkSummary("root", true, listOf(
            session("1", "root", "Anna", "2026-12-11T10:00:00Z", null,
                listOf(TaskWorkPause("2026-12-11T10:30:00Z", "2026-12-11T11:00:00Z"),
                    TaskWorkPause("2026-12-11T11:20:00Z", null))),
            session("2", "root", "Mario", "2026-12-11T10:00:00Z", null),
            session("3", "return", "Luigi", "2026-12-11T10:00:00Z", null,
                listOf(TaskWorkPause("2026-12-11T10:15:00Z", "2026-12-11T10:30:00Z")))
        ))
        val people = summarizeTaskWork(summary).associateBy { it.id }
        assertEquals(3000L, people.getValue("Anna").seconds)
        assertEquals(0L, people.getValue("Mario").seconds)
        assertEquals(900L, people.getValue("Luigi").seconds)
        assertTrue(people.values.all { it.partial })
        val openPause = people.getValue("Anna").slices.single { it.kind == WorkSliceKind.PAUSE && it.end == null }
        assertNull(openPause.session.endedAt)
        assertTrue(people.getValue("Mario").slices.single().kind == WorkSliceKind.OPEN)
        assertEquals(3900L, workDayTotals(people.values.toList()).single().seconds)
        assertTrue(workDayTotals(people.values.toList()).single().partial)
    }

    @Test fun splitsWorkAndPausesAtRomeMidnight() {
        val summary = TaskWorkSummary("root", true, listOf(
            session("1", "root", "Anna", "2026-12-10T22:30:00Z", "2026-12-11T00:30:00Z",
                listOf(TaskWorkPause("2026-12-10T22:50:00Z", "2026-12-10T23:20:00Z")))))
        val people = summarizeTaskWork(summary)
        assertEquals(listOf(LocalDate.parse("2026-12-10"), LocalDate.parse("2026-12-11")), workDayTotals(people).map { it.day })
        assertEquals(listOf(1200L, 4200L), workDayTotals(people).map { it.seconds })
        assertEquals(2, people.single().slices.count { it.kind == WorkSliceKind.PAUSE })
    }

    @Test fun openPauseAtMidnightDoesNotInventAnotherDayOrEnd() {
        val summary = TaskWorkSummary("root", true, listOf(
            session("1", "root", "Anna", "2026-12-10T22:30:00Z", null,
                listOf(TaskWorkPause("2026-12-10T23:00:00Z", null)))))
        val people = summarizeTaskWork(summary)
        assertEquals(listOf(1800L, 0L), workDayTotals(people).map { it.seconds })
        assertTrue(people.single().slices.filter { it.kind != WorkSliceKind.WORK }.all { it.end == null })
    }

    @Test fun splitsOnDstDayUsingRealElapsedTime() {
        val summary = TaskWorkSummary("root", true, listOf(
            session("1", "root", "Anna", "2026-03-28T22:30:00Z", "2026-03-29T22:30:00Z")))
        assertEquals(listOf(1800L, 23 * 3600L, 1800L), workDayTotals(summarizeTaskWork(summary)).map { it.seconds })
    }

    @Test fun decodesRpcAndRejectsInvalidOrOverlappingPauses() {
        val summary = Json.decodeFromString<TaskWorkSummary>("""{"root_task_id":"r","visibility_unverified":true,"sessions":[
          {"id":"s","task_id":"r","task_title":"Iniziale","user_id":"u","user_name":"Anna",
           "started_at":"2026-12-11T10:00:00Z","ended_at":null,"pauses":[{"started_at":"2026-12-11T09:00:00Z","ended_at":null}]}]}""")
        assertThrows(IllegalArgumentException::class.java) { summarizeTaskWork(summary) }
        val overlapping = TaskWorkSummary("root", true, listOf(session("1", "root", "Anna",
            "2026-12-11T10:00:00Z", "2026-12-11T12:00:00Z", listOf(
                TaskWorkPause("2026-12-11T10:30:00Z", "2026-12-11T11:00:00Z"),
                TaskWorkPause("2026-12-11T10:45:00Z", "2026-12-11T11:15:00Z")))))
        assertThrows(IllegalArgumentException::class.java) { summarizeTaskWork(overlapping) }
    }
}
