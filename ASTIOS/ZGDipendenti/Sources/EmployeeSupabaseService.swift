import Foundation
import Security
import UIKit

struct EmployeeProfile: Decodable, Identifiable, Sendable {
    let id: String
    let nome: String
    let cognome: String
    let ruolo: String
    let stato: String
    let pausaPranzoMinuti: Int?
    let fotoProfilo: String?
    var firstLogin: Bool?

    enum CodingKeys: String, CodingKey {
        case id, nome, cognome, ruolo, stato
        case pausaPranzoMinuti = "pausa_pranzo_minuti"
        case fotoProfilo = "foto_profilo"
        case firstLogin = "first_login"
    }

    var displayName: String {
        [nome, cognome].filter { !$0.isEmpty }.joined(separator: " ")
    }

    func updatingPhoto(_ url: String) -> EmployeeProfile {
        EmployeeProfile(id: id, nome: nome, cognome: cognome, ruolo: ruolo, stato: stato,
                        pausaPranzoMinuti: pausaPranzoMinuti, fotoProfilo: url, firstLogin: firstLogin)
    }
}

enum EmployeeTaskWorkAction: String, Codable, Sendable {
    case start, pause, resume, finish

    var title: String {
        switch self {
        case .start: "Inizia lavorazione"
        case .pause: "Metti in pausa"
        case .resume: "Riprendi lavorazione"
        case .finish: "Termina lavorazione"
        }
    }
}

struct EmployeeTaskWorkPending: Codable, Equatable, Sendable {
    let id: UUID
    let taskID: UUID
    let userID: UUID
    let action: EmployeeTaskWorkAction
}

struct EmployeeTaskWorkJournal {
    var directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("EmployeeTaskWork", isDirectory: true)

    private func url(_ userID: UUID) -> URL {
        directory.appendingPathComponent("\(userID.uuidString).json")
    }

    func read(userID: UUID) throws -> EmployeeTaskWorkPending? {
        let file = url(userID)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let pending = try JSONDecoder().decode(EmployeeTaskWorkPending.self, from: Data(contentsOf: file))
        guard pending.userID == userID else { throw EmployeeTaskWorkError.invalidState }
        return pending
    }

    func save(_ pending: EmployeeTaskWorkPending) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(pending).write(to: url(pending.userID), options: .atomic)
        guard try read(userID: pending.userID) == pending else { throw EmployeeTaskWorkError.invalidState }
    }

    func remove(userID: UUID) throws {
        try FileManager.default.removeItem(at: url(userID))
    }
}

enum EmployeeTaskWorkError: LocalizedError {
    case invalidState
    var errorDescription: String? { "Dati della timbratura lavoro non validi. Controlli disabilitati." }
}

struct EmployeeTaskWorkRejection: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    static func databaseResponse(status: Int, data: Data) -> Self? {
        struct Payload: Decodable {
            let code: String
            let message: String
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        let allowed: Bool
        switch (status, payload.code) {
        case (403, "42501"):
            allowed = ["Accesso non consentito.", "Lavorazione non assegnata."].contains(payload.message)
        case (400, "22023"):
            allowed = [
                "Azione non valida.", "La lavorazione non è aperta.",
                "Nessuna sessione aperta su questa lavorazione.",
                "La sessione è già in pausa.", "La sessione non è in pausa."
            ].contains(payload.message)
        case (409, "23505"):
            allowed = payload.message == "È già aperta una sessione su una lavorazione."
        default:
            allowed = false
        }
        return allowed ? Self(message: payload.message) : nil
    }
}

struct EmployeeTaskWorkState: Decodable, Sendable {
    struct Pause: Decodable, Sendable {
        let started_at: Date
        let ended_at: Date?
    }
    struct Session: Decodable, Sendable {
        let id: UUID
        let task_id: UUID
        let started_at: Date
        let ended_at: Date?
        let pauses: [Pause]
    }
    let sessions: [Session]
    let open_task_id: UUID?
    let server_now: Date

    var activeSession: Session? { sessions.first { $0.ended_at == nil } }
    var isPaused: Bool { activeSession?.pauses.contains { $0.ended_at == nil } == true }

    func validate(taskID: UUID) throws {
        let open = sessions.filter { $0.ended_at == nil }
        guard sessions.allSatisfy({ $0.task_id == taskID }),
              Set(sessions.map(\.id)).count == sessions.count,
              open.count <= 1,
              (open.isEmpty ? open_task_id != taskID : open_task_id == taskID),
              sessions.allSatisfy({ session in
                  (session.ended_at.map { $0 >= session.started_at } ?? true)
                  && session.pauses.filter { $0.ended_at == nil }.count <= 1
                  && session.pauses.allSatisfy { pause in
                      pause.started_at >= session.started_at
                      && (pause.ended_at.map { $0 >= pause.started_at } ?? (session.ended_at == nil))
                      && (session.ended_at.map { end in (pause.ended_at ?? end) <= end } ?? true)
                  }
              }) else { throw EmployeeTaskWorkError.invalidState }
    }

    func actions(taskID: UUID, finished: Bool) -> [EmployeeTaskWorkAction] {
        if activeSession != nil { return [isPaused ? .resume : .pause, .finish] }
        return open_task_id == nil && !finished ? [.start] : []
    }

    func netSeconds(at now: Date) -> TimeInterval {
        sessions.reduce(0) { total, session in
            let end = session.ended_at ?? now
            let start = session.started_at
            var paused: TimeInterval = 0
            var coveredUntil = start
            for pause in session.pauses.sorted(by: { $0.started_at < $1.started_at }) {
                let lower = max(start, pause.started_at, coveredUntil)
                let upper = min(end, pause.ended_at ?? end)
                paused += max(0, upper.timeIntervalSince(lower))
                coveredUntil = max(coveredUntil, upper)
            }
            return total + max(0, end.timeIntervalSince(start) - paused)
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { value in
            let text = try value.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = formatter.date(from: text) else { throw EmployeeTaskWorkError.invalidState }
            return date
        }
        return try decoder.decode(type, from: data)
    }
}

struct EmployeeTaskWorkReceipt: Decodable {
    let session_id: UUID
    let task_id: UUID
    let action: EmployeeTaskWorkAction
    let at: Date
}

struct EmployeeAttendance: Decodable, Identifiable, Sendable {
    let id: String
    let date: String
    let checkIn: String?
    let checkOut: String?
    let breakStart: String?
    let breakEnd: String?
    let breakMinutes: Int?
    let workedHours: Double?
    let startedAt: String?
    let endedAt: String?
    let exitDate: String?
    let day: String?
    let dailyHours: Double?
    let calculationVersion: Int?
    let breakStartedAt: String?
    let breakEndedAt: String?
    let type: String?
    let approvalStatus: String?

    var reportDay: String { day ?? date }
    var reportHours: Double? { day == nil ? workedHours : dailyHours }
    var reportID: String { "\(id)-\(reportDay)" }
    var isApproved: Bool { ["approved", "approvato"].contains(approvalStatus?.lowercased() ?? "") }
    var workInterval: AttendanceWorkInterval {
        AttendanceWorkInterval(
            userID: "",
            day: reportDay,
            shiftDay: date,
            entry: checkIn,
            exit: checkOut,
            exitDay: exitDate,
            startedAt: startedAt,
            endedAt: endedAt,
            breakStart: breakStart,
            breakEnd: breakEnd,
            breakMinutes: breakMinutes,
            breakStartedAt: breakStartedAt,
            breakEndedAt: breakEndedAt,
            calculationVersion: calculationVersion,
            hours: reportHours
        )
    }
    var approvalLabel: String {
        switch approvalStatus?.lowercased() {
        case "approved", "approvato": "Approvata"
        case "rejected", "rifiutato": "Rifiutata"
        default: "In attesa"
        }
    }

    static func clockLabel(_ value: String?) -> String {
        String((value ?? "").prefix(5))
    }

    static func orderedOpen(_ rows: [EmployeeAttendance]) -> [EmployeeAttendance] {
        rows.filter { !($0.checkIn ?? "").isEmpty && ($0.checkOut ?? "").isEmpty }.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            if $0.checkIn != $1.checkIn { return ($0.checkIn ?? "") > ($1.checkIn ?? "") }
            return $0.id < $1.id
        }
    }

    func elapsedHours(at now: Date) -> Double? {
        if !(checkOut ?? "").isEmpty { return workedHours }
        let start: Date
        if let startedAt, !startedAt.isEmpty {
            guard let parsed = Self.instant(startedAt) else { return nil }
            start = parsed
        } else {
            guard let parsed = Self.localInstant(day: date, clock: checkIn) else { return nil }
            start = parsed
        }
        var explicitBreak = Double(breakMinutes ?? 0) / 60
        if let breakStartedAt {
            guard let pause = Self.instant(breakStartedAt) else { return nil }
            let end: Date
            if let breakEndedAt {
                guard let parsed = Self.instant(breakEndedAt) else { return nil }
                end = parsed
            } else { end = now }
            explicitBreak = max(0, end.timeIntervalSince(pause)) / 3600
        } else if let breakStart, !breakStart.isEmpty, (breakEnd ?? "").isEmpty {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Europe/Rome")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            guard var pause = Self.localInstant(day: date, clock: breakStart) else { return nil }
            if pause < start {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = formatter.timeZone
                guard let next = calendar.date(byAdding: .day, value: 1, to: pause) else { return nil }
                pause = next
            }
            explicitBreak = max(0, now.timeIntervalSince(pause)) / 3600
        }
        return max(0, now.timeIntervalSince(start) / 3600 - explicitBreak)
    }

