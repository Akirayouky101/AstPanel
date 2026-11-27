package it.zgimpianti.dipendenti

import it.zgimpianti.dipendenti.data.AttendanceEntry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId

class ClockReminderScheduleTest {
    @Test fun remindersAreLimitedToWeekdays() {
        assertTrue(isWorkingDay(LocalDate.of(2026, 10, 30)))
        assertEquals(false, isWorkingDay(LocalDate.of(2026, 10, 31)))
        assertEquals(false, isWorkingDay(LocalDate.of(2026, 11, 1)))
    }

    @Test fun missingEntryDoesNotCreateAWeekendReminder() {
        val saturday = LocalDate.of(2026, 10, 31).atTime(9, 0)
            .atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val sunday = LocalDate.of(2026, 11, 1).atTime(9, 0)
            .atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()

        assertNull(nextReminderPlan(null, 60, saturday))
        assertNull(nextReminderPlan(null, 60, sunday))
    }

    @Test fun activeWeekendShiftCanRemindExitWithoutFixedLunch() {
        val saturday = LocalDate.of(2026, 10, 31)
        val now = saturday.atTime(13, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val attendance = AttendanceEntry(
            id = "test",
            date = saturday.toString(),
            type = "normale",
            approvalStatus = "approved",
            checkIn = "08:00:00",
            checkOut = "",
            breakStart = "",
            breakEnd = "",
            breakMinutes = 0,
            workedHours = 0.0
        )

        val plan = nextReminderPlan(attendance, 60, now)
        assertEquals(ClockReminderStage.END_DAY, plan?.stage)
    }

    @Test fun missingEntryHasNoFixedSchedule() {
        val friday = LocalDate.of(2026, 10, 30).atTime(9, 0)
            .atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()

        val plan = nextReminderPlan(null, 60, friday)

        assertNull(plan)
    }
}
