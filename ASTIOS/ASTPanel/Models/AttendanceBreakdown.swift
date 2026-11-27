import Foundation

struct AttendanceWorkInterval: Sendable {
    let userID: String
    let day: String
    let shiftDay: String
    let entry: String?
    let exit: String?
    let exitDay: String?
    let startedAt: String?
    let endedAt: String?
    let breakStart: String?
    let breakEnd: String?
    let breakMinutes: Int?
    let breakStartedAt: String?
    let breakEndedAt: String?
    let calculationVersion: Int?
    let hours: Double?
}

struct AttendanceHoursBreakdown: Sendable {
    let total: Double
    let ordinary: Double
    let overtime: Double
    let festive: Double
    let night: Double
    let festiveNight: Double
    let unverifiedRows: Int
    let unverifiedHours: Double

    static func byEmployeeDay(_ rows: [AttendanceWorkInterval]) -> [String: AttendanceHoursBreakdown] {
        Dictionary(grouping: rows, by: { "\($0.userID):\($0.day)" })
            .mapValues(calculate)
    }

    static func calculate(_ rows: [AttendanceWorkInterval]) -> AttendanceHoursBreakdown {
        var total = 0.0
        var ordinary = 0.0
        var overtime = 0.0
        var festive = 0.0
        var night = 0.0
        var festiveNight = 0.0
        var unverifiedRows = 0
        var unverifiedHours = 0.0
        var days: [String: DayTotals] = [:]

        for row in rows {
            if (row.entry?.isEmpty != false && row.startedAt?.isEmpty != false) { continue }
            guard let day = parseDay(row.day) else { continue }
            let hours = row.hours.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
            total += hours
            let key = "\(row.userID):\(row.day)"
            var totals = days[key] ?? DayTotals(day: day)
            totals.total += hours

            if let rowNight = nightHours(row) {
                let nightForDay = min(hours, rowNight)
                totals.daytime += max(0, hours - nightForDay)
                totals.night += nightForDay
            } else {
                unverifiedRows += 1
                unverifiedHours += hours
                totals.unverified = true
            }
            days[key] = totals
        }

        let calendar = romeCalendar()
        for day in days.values {
            night += day.night
            let weekday = calendar.component(.weekday, from: day.day)
            if weekday == 1 || weekday == 7 {
                festive += day.total
                festiveNight += day.night
            } else if !day.unverified {
                ordinary += min(day.daytime, 8)
                overtime += max(0, day.daytime - 8)
            }
        }

        return AttendanceHoursBreakdown(
            total: total,
            ordinary: ordinary,
            overtime: overtime,
            festive: festive,
            night: night,
            festiveNight: festiveNight,
            unverifiedRows: unverifiedRows,
            unverifiedHours: unverifiedHours
        )
    }

    private struct DayTotals {
        let day: Date
        var total = 0.0
        var daytime = 0.0
        var night = 0.0
        var unverified = false
    }

    private static let zone = TimeZone(identifier: "Europe/Rome")!

