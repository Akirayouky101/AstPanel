import Foundation

struct TaskWorkSummary: Decodable {
    let rootTaskId: UUID
    let visibilityUnverified: Bool
    let sessions: [Session]

    struct Session: Decodable, Identifiable {
        let id: UUID
        let taskId: UUID
        let taskTitle: String?
        let visitKind: String?
        let userId: UUID
        let userName: String?
        let startedAt: Date
        let endedAt: Date?
        let pauses: [Pause]
    }

    struct Pause: Decodable {
        let startedAt: Date
        let endedAt: Date?
    }

    struct Interval {
        let start: Date
        let end: Date?
        let startsAtDayBoundary: Bool
        let endsAtDayBoundary: Bool
    }

    struct DaySession {
        let session: Session
        var work: [Interval] = []
        var pauses: [Interval] = []
        var seconds: TimeInterval {
            work.reduce(0) { total, interval in
                total + (interval.end.map { $0.timeIntervalSince(interval.start) } ?? 0)
            }
        }
    }

    struct Day {
        let date: Date
        let sessions: [DaySession]
        var seconds: TimeInterval { sessions.reduce(0) { $0 + $1.seconds } }
    }

    struct Person {
        let id: UUID
        let name: String
        let days: [Day]
        let seconds: TimeInterval
        let partial: Bool
        let openSessions: [Session]
    }

    static func needsSummary(taskExists: Bool, previousProgress: Int, previousStatus: String,
                             newProgress: Int, newStatus: String) -> Bool {
        taskExists && previousProgress < 100 && previousStatus != "completato"
            && (newProgress >= 100 || newStatus == "completato")
    }

    static func decode(_ data: Data) throws -> TaskWorkSummary {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
                throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(), debugDescription: "Timestamp non valido")
            }
            return date
        }
        let result = try decoder.decode(TaskWorkSummary.self, from: data)
        for session in result.sessions {
            guard session.endedAt.map({ $0 >= session.startedAt }) ?? true else {
                throw SummaryError.invalidIntervals
            }
            var cursor = session.startedAt
            var hasOpenPause = false
            for pause in session.pauses {
                guard !hasOpenPause, pause.startedAt >= cursor,
                      session.endedAt.map({ pause.startedAt <= $0 }) ?? true else {
                    throw SummaryError.invalidIntervals
                }
                if let end = pause.endedAt {
                    guard end >= pause.startedAt, session.endedAt.map({ end <= $0 }) ?? true else {
                        throw SummaryError.invalidIntervals
                    }
                    cursor = end
                } else {
                    guard session.endedAt == nil else { throw SummaryError.invalidIntervals }
                    hasOpenPause = true
                }
            }
        }
        return result
    }

    enum SummaryError: LocalizedError {
        case invalidIntervals
        var errorDescription: String? { "Intervalli della risposta non validi." }
    }

    func groupedByClassification() -> [(String, [Person])] {
        let historical = sessions.filter {
            $0.taskId != rootTaskId && !["initial", "return", "maintenance"].contains($0.visitKind ?? "")
        }
        let work = sessions.filter {
            $0.taskId == rootTaskId || ["initial", "return"].contains($0.visitKind ?? "")
        }
        let maintenance = sessions.filter { $0.taskId != rootTaskId && $0.visitKind == "maintenance" }
        return [("Lavorazione", work), ("Manutenzione · ore separate", maintenance), ("Interventi storici non classificati · ore separate", historical)]
            .filter { !$0.1.isEmpty }
            .map { ($0.0, TaskWorkSummary(rootTaskId: rootTaskId, visibilityUnverified: visibilityUnverified, sessions: $0.1).people()) }
    }

    func people() -> [Person] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return Dictionary(grouping: sessions, by: \.userId).map { userID, sessions in
            var grouped: [Date: [UUID: DaySession]] = [:]
            for session in sessions {
                func add(_ date: Date, interval: Interval, work: Bool) {
                    var item = grouped[date]?[session.id] ?? DaySession(session: session)
                    if work {
                        item.work.append(interval)
                    } else {
                        item.pauses.append(interval)
                    }
                    grouped[date, default: [:]][session.id] = item
                }
                func split(_ from: Date, _ to: Date, work: Bool) {
                    var start = from
                    while start < to {
                        let day = calendar.startOfDay(for: start)
                        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                        let finish = min(to, next)
                        add(day, interval: Interval(start: start, end: finish,
                                                    startsAtDayBoundary: start != from,
                                                    endsAtDayBoundary: finish != to), work: work)
                        start = finish
                    }
                }
                var cursor = session.startedAt
                for pause in session.pauses {
                    split(cursor, pause.startedAt, work: true)
                    if let end = pause.endedAt {
                        split(pause.startedAt, end, work: false)
                        cursor = end
                    } else {
                        add(calendar.startOfDay(for: pause.startedAt),
                            interval: Interval(start: pause.startedAt, end: nil,
                                               startsAtDayBoundary: false, endsAtDayBoundary: false),
                            work: false)
                    }
                }
                if let end = session.endedAt {
                    split(cursor, end, work: true)
                } else if !session.pauses.contains(where: { $0.endedAt == nil }) {
                    add(calendar.startOfDay(for: cursor),
                        interval: Interval(start: cursor, end: nil,
                                           startsAtDayBoundary: false, endsAtDayBoundary: false),
                        work: true)
                }
            }
            let days = grouped.keys.sorted().map { day in
                Day(date: day, sessions: grouped[day]!.values.sorted { $0.session.startedAt < $1.session.startedAt })
            }
            let name = sessions.compactMap(\.userName).first(where: { !$0.isEmpty }) ?? "Utente \(userID.uuidString)"
            let openSessions = sessions.filter { $0.endedAt == nil }.sorted { $0.startedAt < $1.startedAt }
            return Person(id: userID, name: name, days: days,
                          seconds: days.reduce(0) { $0 + $1.seconds },
                          partial: !openSessions.isEmpty, openSessions: openSessions)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