    private static func instant(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    private static func localInstant(day: String, clock: String?) -> Date? {
        guard let clock, clock.count >= 5 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let time = clock.count == 5 ? clock + ":00" : String(clock.prefix(8))
        return formatter.date(from: "\(day) \(time)")
    }

    enum CodingKeys: String, CodingKey {
        case id
        case date = "data"
        case checkIn = "ora_ingresso"
        case checkOut = "ora_uscita"
        case breakStart = "pausa_inizio"
        case breakEnd = "pausa_fine"
        case breakMinutes = "pausa_minuti"
        case workedHours = "ore_lavorate"
        case startedAt = "ingresso_at"
        case endedAt = "uscita_at"
        case exitDate = "data_uscita"
        case day = "giorno"
        case dailyHours = "ore_giornaliere"
        case calculationVersion = "calcolo_versione"
        case breakStartedAt = "pausa_inizio_at"
        case breakEndedAt = "pausa_fine_at"
        case type = "tipo"
        case approvalStatus = "stato"
    }
}

struct EmployeeAttendanceSummary {
    let hours: AttendanceHoursBreakdown
    let leaveDays: Int
    var ordinaryHours: Double { hours.ordinary }
    var overtimeHours: Double { hours.overtime }
    var festiveHours: Double { hours.festive }
    var nightHours: Double { hours.night }
    var festiveNightHours: Double { hours.festiveNight }
    var totalHours: Double { hours.total }

    init(_ entries: [EmployeeAttendance]) {
        let approved = entries.filter(\.isApproved)
        hours = AttendanceHoursBreakdown.calculate(approved.map(\.workInterval))
        leaveDays = approved.filter { ["ferie", "permesso"].contains($0.type ?? "") }.count
    }
}

struct EmployeeCalendarAbsence: Decodable, Identifiable, Sendable {
    let id: String
    let startDate: String
    let endDate: String
    let userIDs: [String]?
    let reason: String?

    enum CodingKeys: String, CodingKey {
        case id
        case startDate = "data_inizio"
        case endDate = "data_fine"
        case userIDs = "user_ids"
        case reason = "motivo"
    }

    var type: String? {
        let words = Set((reason ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive],
                                              locale: Locale(identifier: "it_IT"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted))
        if !words.isDisjoint(with: ["mutua", "malattia"]) { return "Mutua" }
        if !words.isDisjoint(with: ["permesso", "permessi"]) { return "Permesso" }
        if words.contains("ferie") { return "Ferie" }
        if words.contains("aspettativa") { return "Aspettativa" }
        if words.contains("maternita") { return "Maternità" }
        return nil
    }

    func applies(to employeeID: String, day: String) -> Bool {
        type != nil && startDate <= day && day <= endDate
            && (userIDs?.isEmpty != false || userIDs?.contains(employeeID) == true)
    }

    static func current(in rows: [EmployeeCalendarAbsence], employeeID: String, day: String) -> EmployeeCalendarAbsence? {
        rows.filter { $0.applies(to: employeeID, day: day) }.max { $0.endDate < $1.endDate }
    }
}

struct EmployeeClockReminder: Decodable, Sendable {
    let stage: String
    let day: String

    var title: String {
        switch stage {
        case "entry": "Ricorda di timbrare l'ingresso"
        case "break_start": "Ricorda di iniziare la pausa"
        case "break_end": "Ricorda di terminare la pausa"
        case "end_day": "Ricorda di timbrare l'uscita"
        default: "Promemoria timbratura"
        }
    }

    func matches(_ attendance: EmployeeAttendance?) -> Bool {
        switch stage {
        case "entry": attendance == nil
        case "break_start":
            attendance?.date == day && !(attendance?.checkIn ?? "").isEmpty
                && (attendance?.checkOut ?? "").isEmpty && (attendance?.breakStart ?? "").isEmpty
        case "break_end":
            attendance?.date == day && !(attendance?.breakStart ?? "").isEmpty
                && (attendance?.checkOut ?? "").isEmpty && (attendance?.breakEnd ?? "").isEmpty
        case "end_day":
            attendance?.date == day && !(attendance?.checkIn ?? "").isEmpty
                && (attendance?.checkOut ?? "").isEmpty
                && ((attendance?.breakStart ?? "").isEmpty || !(attendance?.breakEnd ?? "").isEmpty)
        default: false
        }
    }
}

struct EmployeeTask: Decodable, Identifiable, Sendable {
    let id: String
    let title: String
    let description: String?
    let status: String?
    let priority: String?
    let startDate: String?
    let deadline: String?
    let startTime: String?
    let endTime: String?
    let progress: Int?
    let progressNotes: String?
    let visible: Bool?
    let plannedDays: [EmployeeTaskDay]?
    let pdfReportURL: String?
    let customerSignature: String?
    let client: EmployeeTaskClient?
    let parentTaskID: String?

    enum CodingKeys: String, CodingKey {
        case id
        case title = "titolo"
        case description = "descrizione"
        case status = "stato"
        case priority = "priorita"
        case startDate = "data_inizio"
        case deadline = "scadenza"
        case startTime = "ora_inizio"
        case endTime = "ora_fine"
        case progress = "progresso"
        case progressNotes = "note_progresso"
        case visible = "visibile"
        case plannedDays = "giornate_json"
        case pdfReportURL = "pdf_report_url"
        case customerSignature = "firma_cliente"
        case parentTaskID = "parent_task_id"
        case client
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        description = try values.decodeIfPresent(String.self, forKey: .description)
        status = try values.decodeIfPresent(String.self, forKey: .status)
        priority = try values.decodeIfPresent(String.self, forKey: .priority)
        startDate = try values.decodeIfPresent(String.self, forKey: .startDate)
        deadline = try values.decodeIfPresent(String.self, forKey: .deadline)
        startTime = try values.decodeIfPresent(String.self, forKey: .startTime)
        endTime = try values.decodeIfPresent(String.self, forKey: .endTime)
        progress = try values.decodeIfPresent(Int.self, forKey: .progress)
        progressNotes = try values.decodeIfPresent(String.self, forKey: .progressNotes)
        visible = try values.decodeIfPresent(Bool.self, forKey: .visible)
        pdfReportURL = try values.decodeIfPresent(String.self, forKey: .pdfReportURL)
        customerSignature = try values.decodeIfPresent(String.self, forKey: .customerSignature)
        client = try values.decodeIfPresent(EmployeeTaskClient.self, forKey: .client)
        parentTaskID = try values.decodeIfPresent(String.self, forKey: .parentTaskID)
        if try !values.contains(.plannedDays) || values.decodeNil(forKey: .plannedDays) {
            plannedDays = nil
        } else if let text = try? values.decode(String.self, forKey: .plannedDays) {
            do {
                plannedDays = try JSONDecoder().decode([EmployeeTaskDay].self, from: Data(text.utf8))
            } catch let error as DecodingError {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: values.codingPath + [CodingKeys.plannedDays],
                    debugDescription: "Le giornate della lavorazione non contengono un array JSON valido.",
                    underlyingError: error
                ))
            }
        } else {
            plannedDays = try values.decode([EmployeeTaskDay].self, forKey: .plannedDays)
        }
    }

    var isFinished: Bool {
        ["completato", "completata", "annullato", "annullata"].contains(status?.lowercased() ?? "")
    }

    var plannedTime: String {
        [startTime, endTime].compactMap { $0 }.filter { !$0.isEmpty }
            .map { String($0.prefix(5)) }.joined(separator: " – ")
    }

    var calendarDates: Set<String> {
        let custom = plannedDays?.map(\.date).filter { !$0.isEmpty } ?? []
        if !custom.isEmpty { return Set(custom) }
        guard let deadline, let end = DateFormatter.isoDay.date(from: String(deadline.prefix(10))) else { return [] }
        let start = DateFormatter.isoDay.date(from: String((startDate ?? deadline).prefix(10))) ?? end
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        var current = min(start, end)
        var dates = Set<String>()
        while current <= max(start, end) {
            let weekday = calendar.component(.weekday, from: current)
            if (2...6).contains(weekday) { dates.insert(DateFormatter.isoDay.string(from: current)) }
            current = calendar.date(byAdding: .day, value: 1, to: current) ?? current.addingTimeInterval(86_400)
        }
        if dates.isEmpty { dates.insert(DateFormatter.isoDay.string(from: start)) }
        return dates
    }
}

struct EmployeeTaskDay: Decodable, Sendable {
    let date: String
    enum CodingKeys: String, CodingKey { case date = "data" }
}

struct EmployeeTaskClient: Decodable, Sendable {
    let name: String?
    let city: String?

    enum CodingKeys: String, CodingKey {
        case name = "ragione_sociale"
        case city = "citta"
    }
}

struct EmployeeCommunication: Decodable, Identifiable, Sendable {
    let id: String
    let title: String
    let content: String
    let type: String?
    let priority: String?
    let sentAt: String?
    let recipients: String?
    let specificRecipients: [String]?
    let readBy: [String]?
    let archivedBy: [String]?
    let deletedBy: [EmployeeDeletion]?
    let attachments: [EmployeeAttachment]