    private static func nightHours(_ row: AttendanceWorkInterval) -> Double? {
        let entry = row.entry ?? ""
        let startedAt = row.startedAt ?? ""
        if entry.isEmpty && startedAt.isEmpty { return 0 }
        let exit = row.exit ?? ""
        let endedAt = row.endedAt ?? ""
        if exit.isEmpty && endedAt.isEmpty { return nil }
        guard let shiftDay = parseDay(row.shiftDay) else { return nil }

        let start: Date
        if !startedAt.isEmpty {
            guard let parsed = parseInstant(startedAt) else { return nil }
            start = parsed
        } else {
            guard let parsed = localInstant(day: shiftDay, clock: entry) else { return nil }
            start = parsed
        }

        var end: Date
        if !endedAt.isEmpty {
            guard let parsed = parseInstant(endedAt) else { return nil }
            end = parsed
        } else {
            var exitDay = parseDay(row.exitDay ?? "") ?? shiftDay
            guard var parsed = localInstant(day: exitDay, clock: exit) else { return nil }
            if row.exitDay?.isEmpty != false && parsed <= start {
                exitDay = calendarDate(byAdding: 1, to: exitDay)
                guard let nextDayExit = localInstant(day: exitDay, clock: exit) else { return nil }
                parsed = nextDayExit
            }
            end = parsed
        }
        guard end > start else { return nil }

        var from = start
        var to = end
        if row.calculationVersion == 2, let segmentDay = parseDay(row.day),
           let segmentStart = localInstant(day: segmentDay, clock: "00:00"),
           let segmentEnd = localInstant(day: calendarDate(byAdding: 1, to: segmentDay), clock: "00:00") {
            from = max(from, segmentStart)
            to = min(to, segmentEnd)
        }

        var windows: [(Date, Date)] = []
        var date = calendarDate(byAdding: -1, to: dateKey(from))
        let lastDate = dateKey(to)
        while date <= lastDate {
            guard let windowStart = localInstant(day: date, clock: "22:00"),
                  let windowEnd = localInstant(day: calendarDate(byAdding: 1, to: date), clock: "06:00") else {
                return nil
            }
            windows.append((windowStart, windowEnd))
            date = calendarDate(byAdding: 1, to: date)
        }
        let gross = windows.reduce(0.0) { $0 + overlap(from, to, $1.0, $1.1) }
        if gross == 0 { return 0 }

        let pauseStart: Date?
        if let value = row.breakStartedAt, !value.isEmpty {
            guard let parsed = parseInstant(value) else { return nil }
            pauseStart = parsed
        } else if let value = row.breakStart, !value.isEmpty {
            guard var parsed = localInstant(day: shiftDay, clock: value) else { return nil }
            if parsed < start {
                guard let nextDay = localInstant(day: calendarDate(byAdding: 1, to: shiftDay), clock: value) else {
                    return nil
                }
                parsed = nextDay
            }
            pauseStart = parsed
        } else {
            pauseStart = nil
        }

        guard let pauseStart else {
            return (row.breakMinutes ?? 0) > 0 ? nil : gross / 3600
        }
        let pauseEnd: Date
        if let value = row.breakEndedAt, !value.isEmpty {
            guard let parsed = parseInstant(value) else { return nil }
            pauseEnd = parsed
        } else if let value = row.breakEnd, !value.isEmpty {
            let pauseDay = dateKey(pauseStart)
            guard var parsed = localInstant(day: pauseDay, clock: value) else { return nil }
            if parsed < pauseStart {
                guard let nextDay = localInstant(day: calendarDate(byAdding: 1, to: pauseDay), clock: value) else {
                    return nil
                }
                parsed = nextDay
            }
            pauseEnd = parsed
        } else {
            return nil
        }
        guard pauseEnd >= pauseStart else { return nil }

        let deduction = windows.reduce(0.0) {
            $0 + overlap(max(from, pauseStart), min(to, pauseEnd), $1.0, $1.1)
        }
        return max(0, gross - deduction) / 3600
    }

    private static func overlap(_ from: Date, _ to: Date, _ windowStart: Date, _ windowEnd: Date) -> Double {
        max(0, min(to, windowEnd).timeIntervalSince(max(from, windowStart)))
    }

    private static func parseInstant(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    private static func localInstant(day: Date, clock: String) -> Date? {
        guard clock.count >= 5 else { return nil }
        let parts = clock.prefix(8).split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        let calendar = romeCalendar()
        var components = DateComponents()
        components.year = calendar.component(.year, from: day)
        components.month = calendar.component(.month, from: day)
        components.day = calendar.component(.day, from: day)
        components.hour = parts[0]
        components.minute = parts[1]
        components.second = parts.count > 2 ? parts[2] : 0
        return romeCalendar().date(from: components)
    }

    private static func parseDay(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }

    private static func dateKey(_ date: Date) -> Date {
        romeCalendar().startOfDay(for: date)
    }

    private static func calendarDate(byAdding days: Int, to date: Date) -> Date {
        romeCalendar().date(byAdding: .day, value: days, to: date)!
    }

    private static func romeCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}
