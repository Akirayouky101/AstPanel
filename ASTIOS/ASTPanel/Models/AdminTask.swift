import Foundation

struct AdminTask: Decodable, Identifiable, Sendable {
    let id: UUID
    let titolo: String?
    let descrizione: String?
    let stato: String?
    let visibile: Bool?
    let priorita: String?
    let categoria: String?
    let dataInizio: String?
    let scadenza: String?
    let oraInizio: String?
    let oraFine: String?
    let giornateJson: String?
    let progresso: Int?
    let noteProgresso: String?
    let oreStimate: Double?
    let costoStimato: Double?
    let indirizzoLavoro: String?
    let parentTaskId: UUID?
    let visitKind: String?
    let client: TaskClient?
    let assignedUser: TaskAssignee?
    let assignedTeam: TaskTeam?
    let taskAssignments: [TaskAssignment]?

    var title: String {
        titolo?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Lavorazione"
    }

    var status: String {
        stato ?? "da_fare"
    }

    var priority: String {
        priorita ?? "media"
    }

    var clientName: String? {
        client?.ragioneSociale
    }

    var assigneeNames: [String] {
        let multiNames = (taskAssignments ?? [])
            .compactMap(\.users)
            .filter { $0.ruolo != "esterno" }
            .map(\.displayName)
            .filter { !$0.isEmpty }

        if !multiNames.isEmpty {
            return multiNames
        }
        if let assignedUser {
            return [assignedUser.displayName].filter { !$0.isEmpty }
        }
        if let assignedTeam {
            return [assignedTeam.nome]
        }
        return []
    }

    var calendarEntries: [TaskCalendarEntry] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        if let giornateJson,
           let data = giornateJson.data(using: .utf8),
           let schedules = try? decoder.decode([TaskSchedule].self, from: data),
           !schedules.isEmpty {
            return schedules.compactMap { schedule in
                guard let date = schedule.data, Self.isISODate(date) else { return nil }
                return TaskCalendarEntry(
                    taskID: id,
                    date: date,
                    startTime: schedule.oraInizio,
                    endTime: schedule.oraFine
                )
            }
        }

        guard let startDate = dataInizio ?? scadenza, Self.isISODate(startDate) else {
            return []
        }
        let endDate = scadenza.flatMap { Self.isISODate($0) ? $0 : nil } ?? startDate
        guard let start = Self.date(from: startDate),
              let end = Self.date(from: endDate),
              start <= end else {
            return []
        }

        var entries: [TaskCalendarEntry] = []
        var date = start
        while date <= end {
            let weekday = Calendar.current.component(.weekday, from: date)
            if weekday != 1 && weekday != 7 {
                entries.append(
                    TaskCalendarEntry(
                        taskID: id,
                        date: Self.isoDate(from: date),
                        startTime: oraInizio,
                        endTime: oraFine
                    )
                )
            }
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: date) else {
                break
            }
            date = next
        }
        if entries.isEmpty && startDate == endDate {
            entries.append(TaskCalendarEntry(taskID: id, date: startDate, startTime: oraInizio, endTime: oraFine))
        }
        return entries
    }

    private static func isISODate(_ value: String) -> Bool {
        date(from: value) != nil
    }

    private static func date(from value: String) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone.current
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        return components.date
    }

    private static func isoDate(from date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

struct TaskClient: Decodable, Sendable {
    let id: UUID?
    let ragioneSociale: String?
}

struct TaskAssignee: Decodable, Sendable {
    let id: UUID?
    let nome: String?
    let cognome: String?

    var displayName: String {
        [nome, cognome].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

struct TaskTeam: Decodable, Sendable {
    let id: UUID?
    let nome: String
}

struct TaskAssignment: Decodable, Sendable {
    let userId: UUID?
    let users: TaskAssigneeWithRole?
}

struct TaskAssigneeWithRole: Decodable, Sendable {
    let nome: String?
    let cognome: String?
    let ruolo: String?

    var displayName: String {
        [nome, cognome].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

private struct TaskSchedule: Decodable {
    let data: String?
    let oraInizio: String?
    let oraFine: String?
}

struct TaskCalendarEntry: Identifiable, Sendable {
    let taskID: UUID
    let date: String
    let startTime: String?
    let endTime: String?

    var id: String {
        "\(taskID.uuidString)-\(date)-\(startTime ?? "")"
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