    enum CodingKeys: String, CodingKey {
        case id, type, priority
        case title = "titolo"
        case content = "contenuto"
        case sentAt = "data_invio"
        case recipients = "destinatari"
        case specificRecipients = "destinatari_specifici"
        case readBy = "letta_da"
        case archivedBy = "archiviata_da"
        case deletedBy = "eliminata_da"
        case attachments = "allegati"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? "Comunicazione"
        content = try values.decodeIfPresent(String.self, forKey: .content) ?? ""
        type = try values.decodeIfPresent(String.self, forKey: .type)
        priority = try values.decodeIfPresent(String.self, forKey: .priority)
        sentAt = try values.decodeIfPresent(String.self, forKey: .sentAt)
        recipients = try values.decodeIfPresent(String.self, forKey: .recipients)
        specificRecipients = try values.decodeIfPresent([String].self, forKey: .specificRecipients)
        readBy = try values.decodeIfPresent([String].self, forKey: .readBy)
        archivedBy = try values.decodeIfPresent([String].self, forKey: .archivedBy)
        deletedBy = try values.decodeIfPresent([EmployeeDeletion].self, forKey: .deletedBy)
        attachments = (try? values.decode([EmployeeAttachment].self, forKey: .attachments)) ?? []
    }

    func isRead(by employeeID: String) -> Bool { readBy?.contains(employeeID) == true }
    func isArchived(by employeeID: String) -> Bool { archivedBy?.contains(employeeID) == true }
    func isDeleted(by employeeID: String) -> Bool { deletedBy?.contains(where: { $0.userID == employeeID }) == true }
}

struct EmployeeAttachment: Decodable, Identifiable, Sendable {
    let name: String
    let url: String?
    var id: String { url ?? name }

    private enum CodingKeys: String, CodingKey { case name, filename, url }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let value = try? single.decode(String.self) {
            name = value
            url = nil
            return
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decodeIfPresent(String.self, forKey: .name)
            ?? values.decodeIfPresent(String.self, forKey: .filename) ?? "Allegato"
        url = try values.decodeIfPresent(String.self, forKey: .url)
    }
}

struct EmployeeDeletion: Codable, Sendable {
    let userID: String
    let deletedAt: String
    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case deletedAt = "deleted_at"
    }
}

enum EmployeeCommunicationAction { case read, unread, archive, restore, delete }

struct EmployeeInternalThread: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let subject: String
    let creator: String
    let updatedAt: String
    let unread: Int
    let isDraft: Bool
    let hasDraft: Bool
    enum CodingKeys: String, CodingKey {
        case id, subject, creator, unread
        case updatedAt = "updated_at"
        case isDraft = "is_draft"
        case hasDraft = "has_draft"
    }
}

struct EmployeeInternalAttachment: Decodable, Encodable, Identifiable, Sendable {
    let path: String
    let name: String
    var id: String { path }
}

struct EmployeeInternalUpload: Sendable {
    let name: String
    let mimeType: String
    let data: Data
}

struct EmployeeInternalMessage: Decodable, Identifiable, Sendable {
    let id: String
    let senderID: String
    let sender: String
    let body: String
    let publishedAt: String
    let attachments: [EmployeeInternalAttachment]
    enum CodingKeys: String, CodingKey {
        case id, sender, body, attachments
        case senderID = "sender_id"
        case publishedAt = "published_at"
    }
}

struct EmployeeInternalDraft: Decodable, Sendable {
    let id: String
    let subject: String
    let body: String
    let attachments: [EmployeeInternalAttachment]
    let isNewThread: Bool
    enum CodingKeys: String, CodingKey {
        case id, subject, body, attachments
        case isNewThread = "is_new_thread"
    }
}

struct PreparedEmployeeInternalMessage: Decodable, Sendable {
    let threadID: String
    let published: Bool
    enum CodingKeys: String, CodingKey {
        case threadID = "thread_id"
        case published
    }
}

struct EmployeeRequest: Decodable, Identifiable, Sendable {
    let id: String
    let type: String
    let title: String
    let description: String?
    let status: String?
    let startDate: String?
    let endDate: String?
    let response: String?

    enum CodingKeys: String, CodingKey {
        case id, type = "tipo", title = "titolo", description = "descrizione", status = "stato"
        case startDate = "data_inizio", endDate = "data_fine", response = "risposta"
    }
}

struct EmployeeVehicle: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let plate: String
    let type: String
    let brand: String?
    let model: String?
    let ownership: String
    let status: String
    let assignmentStartDate: String?
    let assignmentStartTime: String?
    let destination: String?
    let startingKilometers: Int?
    let assignmentNote: String?
    let assignmentID: String?
    let assignedUserID: String?
    let assignedUserName: String?
}

struct EmployeeKit: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let code: String?
    let deliveryCode: String?
    let recipientName: String?
    let status: String?

    enum CodingKeys: String, CodingKey {
        case id, status = "stato"
        case name = "nome_kit"
        case code = "codice_kit"
        case deliveryCode = "codice_consegna"
        case recipientName = "destinatario_nome"
    }
}

private struct EmployeeKitItemRow: Decodable {
    let id: String
    let quantity: Int?
    let serials: [String]?
    let component: Component?
    enum CodingKeys: String, CodingKey { case id, quantity = "quantita", serials = "seriali", component = "components" }
    struct Component: Decodable {
        let name: String?
        let code: String?
        let barcode: String?
        let serialRequired: Bool?
        enum CodingKeys: String, CodingKey {
            case name = "nome", code = "codice", barcode
            case serialRequired = "ha_seriale"
        }
    }
}

struct EmployeeKitComponent: Identifiable, Sendable {
    let id: String
    let name: String
    let code: String
    let barcode: String
    let quantity: Int
    let serialRequired: Bool
    let expectedSerials: [String]
}

struct EmployeeVerificationGroup: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let parentID: String?
    let notes: String
    enum CodingKeys: String, CodingKey { case id, name = "nome", parentID = "parent_id", notes = "note" }
}

struct EmployeeVerificationSheet: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    var place: String
    var panel: String
    let date: String?
    let groupID: String?
    var rows: [EmployeeVerificationRow]
    var updatedAt: String
    enum CodingKeys: String, CodingKey {
        case id, place = "luogo", panel = "quadro", rows = "righe"
        case date = "data_verifica", groupID = "gruppo_id", updatedAt = "updated_at"
    }
}

struct EmployeeVerificationRow: Codable, Equatable, Sendable {
    var values: [String: EmployeeJSONValue]
    var isDivider: Bool { values["tipo"]?.stringValue == "divisore" }
    var result: String { values["esito"]?.stringValue ?? "" }
    var description: String { values["testo"]?.stringValue ?? values["ubicazione"]?.stringValue ?? "Verifica" }
}

indirect enum EmployeeJSONValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), object([String: EmployeeJSONValue]), array([EmployeeJSONValue]), null

    var stringValue: String? { if case .string(let value) = self { value } else { nil } }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let object = try? value.decode([String: EmployeeJSONValue].self) { self = .object(object) }
        else { self = .array(try value.decode([EmployeeJSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let item): try value.encode(item)
        case .number(let item): try value.encode(item)
        case .bool(let item): try value.encode(item)
        case .object(let item): try value.encode(item)
        case .array(let item): try value.encode(item)
        case .null: try value.encodeNil()
        }
    }
}

struct EmployeeAttendanceChange: Decodable, Identifiable {
    let id: String
    let attendanceID: String?
    let day: String
    let status: String
    let revision: Int
    let kind: String
    let sourceName: String?
    let reason: String
    let createdAt: String?
    let employeeNote: String?
    let beforeValues: EmployeeJSONValue
    let afterValues: EmployeeJSONValue?
    let requestedValues: EmployeeJSONValue?
    let alignmentPayload: EmployeeJSONValue?

    enum CodingKeys: String, CodingKey {
        case id, day, status, revision, reason, kind
        case attendanceID = "attendance_id"
        case sourceName = "source_name"
        case createdAt = "created_at"
        case employeeNote = "employee_note"
        case beforeValues = "before_values"
        case afterValues = "after_values"
        case requestedValues = "requested_values"
        case alignmentPayload = "alignment_payload"
    }
}

struct EmployeeAttendanceEvent: Decodable, Identifiable {
    let id: Int64
    let day: String
    let detail: [String: EmployeeJSONValue]
    enum CodingKeys: String, CodingKey { case id = "event_id", day, detail }
}

struct EmployeeAttendanceHistoryEvent: Decodable, Identifiable {
    let id: Int64
    let proposalID: String
    let action: String
    let createdAt: String
    let detail: [String: EmployeeJSONValue]
    enum CodingKeys: String, CodingKey {
        case id, action, detail
        case proposalID = "proposal_id", createdAt = "created_at"
    }
}

struct EmployeeLegacyAttendanceHistory: Decodable, Identifiable {
    let id: String
    let day: String
    let createdAt: String?
    let sourceName: String?
    let reason: String?
    let beforeValues: EmployeeJSONValue
    let afterValues: EmployeeJSONValue
    let history: [[String: EmployeeJSONValue]]
    enum CodingKeys: String, CodingKey {
        case id, day, reason, history
        case createdAt = "created_at", sourceName = "source_name"
        case beforeValues = "before_values", afterValues = "after_values"
    }
}

struct EmployeeVerificationArchive: Decodable, Sendable {
    let sheets: [EmployeeVerificationSheet]
    let groups: [EmployeeVerificationGroup]
    let activeRoundID: String?
    enum CodingKeys: String, CodingKey { case sheets, groups; case activeRoundID = "active_round_id" }
}

private struct EmployeeVehicleRow: Decodable {
    let id: String
    let name: String?
    let plate: String?
    let type: String?
    let brand: String?
    let model: String?
    let ownership: String?
    let status: String?
    enum CodingKeys: String, CodingKey {
        case id, name = "nome", plate = "targa", type = "tipo", brand = "marca", model = "modello"
        case ownership = "proprieta", status = "stato"
    }
}

private struct VehicleAssignmentRow: Decodable {
    let id: String
    let vehicleID: String
    let userID: String
    let user: VehicleUser?
    let startDate: String?
    let startTime: String?
    let destination: String?
    let startingKilometers: Int?
    let note: String?
    enum CodingKeys: String, CodingKey {
        case id, vehicleID = "vehicle_id", userID = "user_id", user
        case startDate = "data_inizio", startTime = "ora_inizio", destination = "destinazione"
        case startingKilometers = "km_partenza", note
    }
}

private struct VehicleUser: Decodable {
    let name: String?
    let surname: String?
    enum CodingKeys: String, CodingKey { case name = "nome", surname = "cognome" }
}

struct EmployeeSession: Codable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
}

private struct AuthUser: Decodable {
    let id: String
}

private struct AuthResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let user: AuthUser?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }
}

private struct TeamRow: Decodable { let teamID: String; enum CodingKeys: String, CodingKey { case teamID = "team_id" } }
private struct TaskAssignmentRow: Decodable { let taskID: String; enum CodingKeys: String, CodingKey { case taskID = "task_id" } }

private enum EmployeeSessionStore {
    private static let service = "it.zgimpianti.dipendenti.ios"
    private static let account = "supabase-session"

    static func read() throws -> EmployeeSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status) }
        return try JSONDecoder().decode(EmployeeSession.self, from: data)
    }

    static func save(_ session: EmployeeSession) throws {
        let data = try JSONEncoder().encode(session)
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var query = baseQuery
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let status = SecItemAdd(query as CFDictionary, nil)
            guard status == errSecSuccess else { throw KeychainError(status) }
        } else if updateStatus != errSecSuccess {
            throw KeychainError(updateStatus)
        }
    }

    static func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status) }
    }

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}

private struct KeychainError: LocalizedError {
    let status: OSStatus
    init(_ status: OSStatus) { self.status = status }
    var errorDescription: String? { "Impossibile salvare la sessione sicura (\(status))." }
}

struct EmployeeSupabaseService {
    private let session = URLSession.shared
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func taskWorkState(taskID: UUID, session active: EmployeeSession) async throws -> EmployeeTaskWorkState {
        let data = try await rpcData("task_work_my_state", values: ["p_task_id": taskID.uuidString], session: active)
        let state = try EmployeeTaskWorkState.decode(EmployeeTaskWorkState.self, from: data)
        try state.validate(taskID: taskID)
        return state
    }

    func taskWorkAction(_ pending: EmployeeTaskWorkPending, session active: EmployeeSession) async throws {
        let data = try await rpcData("task_work_action", values: [
            "p_request_id": pending.id.uuidString,
            "p_task_id": pending.taskID.uuidString,
            "p_action": pending.action.rawValue
        ], session: active)
        let receipt = try EmployeeTaskWorkState.decode(EmployeeTaskWorkReceipt.self, from: data)
        guard receipt.task_id == pending.taskID, receipt.action == pending.action,
              pending.action != .start || receipt.session_id == pending.id else {
            throw EmployeeTaskWorkError.invalidState
        }
    }

    func signIn(email: String, password: String) async throws -> (EmployeeProfile, EmployeeSession) {
        var components = URLComponents(url: SupabaseConfiguration.baseURL.appending(path: "auth/v1/token"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "grant_type", value: "password")]
        var request = makeRequest(url: components.url!, method: "POST")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        let response: AuthResponse = try await send(request)
        guard let user = response.user else { throw EmployeeServiceError.invalidResponse }
        let active = makeSession(response)
        let profile = try await loadProfile(authID: user.id, accessToken: active.accessToken)
        try validateEmployee(profile)
        try EmployeeSessionStore.save(active)
        return (profile, active)
    }

    func restoreSession() async throws -> (EmployeeProfile, EmployeeSession)? {
        guard let stored = try EmployeeSessionStore.read() else { return nil }
        let active: EmployeeSession
        if stored.expiresAt > Date().addingTimeInterval(60) {
            active = stored
        } else {
            var components = URLComponents(url: SupabaseConfiguration.baseURL.appending(path: "auth/v1/token"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token")]
            var request = makeRequest(url: components.url!, method: "POST")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["refresh_token": stored.refreshToken])
            active = makeSession(try await send(request) as AuthResponse)
            try EmployeeSessionStore.save(active)
        }
        let user: AuthUser = try await send(makeRequest(
            url: SupabaseConfiguration.baseURL.appending(path: "auth/v1/user"),
            method: "GET", token: active.accessToken
        ))
        let profile = try await loadProfile(authID: user.id, accessToken: active.accessToken)
        try validateEmployee(profile)
        return (profile, active)
    }

    func signOut(session: EmployeeSession?) async {
        if let session {
            var request = makeRequest(url: SupabaseConfiguration.baseURL.appending(path: "auth/v1/logout"), method: "POST", token: session.accessToken)
            request.setValue(SupabaseConfiguration.publishableKey, forHTTPHeaderField: "apikey")
            _ = try? await sessionData(for: request)
        }
        try? EmployeeSessionStore.delete()
    }

    func registerPushToken(_ token: String, session active: EmployeeSession) async throws {
        _ = try await rpcData("register_ios_push_token", values: ["device_token": token], session: active)
    }

    func unregisterPushToken(_ token: String, session active: EmployeeSession) async throws {
        _ = try await rpcData("unregister_ios_push_token", values: ["device_token": token], session: active)
    }

    func clockPushAction(_ action: String, stage: String?, session active: EmployeeSession) async throws {
        _ = try await rpcData("clock_push_action", values: [
            "action_name": action,
            "stage_name": stage as Any? ?? NSNull(),
            "minutes": action == "snooze" ? 15 : NSNull()
        ], session: active)
    }

    func currentClockReminder(session active: EmployeeSession) async throws -> EmployeeClockReminder? {
        let data = try await rpcData("clock_push_current", values: [:], session: active)
        return try JSONDecoder().decode(EmployeeClockReminder?.self, from: data)
    }

    func changeOwnPassword(_ password: String, session active: EmployeeSession) async throws {
        guard password.count >= 8 else { throw EmployeeServiceError.requestFailed("La password deve contenere almeno 8 caratteri.") }
        var request = URLRequest(url: SupabaseConfiguration.webBaseURL.appending(path: "api/admin-users"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(active.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["action": "change-own-password", "password": password])
        _ = try await sessionData(for: request)
    }

    func uploadProfilePhoto(_ data: Data, profile: EmployeeProfile, session active: EmployeeSession) async throws -> String {
        guard !data.isEmpty, data.count <= 5 * 1024 * 1024 else {
            throw EmployeeServiceError.requestFailed("L’immagine deve essere inferiore a 5 MB.")
        }
        let path = "profile-photos/\(profile.id)-\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
        let encodedPath = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        var upload = makeRequest(url: SupabaseConfiguration.baseURL.appending(path: "storage/v1/object/user-photos/\(encodedPath)"), method: "POST", token: active.accessToken)
        upload.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        upload.setValue("true", forHTTPHeaderField: "x-upsert")
        upload.httpBody = data
        _ = try await sessionData(for: upload)

        let publicURL = SupabaseConfiguration.baseURL.appending(path: "storage/v1/object/public/user-photos/\(encodedPath)").absoluteString
        var update = makeRequest(url: restURL("users", query: [URLQueryItem(name: "id", value: "eq.\(profile.id)")]), method: "PATCH", token: active.accessToken)
        update.setValue("return=representation", forHTTPHeaderField: "Prefer")
        update.httpBody = try JSONSerialization.data(withJSONObject: ["foto_profilo": publicURL])
        let saved: [[String: String]] = try await send(update)
        guard saved.first?["foto_profilo"] == publicURL else {
            throw EmployeeServiceError.requestFailed("Salvataggio della foto nel profilo non confermato.")
        }
        return publicURL
    }

    func loadCurrentCalendarAbsence(employeeID: String, session active: EmployeeSession) async throws -> EmployeeCalendarAbsence? {
        let day = DateFormatter.attendanceDay.string(from: Date())
        let rows: [EmployeeCalendarAbsence] = try await get("giorni_bloccati", query: [
            URLQueryItem(name: "select", value: "id,data_inizio,data_fine,user_ids,motivo"),
            URLQueryItem(name: "data_inizio", value: "lte.\(day)"),
            URLQueryItem(name: "data_fine", value: "gte.\(day)")
        ], session: active)
        return EmployeeCalendarAbsence.current(in: rows, employeeID: employeeID, day: day)
    }

    func loadCalendarAbsences(employeeID: String, session active: EmployeeSession) async throws -> [EmployeeCalendarAbsence] {
        let rows: [EmployeeCalendarAbsence] = try await get("giorni_bloccati", query: [
            URLQueryItem(name: "select", value: "id,data_inizio,data_fine,user_ids,motivo"),
            URLQueryItem(name: "order", value: "data_inizio.asc")
        ], session: active)
        return rows.filter { $0.applies(to: employeeID, day: $0.startDate) }
    }

    func loadOpenAttendance(employeeID: String, session active: EmployeeSession) async throws -> [EmployeeAttendance] {
        let rows: [EmployeeAttendance] = try await get("timbrature", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "user_id", value: "eq.\(employeeID)"),
            URLQueryItem(name: "ora_ingresso", value: "not.is.null"),
            URLQueryItem(name: "ora_uscita", value: "is.null"),
            URLQueryItem(name: "stato", value: "neq.rejected"),
            URLQueryItem(name: "order", value: "data.desc,ora_ingresso.desc,id.asc")
        ], session: active)
        return EmployeeAttendance.orderedOpen(rows)
    }

    func loadAttendanceChanges(employeeID: String, month: Date?, session active: EmployeeSession) async throws -> [EmployeeAttendanceChange] {
        var query = [
            URLQueryItem(name: "select", value: "id,attendance_id,day,status,revision,kind,source_name,reason,created_at,employee_note,before_values,after_values,requested_values,alignment_payload"),
            URLQueryItem(name: "employee_id", value: "eq.\(employeeID)"),
            URLQueryItem(name: "order", value: "created_at.desc,id.desc"),
            URLQueryItem(name: "limit", value: "500")
        ]
        if let month {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
            let first = calendar.date(from: calendar.dateComponents([.year, .month], from: month)) ?? month
            let next = calendar.date(byAdding: .month, value: 1, to: first) ?? first
            query += [URLQueryItem(name: "day", value: "gte.\(DateFormatter.attendanceDay.string(from: first))"),
                      URLQueryItem(name: "day", value: "lt.\(DateFormatter.attendanceDay.string(from: next))")]
        } else {
            query.append(URLQueryItem(name: "status", value: "in.(requested,pending,revision_requested)"))
        }
        var result: [EmployeeAttendanceChange] = []
        while true {
            let page: [EmployeeAttendanceChange] = try await get("attendance_proposals", query: query + [
                URLQueryItem(name: "offset", value: "\(result.count)")
            ], session: active)
            result += page
            if page.count < 500 { return result }
        }
    }

    func acceptAttendanceChange(_ change: EmployeeAttendanceChange, session active: EmployeeSession) async throws {
        _ = try await rpcData("accept_attendance_proposal", values: ["p_id": change.id, "p_revision": change.revision], session: active,
                              diagnostic: ("rpc:accept_attendance_proposal", change.id, change.revision))
    }

    func decideAttendanceShift(_ change: EmployeeAttendanceChange, index: Int, accept: Bool,
                               note: String?, session active: EmployeeSession) async throws {
        var values: [String: Any] = ["p_id": change.id, "p_revision": change.revision,
                                     "p_index": index, "p_accept": accept]
        if let note { values["p_note"] = note }
        _ = try await rpcData("decide_attendance_month_shift", values: values, session: active,
                              diagnostic: accept ? ("rpc:decide_attendance_month_shift", change.id, change.revision) : nil)
    }

    func loadAttendanceChange(_ change: EmployeeAttendanceChange, employeeID: String, session active: EmployeeSession) async throws -> EmployeeAttendanceChange {
        let url = restURL("attendance_proposals", query: [
            URLQueryItem(name: "select", value: "id,attendance_id,day,status,revision,kind,source_name,reason,created_at,employee_note,before_values,after_values,requested_values,alignment_payload"),
            URLQueryItem(name: "employee_id", value: "eq.\(employeeID)"),
            URLQueryItem(name: "id", value: "eq.\(change.id)")
        ])
        let request = makeRequest(url: url, method: "GET", token: active.accessToken)
        let data = try await sessionData(for: request, diagnostic: ("rilettura_proposta", change.id, change.revision))
        let rows = try decoder.decode([EmployeeAttendanceChange].self, from: data)
        guard rows.count == 1, let row = rows.first else { throw EmployeeServiceError.invalidResponse }
        return row
    }

    func unreadAttendanceEvents(session active: EmployeeSession) async throws -> [EmployeeAttendanceEvent] {
        let data = try await rpcData("unread_attendance_proposal_events", values: ["p_employee_only": true], session: active)
        return try JSONDecoder().decode([EmployeeAttendanceEvent].self, from: data)
    }

    func acknowledgeAttendanceEvent(_ event: EmployeeAttendanceEvent, session active: EmployeeSession) async throws {
        _ = try await rpcData("acknowledge_attendance_proposal_event", values: ["p_event_id": event.id], session: active)
    }

    func attendanceHistoryEvents(proposals: [EmployeeAttendanceChange], session active: EmployeeSession) async throws -> [EmployeeAttendanceHistoryEvent] {
        let ids = proposals.map(\.id)
        var result: [EmployeeAttendanceHistoryEvent] = []
        for start in stride(from: 0, to: ids.count, by: 100) {
            let batch = ids[start..<min(start + 100, ids.count)].joined(separator: ",")
            var offset = 0
            while true {
                let page: [EmployeeAttendanceHistoryEvent] = try await get("attendance_proposal_events", query: [
                    URLQueryItem(name: "select", value: "id,proposal_id,action,created_at,detail"),
                    URLQueryItem(name: "proposal_id", value: "in.(\(batch))"),
                    URLQueryItem(name: "action", value: "in.(requested,proposed,revision_requested,accepted,cancelled,kept,deleted_snapshot)"),
                    URLQueryItem(name: "order", value: "id.asc"),
                    URLQueryItem(name: "limit", value: "500"),
                    URLQueryItem(name: "offset", value: "\(offset)")
                ], session: active)
                result += page
                if page.count < 500 { break }
                offset += page.count
            }
        }
        return result
    }

    func legacyAttendanceHistory(month: Date, session active: EmployeeSession) async throws -> [EmployeeLegacyAttendanceHistory] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        guard let first = calendar.date(from: calendar.dateComponents([.year, .month], from: month)),
              let end = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: first) else {
            throw EmployeeServiceError.requestFailed("Periodo non valido.")
        }
        var result: [EmployeeLegacyAttendanceHistory] = []
        while true {
            let data = try await rpcData("attendance_legacy_history", values: [
                "p_from": DateFormatter.attendanceDay.string(from: first),
                "p_to": DateFormatter.attendanceDay.string(from: end),
                "p_offset": result.count, "p_limit": 200
            ], session: active)
            let page = try JSONDecoder().decode([EmployeeLegacyAttendanceHistory].self, from: data)
            result += page
            if page.count < 200 { return result }
        }
    }

    func requestAttendanceCorrection(attendanceID: String?, proposal: EmployeeAttendanceChange?,
                                     values: [String: Any], note: String, session active: EmployeeSession) async throws {
        var args: [String: Any] = ["p_values": values, "p_note": note]
        if let proposal {
            args["p_id"] = proposal.id
            args["p_revision"] = proposal.revision
        } else {
            guard let attendanceID, !attendanceID.isEmpty else {
                throw EmployeeServiceError.requestFailed("Timbratura non disponibile.")
            }
            args["p_attendance_id"] = attendanceID
        }
        _ = try await rpcData(proposal == nil ? "request_attendance_correction" : "review_attendance_proposal",
                              values: args, session: active)
    }

    func loadAttendance(employeeID: String, month: Date, session active: EmployeeSession) async throws -> [EmployeeAttendance] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: month)) ?? month
        let start = DateFormatter.attendanceDay.string(from: first)
        let end = DateFormatter.attendanceDay.string(from: calendar.date(byAdding: DateComponents(month: 1, day: -1), to: first) ?? first)
        let query = [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "user_id", value: "eq.\(employeeID)"),
            URLQueryItem(name: "giorno", value: "gte.\(start)"),
            URLQueryItem(name: "giorno", value: "lte.\(end)"),
            URLQueryItem(name: "order", value: "giorno.desc,id.desc"),
            URLQueryItem(name: "limit", value: "500")
        ]
        var result: [EmployeeAttendance] = []
        while true {
            let page: [EmployeeAttendance] = try await get("timbrature_giornaliere", query: query + [
                URLQueryItem(name: "offset", value: "\(result.count)")
            ], session: active)
            result += page
            if page.count < 500 { return result }
        }
    }

    func loadCommunications(profile: EmployeeProfile, session active: EmployeeSession) async throws -> [EmployeeCommunication] {
        let rows: [EmployeeCommunication] = try await get("communications", query: [
            URLQueryItem(name: "select", value: "id,titolo,contenuto,tipo,priorita,data_invio,destinatari,destinatari_specifici,letta_da,archiviata_da,eliminata_da"),
            URLQueryItem(name: "order", value: "data_invio.desc")
        ], session: active)
        return rows.filter { row in
            if ["tutti", "dipendenti"].contains(row.recipients) { return true }
            if row.recipients == "admin" { return ["titolare", "segreteria", "tecnico"].contains(profile.ruolo.lowercased()) }
            if row.recipients == "specifici" { return row.specificRecipients?.contains(profile.id) == true }
            return false
        }
    }

    func loadRequests(employeeID: String, session active: EmployeeSession) async throws -> [EmployeeRequest] {
        try await get("requests", query: [
            URLQueryItem(name: "select", value: "id,tipo,titolo,descrizione,stato,data_inizio,data_fine,risposta,note,created_at"),
            URLQueryItem(name: "user_id", value: "eq.\(employeeID)"),
            URLQueryItem(name: "order", value: "created_at.desc")
        ], session: active)
    }

    func createRequest(employeeID: String, type: String, title: String, description: String,
                       startDate: String?, endDate: String?, session active: EmployeeSession) async throws {
        var request = makeRequest(url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/requests"), method: "POST", token: active.accessToken)
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "user_id": employeeID,
            "tipo": type,
            "titolo": title,
            "descrizione": description,
            "data_inizio": startDate as Any? ?? NSNull(),
            "data_fine": endDate as Any? ?? NSNull(),
            "stato": "pendente",
            "priorita": "normale"
        ])
        _ = try await sessionData(for: request)
    }

    func updateTask(_ task: EmployeeTask, notes: String,
                    startTime: String, endTime: String, session active: EmployeeSession) async throws {
        let values: [String: Any] = [
            "note_progresso": notes,
            "ora_inizio": startTime.isEmpty ? NSNull() : startTime as Any,
            "ora_fine": endTime.isEmpty ? NSNull() : endTime as Any
        ]
        try await patch("tasks", query: [URLQueryItem(name: "id", value: "eq.\(task.id)")], values: values, session: active)
    }

    func signTask(_ task: EmployeeTask, signaturePNG: Data, session active: EmployeeSession) async throws -> String? {
        guard !signaturePNG.isEmpty else { throw EmployeeServiceError.requestFailed("Inserisci la firma del cliente.") }
        let signatureURL = "data:image/png;base64,\(signaturePNG.base64EncodedString())"
        try await patch("tasks", query: [URLQueryItem(name: "id", value: "eq.\(task.id)")], values: [
            "firma_cliente": signatureURL,
            "firma_timestamp": ISO8601DateFormatter().string(from: Date())
        ], session: active)

        let pdf = makeTaskReport(task, signaturePNG: signaturePNG)
        let day = DateFormatter.isoDay.string(from: Date())
        let path = "lavorazioni/\(task.id)/Lavorazione_\(task.id)_\(day).pdf"
        let encodedPath = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        var upload = makeRequest(url: SupabaseConfiguration.baseURL.appending(path: "storage/v1/object/reports/\(encodedPath)"), method: "POST", token: active.accessToken)
        upload.setValue("application/pdf", forHTTPHeaderField: "Content-Type")
        upload.setValue("true", forHTTPHeaderField: "x-upsert")
        upload.httpBody = pdf
        do {
            _ = try await sessionData(for: upload)
            let publicURL = SupabaseConfiguration.baseURL.appending(path: "storage/v1/object/public/reports/\(encodedPath)").absoluteString
            try await patch("tasks", query: [URLQueryItem(name: "id", value: "eq.\(task.id)")], values: ["pdf_report_url": publicURL], session: active)
            return publicURL
        } catch {
            return nil
        }
    }

    private func makeTaskReport(_ task: EmployeeTask, signaturePNG: Data) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            context.beginPage()
            let titleStyle: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 24, weight: .bold),
                .foregroundColor: UIColor(red: 0.09, green: 0.42, blue: 0.32, alpha: 1)
            ]
            let headingStyle: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)]
            let bodyStyle: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12, weight: .regular)]
            ("ZG IMPIANTI" as NSString).draw(at: CGPoint(x: 42, y: 42), withAttributes: titleStyle)
            ("Report lavorazione" as NSString).draw(at: CGPoint(x: 42, y: 82), withAttributes: headingStyle)
            let values = [
                "Lavorazione: \(task.title)",
                "Cliente: \(task.client?.name ?? "—")",
                "Città: \(task.client?.city ?? "—")",
                "Stato: \((task.status ?? "da_fare").replacingOccurrences(of: "_", with: " "))",
                "Scadenza: \(task.deadline ?? "Non specificata")",
                "Descrizione: \(task.description ?? "—")",
                "Note: \(task.progressNotes ?? "—")",
                "Firmato il: \(Date.now.formatted(date: .long, time: .shortened))"
            ]
            for (index, value) in values.enumerated() {
                (value as NSString).draw(in: CGRect(x: 42, y: 124 + index * 28, width: 510, height: 22), withAttributes: bodyStyle)
            }
            UIColor.lightGray.setStroke()
            let signatureBox = CGRect(x: 42, y: 390, width: 510, height: 180)
            UIBezierPath(roundedRect: signatureBox, cornerRadius: 5).stroke()
            ("Firma cliente" as NSString).draw(at: CGPoint(x: 42, y: 372), withAttributes: bodyStyle)
            if let image = UIImage(data: signaturePNG) {
                image.draw(in: signatureBox.insetBy(dx: 5, dy: 5))
            }
            let footerStyle: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray]
            ("Documento generato automaticamente · ID \(task.id)" as NSString).draw(at: CGPoint(x: 42, y: 806), withAttributes: footerStyle)
        }
    }

    func loadVehicles(session active: EmployeeSession) async throws -> [EmployeeVehicle] {
        let vehicles: [EmployeeVehicleRow] = try await get("vehicles", query: [
            URLQueryItem(name: "select", value: "id,nome,targa,tipo,marca,modello,proprieta,stato"),
            URLQueryItem(name: "stato", value: "in.(disponibile,in_uso)"),
            URLQueryItem(name: "order", value: "nome.asc")
        ], session: active)
        let assignments: [VehicleAssignmentRow] = try await get("vehicle_assignments", query: [
            URLQueryItem(name: "select", value: "id,vehicle_id,user_id,data_inizio,ora_inizio,destinazione,km_partenza,note,user:users(nome,cognome)"),
            URLQueryItem(name: "stato", value: "eq.attiva")
        ], session: active)
        let byVehicle = Dictionary(assignments.map { ($0.vehicleID, $0) }, uniquingKeysWith: { first, _ in first })
        return vehicles.map { vehicle in
            let assignment = byVehicle[vehicle.id]
            let assignedName = [assignment?.user?.name, assignment?.user?.surname]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            return EmployeeVehicle(id: vehicle.id, name: vehicle.name ?? "Mezzo", plate: vehicle.plate ?? "",
                type: vehicle.type ?? "", brand: vehicle.brand, model: vehicle.model,
                ownership: vehicle.ownership == "noleggio" ? "noleggio" : "aziendale", status: vehicle.status ?? "",
                assignmentStartDate: assignment?.startDate, assignmentStartTime: assignment?.startTime,
                destination: assignment?.destination, startingKilometers: assignment?.startingKilometers,
                assignmentNote: assignment?.note,
                assignmentID: assignment?.id, assignedUserID: assignment?.userID,
                assignedUserName: assignedName.isEmpty ? nil : assignedName)
        }
    }

    func takeVehicle(_ vehicle: EmployeeVehicle, employeeID: String, session active: EmployeeSession) async throws {
        let assignments: [[String: Any]] = try await rawGet("vehicle_assignments", query: [
            URLQueryItem(name: "select", value: "id,vehicle_id,note"),
            URLQueryItem(name: "user_id", value: "eq.\(employeeID)"),
            URLQueryItem(name: "stato", value: "eq.attiva")
        ], session: active)
        let now = Date()
        let day = DateFormatter.isoDay.string(from: now)
        let clock = DateFormatter.isoClock.string(from: now)
        for assignment in assignments {
            guard let assignmentID = assignment["id"] as? String,
                  let vehicleID = assignment["vehicle_id"] as? String else { continue }
            try await patch("vehicle_assignments", query: [URLQueryItem(name: "id", value: "eq.\(assignmentID)")],
                values: ["data_fine": day, "ora_fine": clock, "stato": "completata",
                         "note": "Chiuso automaticamente per nuova presa mezzo"], session: active)
            try await patch("vehicles", query: [URLQueryItem(name: "id", value: "eq.\(vehicleID)")],
                            values: ["stato": "disponibile"], session: active)
        }
        var request = makeRequest(url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/vehicle_assignments"), method: "POST", token: active.accessToken)
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "vehicle_id": vehicle.id, "user_id": employeeID, "data_inizio": day,
            "ora_inizio": clock, "stato": "attiva"
        ])
        _ = try await sessionData(for: request)
        try await patch("vehicles", query: [URLQueryItem(name: "id", value: "eq.\(vehicle.id)")],
                        values: ["stato": "in_uso"], session: active)
    }

    func finishVehicle(_ vehicle: EmployeeVehicle, session active: EmployeeSession) async throws {
        guard let assignmentID = vehicle.assignmentID else { return }
        try await patch("vehicle_assignments", query: [URLQueryItem(name: "id", value: "eq.\(assignmentID)")],
            values: ["data_fine": DateFormatter.isoDay.string(from: Date()),
                     "ora_fine": DateFormatter.isoClock.string(from: Date()), "stato": "completata"], session: active)
        try await patch("vehicles", query: [URLQueryItem(name: "id", value: "eq.\(vehicle.id)")],
                        values: ["stato": "disponibile"], session: active)
    }

    func findKit(code: String, session active: EmployeeSession) async throws -> EmployeeKit? {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        let base = [URLQueryItem(name: "select", value: "id,nome_kit,codice_kit,codice_consegna,destinatario_nome,stato"), URLQueryItem(name: "limit", value: "1")]
        let byDelivery: [EmployeeKit] = try await get("v_kits_completi", query: base + [URLQueryItem(name: "codice_consegna", value: "eq.\(normalized)")], session: active)
        if let kit = byDelivery.first { return kit }
        let byCode: [EmployeeKit] = try await get("v_kits_completi", query: base + [URLQueryItem(name: "codice_kit", value: "eq.\(normalized)")], session: active)
        if let kit = byCode.first { return kit }
        guard UUID(uuidString: normalized) != nil else { return nil }
        let byID: [EmployeeKit] = try await get("v_kits_completi", query: base + [URLQueryItem(name: "id", value: "eq.\(normalized)")], session: active)
        return byID.first
    }

    func loadKitComponents(kitID: String, session active: EmployeeSession) async throws -> [EmployeeKitComponent] {
        let rows: [EmployeeKitItemRow] = try await get("kit_items", query: [
            URLQueryItem(name: "select", value: "id,quantita,seriali,components!prodotto_id(nome,codice,barcode,ha_seriale)"),
            URLQueryItem(name: "kit_id", value: "eq.\(kitID)")
        ], session: active)
        return rows.map { row in
            EmployeeKitComponent(id: row.id, name: row.component?.name ?? "Componente",
                code: row.component?.code ?? "", barcode: row.component?.barcode ?? "",
                quantity: row.quantity ?? 1, serialRequired: row.component?.serialRequired ?? false,
                expectedSerials: row.serials ?? [])
        }
    }

    func confirmKitDelivery(kitID: String, profile: EmployeeProfile, session active: EmployeeSession) async throws {
        try await patch("kits", query: [URLQueryItem(name: "id", value: "eq.\(kitID)")], values: [
            "stato": "consegnato", "consegnato_a": ISO8601DateFormatter().string(from: Date()),
            "consegnato_da_user": profile.id, "consegnato_da_nome": profile.displayName
        ], session: active)
    }

    func internalThreads(session active: EmployeeSession) async throws -> [EmployeeInternalThread] {
        try await rpc("list_internal_threads", values: [:], session: active)
    }

    func internalMessages(threadID: String, session active: EmployeeSession) async throws -> [EmployeeInternalMessage] {
        try await rpc("get_internal_messages", values: ["conversation": threadID], session: active)
    }

    func internalDraft(threadID: String, session active: EmployeeSession) async throws -> EmployeeInternalDraft? {
        let data = try await rpcData("get_internal_draft", values: ["conversation": threadID], session: active)
        if (try? JSONSerialization.jsonObject(with: data)) is NSNull { return nil }
        return try decoder.decode(EmployeeInternalDraft.self, from: data)
    }

    func prepareInternalMessage(id: String, threadID: String?, title: String, body: String,
                                session active: EmployeeSession) async throws -> PreparedEmployeeInternalMessage {
        try await rpc("prepare_internal_message", values: [
            "message_id": id, "conversation": threadID as Any? ?? NSNull(),
            "title": title, "message_body": body
        ], session: active)
    }

    func uploadInternalAttachment(_ upload: EmployeeInternalUpload, threadID: String, messageID: String,
                                  session active: EmployeeSession) async throws -> EmployeeInternalAttachment {
        let extensionsByMimeType = [
            "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/gif": "gif",
            "application/pdf": "pdf", "text/plain": "txt", "application/msword": "doc",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx",
            "application/vnd.ms-excel": "xls",
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx"
        ]
        guard let fileExtension = extensionsByMimeType[upload.mimeType] else {
            throw EmployeeServiceError.requestFailed("Formato allegato non supportato.")
        }
        guard !upload.data.isEmpty, upload.data.count <= 10 * 1024 * 1024 else {
            throw EmployeeServiceError.requestFailed("Ogni allegato deve essere tra 1 byte e 10 MB.")
        }
        let name = upload.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200 else {
            throw EmployeeServiceError.requestFailed("Nome allegato non valido o troppo lungo.")
        }
        let path = "\(threadID)/\(messageID)/allegato-\(UUID().uuidString.lowercased()).\(fileExtension)"
        let encodedPath = path.split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        var request = makeRequest(
            url: SupabaseConfiguration.baseURL.appending(path: "storage/v1/object/internal-communications/\(encodedPath)"),
            method: "POST",
            token: active.accessToken
        )
        request.setValue(upload.mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue("true", forHTTPHeaderField: "x-upsert")
        request.httpBody = upload.data
        _ = try await sessionData(for: request)
        return EmployeeInternalAttachment(path: path, name: name)
    }

    func saveInternalDraft(id: String, attachments: [EmployeeInternalAttachment],
                           session active: EmployeeSession) async throws {
        _ = try await rpcData("save_internal_draft", values: [
            "message_id": id,
            "files": try JSONSerialization.jsonObject(with: encoder.encode(attachments))
        ], session: active)
    }

    func publishInternalMessage(id: String, attachments: [EmployeeInternalAttachment],
                                session active: EmployeeSession) async throws {
        _ = try await rpcData("publish_internal_message", values: [
            "message_id": id,
            "files": try JSONSerialization.jsonObject(with: encoder.encode(attachments))
        ], session: active)
    }

    func deleteInternalAttachments(paths: [String], session active: EmployeeSession) async throws {
        guard !paths.isEmpty else { return }
        var request = makeRequest(
            url: SupabaseConfiguration.baseURL.appending(path: "storage/v1/object/internal-communications"),
            method: "DELETE",
            token: active.accessToken
        )
        request.httpBody = try JSONSerialization.data(withJSONObject: ["prefixes": paths])
        _ = try await sessionData(for: request)
    }

    func markInternalThreadRead(threadID: String, through: String, session active: EmployeeSession) async throws {
        _ = try await rpcData("read_internal_thread", values: ["conversation": threadID, "through_time": through], session: active)
    }

    func internalAttachmentURL(path: String, session active: EmployeeSession) async throws -> URL {
        let encodedPath = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        var request = makeRequest(url: SupabaseConfiguration.baseURL.appending(path: "storage/v1/object/sign/internal-communications/\(encodedPath)"), method: "POST", token: active.accessToken)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["expiresIn": 300])
        struct SignedURL: Decodable { let signedURL: String; enum CodingKeys: String, CodingKey { case signedURL = "signedURL" } }
        let result: SignedURL = try await send(request)
        let normalized = result.signedURL.hasPrefix("/storage/v1") ? result.signedURL : "/storage/v1\(result.signedURL)"
        guard let url = URL(string: normalized, relativeTo: SupabaseConfiguration.baseURL)?.absoluteURL else {
            throw EmployeeServiceError.invalidResponse
        }
        return url
    }

    func canAccessVerifications(session active: EmployeeSession) async throws -> Bool {
        try await rpc("can_access_verifiche", values: [:], session: active)
    }

    func loadVerifications(session active: EmployeeSession) async throws -> EmployeeVerificationArchive {
        try await rpc("get_active_verifiche_archive", values: [:], session: active)
    }

    func saveVerification(_ sheet: EmployeeVerificationSheet, session active: EmployeeSession) async throws -> EmployeeVerificationSheet {
        let data: [String: EmployeeJSONValue] = [
            "id": .string(sheet.id), "luogo": .string(sheet.place), "quadro": .string(sheet.panel),
            "data_verifica": sheet.date.map(EmployeeJSONValue.string) ?? .null,
            "gruppo_id": sheet.groupID.map(EmployeeJSONValue.string) ?? .null,
            "righe": .array(sheet.rows.map { .object($0.values) })
        ]
        return try await rpc("save_active_verifiche_sheet", values: [
            "sheet_id": sheet.id, "expected_updated_at": sheet.updatedAt,
            "sheet_data": try JSONSerialization.jsonObject(with: encoder.encode(data))
        ], session: active)
    }

    func setCommunicationState(_ message: EmployeeCommunication, profile: EmployeeProfile,
                               session active: EmployeeSession, action: EmployeeCommunicationAction) async throws {
        let (column, isReadArray): (String, Bool) = switch action {
        case .read, .unread: ("letta_da", true)
        case .archive, .restore: ("archiviata_da", true)
        case .delete: ("eliminata_da", false)
        }
        let rows = try await rawGet("communications", query: [
            URLQueryItem(name: "select", value: column),
            URLQueryItem(name: "id", value: "eq.\(message.id)"),
            URLQueryItem(name: "limit", value: "1")
        ], session: active)
        guard let row = rows.first else { throw EmployeeServiceError.invalidResponse }
        let body: [String: Any]
        if isReadArray {
            var values = Set(row[column] as? [String] ?? [])
            switch action {
            case .read, .archive: values.insert(profile.id)
            case .unread, .restore: values.remove(profile.id)
            case .delete: break
            }
            body = [column: Array(values)]
        } else {
            var values = (row[column] as? [[String: String]] ?? []).map {
                EmployeeDeletion(userID: $0["user_id"] ?? "", deletedAt: $0["deleted_at"] ?? "")
            }
            if !values.contains(where: { $0.userID == profile.id }) {
                values.append(EmployeeDeletion(userID: profile.id, deletedAt: ISO8601DateFormatter().string(from: Date())))
            }
            body = [column: try JSONSerialization.jsonObject(with: JSONEncoder().encode(values))]
        }
        var request = makeRequest(url: restURL("communications", query: [URLQueryItem(name: "id", value: "eq.\(message.id)")]),
                                  method: "PATCH", token: active.accessToken)
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        _ = try await sessionData(for: request)
    }

    func loadTasks(employeeID: String, session active: EmployeeSession) async throws -> [EmployeeTask] {
        let teams: [TeamRow] = try await get("team_members", query: [
            URLQueryItem(name: "select", value: "team_id"), URLQueryItem(name: "user_id", value: "eq.\(employeeID)")
        ], session: active)
        let assignments: [TaskAssignmentRow] = try await get("task_assignments", query: [
            URLQueryItem(name: "select", value: "task_id"), URLQueryItem(name: "user_id", value: "eq.\(employeeID)")
        ], session: active)
        var tasks = try await fetchTasks(filter: URLQueryItem(name: "assigned_user_id", value: "eq.\(employeeID)"), session: active)
        let teamIDs = Array(Set(teams.map(\.teamID)))
        if !teamIDs.isEmpty {
            tasks += try await fetchTasks(filter: URLQueryItem(name: "assigned_team_id", value: "in.(\(teamIDs.joined(separator: ",")))"), session: active)
        }
        let taskIDs = Array(Set(assignments.map(\.taskID)))
        if !taskIDs.isEmpty {
            tasks += try await fetchTasks(filter: URLQueryItem(name: "id", value: "in.(\(taskIDs.joined(separator: ",")))"), session: active)
        }
        return Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values
            .filter { $0.visible != false && !$0.isFinished }
            .sorted { ($0.deadline ?? "9999") < ($1.deadline ?? "9999") }
    }

    func clockIn(employeeID: String, session active: EmployeeSession) async throws {
        if let absence = try await loadCurrentCalendarAbsence(employeeID: employeeID, session: active) {
            throw EmployeeServiceError.requestFailed(
                "Timbratura non richiesta: \(absence.type ?? "Assenza") fino al \(absence.endDate)."
            )
        }
        var request = makeRequest(url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/timbrature"), method: "POST", token: active.accessToken)
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "user_id": employeeID, "data": DateFormatter.isoDay.string(from: Date()),
            "ora_ingresso": DateFormatter.isoClock.string(from: Date()), "tipo": "normale", "stato": "approved"
        ])
        _ = try await sessionData(for: request)
    }

    func clockOut(attendanceID: String, session active: EmployeeSession) async throws {
        try await updateAttendance(attendanceID, values: ["uscita_at": ISO8601DateFormatter().string(from: Date())], session: active)
    }

    func startBreak(attendanceID: String, session active: EmployeeSession) async throws {
        try await updateAttendance(attendanceID, values: [
            "pausa_inizio_at": ISO8601DateFormatter().string(from: Date())
        ], session: active)
    }

    func endBreak(attendance: EmployeeAttendance, session active: EmployeeSession) async throws {
        try await updateAttendance(attendance.id, values: [
            "pausa_fine_at": ISO8601DateFormatter().string(from: Date())
        ], session: active)
    }

    private func loadProfile(authID: String, accessToken: String) async throws -> EmployeeProfile {
        let profiles: [EmployeeProfile] = try await get("users", query: [
            URLQueryItem(name: "select", value: "id,nome,cognome,ruolo,stato,pausa_pranzo_minuti,foto_profilo,first_login"),
            URLQueryItem(name: "auth_id", value: "eq.\(authID)"),
            URLQueryItem(name: "limit", value: "1")
        ], token: accessToken)
        guard let profile = profiles.first else { throw EmployeeServiceError.profileNotFound }
        return profile
    }

    private func validateEmployee(_ profile: EmployeeProfile) throws {
        guard profile.stato.lowercased() == "attivo" else { throw EmployeeServiceError.inactiveAccount }
    }

    private func fetchTasks(filter: URLQueryItem, session active: EmployeeSession) async throws -> [EmployeeTask] {
        try await get("tasks", query: [
            URLQueryItem(name: "select", value: "id,titolo,descrizione,stato,priorita,data_inizio,scadenza,ora_inizio,ora_fine,progresso,note_progresso,visibile,pdf_report_url,firma_cliente,giornate_json,parent_task_id,client:clients(ragione_sociale,citta)"),
            filter
        ], session: active)
    }

    private func updateAttendance(_ id: String, values: [String: Any], session active: EmployeeSession) async throws {
        var query = [
            URLQueryItem(name: "id", value: "eq.\(id)"),
            URLQueryItem(name: "ora_uscita", value: "is.null"),
            URLQueryItem(name: "select", value: "id")
        ]
        if values["pausa_inizio_at"] != nil {
            query += [URLQueryItem(name: "pausa_inizio", value: "is.null"),
                      URLQueryItem(name: "pausa_fine", value: "is.null")]
        }
        if values["pausa_fine_at"] != nil {
            query += [URLQueryItem(name: "pausa_inizio", value: "not.is.null"),
                      URLQueryItem(name: "pausa_fine", value: "is.null")]
        }
        var request = makeRequest(url: restURL("timbrature", query: query), method: "PATCH", token: active.accessToken)
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        let rows: [[String: String]] = try await send(request)
        guard rows.count == 1 else {
            throw EmployeeServiceError.requestFailed("Il turno è già stato chiuso o non è più disponibile. Aggiorna le timbrature.")
        }
    }

    private func get<T: Decodable>(_ table: String, query: [URLQueryItem], session active: EmployeeSession) async throws -> T {
        try await get(table, query: query, token: active.accessToken)
    }

    private func get<T: Decodable>(_ table: String, query: [URLQueryItem], token: String) async throws -> T {
        let request = makeRequest(url: restURL(table, query: query), method: "GET", token: token)
        return try await send(request)
    }

    private func restURL(_ table: String, query: [URLQueryItem]) -> URL {
        var components = URLComponents(url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/\(table)"), resolvingAgainstBaseURL: false)!
        components.queryItems = query
        return components.url!
    }

    private func rawGet(_ table: String, query: [URLQueryItem], session active: EmployeeSession) async throws -> [[String: Any]] {
        let request = makeRequest(url: restURL(table, query: query), method: "GET", token: active.accessToken)
        let data = try await sessionData(for: request)
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw EmployeeServiceError.invalidResponse
        }
        return rows
    }

    private func patch(_ table: String, query: [URLQueryItem], values: [String: Any], session active: EmployeeSession) async throws {
        var request = makeRequest(url: restURL(table, query: query), method: "PATCH", token: active.accessToken)
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        _ = try await sessionData(for: request)
    }

    private func rpc<T: Decodable>(_ function: String, values: [String: Any], session active: EmployeeSession) async throws -> T {
        let data = try await rpcData(function, values: values, session: active)
        return try decoder.decode(T.self, from: data)
    }

    private func rpcData(_ function: String, values: [String: Any], session active: EmployeeSession,
                         diagnostic: (String, String, Int)? = nil) async throws -> Data {
        var request = makeRequest(url: SupabaseConfiguration.baseURL.appending(path: "rest/v1/rpc/\(function)"), method: "POST", token: active.accessToken)
        request.httpBody = try JSONSerialization.data(withJSONObject: values)
        return try await sessionData(for: request, diagnostic: diagnostic)
    }

    private func makeRequest(url: URL, method: String, token: String? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(SupabaseConfiguration.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data = try await sessionData(for: request)
        do {
            return try decoder.decode(T.self, from: data)
        } catch let error as DecodingError {
            throw EmployeeServiceError.requestFailed(employeeResponseDecodingMessage(
                error, resource: request.url?.lastPathComponent ?? "Supabase"
            ))
        }
    }

    private func sessionData(for request: URLRequest, diagnostic: (String, String, Int)? = nil) async throws -> Data {
        let started = ProcessInfo.processInfo.systemUptime
        #if DEBUG
        if let diagnostic {
            NSLog("AttendanceAccept fase=%@ id=%@ revisione=%d utc=%@ inizio", diagnostic.0, diagnostic.1, diagnostic.2, ISO8601DateFormatter().string(from: Date()))
        }
        #endif
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            #if DEBUG
            if let diagnostic {
                NSLog("AttendanceAccept fase=%@ id=%@ revisione=%d utc=%@ durata_ms=%d http=non_disponibile tipo=%@",
                      diagnostic.0, diagnostic.1, diagnostic.2, ISO8601DateFormatter().string(from: Date()),
                      Int((ProcessInfo.processInfo.systemUptime - started) * 1000), String(describing: type(of: error)))
            }
            #endif
            throw error
        }
        guard let http = response as? HTTPURLResponse else { throw EmployeeServiceError.invalidResponse }
        #if DEBUG
        if let diagnostic {
            let body = try? JSONDecoder().decode(ServiceErrorBody.self, from: data)
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
            func safe(_ value: String?) -> String {
                guard let value, !value.isEmpty, value.count <= 128,
                      value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return "non_disponibile" }
                return value
            }
            let knownMessages = [
                "La proposta non è più disponibile. Aggiorna e riprova.",
                "La timbratura è cambiata: chiedi all’ufficio una nuova proposta.",
                "Le timbrature sono cambiate: chiedi all’ufficio una nuova proposta."
            ]
            let message = body?.message.flatMap { knownMessages.contains($0) ? $0 : nil } ?? "omesso_per_privacy"
            let requestID = http.value(forHTTPHeaderField: "sb-request-id") ?? http.value(forHTTPHeaderField: "x-request-id") ?? http.value(forHTTPHeaderField: "cf-ray")
            NSLog("AttendanceAccept fase=%@ id=%@ revisione=%d utc=%@ durata_ms=%d http=%d codice=%@ messaggio=%@ richiesta=%@",
                  diagnostic.0, diagnostic.1, diagnostic.2, ISO8601DateFormatter().string(from: Date()),
                  Int((ProcessInfo.processInfo.systemUptime - started) * 1000), http.statusCode,
                  safe(body?.code), message, safe(requestID))
        }
        #endif
        guard (200..<300).contains(http.statusCode) else {
            if request.httpMethod == "POST", request.url?.path == "/rest/v1/rpc/task_work_action",
               let rejection = EmployeeTaskWorkRejection.databaseResponse(status: http.statusCode, data: data) {
                throw rejection
            }
            let detail = (try? JSONDecoder().decode(ServiceErrorBody.self, from: data))?.message
            throw EmployeeServiceError.requestFailed(detail ?? "Richiesta non riuscita (\(http.statusCode)).")
        }
        return data
    }

    private func makeSession(_ response: AuthResponse) -> EmployeeSession {
        EmployeeSession(accessToken: response.accessToken, refreshToken: response.refreshToken,
                        expiresAt: Date().addingTimeInterval(TimeInterval(response.expiresIn)))
    }
}

private struct ServiceErrorBody: Decodable { let message: String?; let code: String? }

func employeeResponseDecodingMessage(_ error: DecodingError, resource: String) -> String {
    let path: [CodingKey]
    switch error {
    case .keyNotFound(let key, let context): path = context.codingPath + [key]
    case .typeMismatch(_, let context), .valueNotFound(_, let context),
         .dataCorrupted(let context): path = context.codingPath
    @unknown default: path = []
    }
    let field = path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
    return "Impossibile leggere \(resource): \(field.isEmpty ? "formato della risposta" : "campo \(field)") non valido."
}

enum EmployeeServiceError: LocalizedError {
    case requestFailed(String)
    case invalidResponse
    case profileNotFound
    case inactiveAccount

    var errorDescription: String? {
        switch self {
        case .requestFailed(let message): message
        case .invalidResponse: "Risposta Supabase non valida."
        case .profileNotFound: "Profilo dipendente non trovato."
        case .inactiveAccount: "Account non attivo. Contatta l'ufficio."
        }
    }
}

private extension DateFormatter {
    static let attendanceDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    static let isoDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static let isoClock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
