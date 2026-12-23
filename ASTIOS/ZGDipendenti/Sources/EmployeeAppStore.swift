import Combine
import Foundation

enum EmployeeShiftState {
    case notStarted
    case working
    case onBreak
    case finished

    init(_ attendance: EmployeeAttendance?) {
        guard let attendance, !(attendance.checkIn ?? "").isEmpty else {
            self = .notStarted
            return
        }
        if !(attendance.checkOut ?? "").isEmpty {
            self = .finished
        } else if !(attendance.breakStart ?? "").isEmpty && (attendance.breakEnd ?? "").isEmpty {
            self = .onBreak
        } else {
            self = .working
        }
    }

    var title: String {
        switch self {
        case .notStarted: "Il tuo turno"
        case .working: "Sei al lavoro"
        case .onBreak: "Sei in pausa"
        case .finished: "Turno concluso"
        }
    }

    var actionTitle: String {
        switch self {
        case .notStarted: "Timbra ingresso"
        case .working: "Timbra uscita"
        case .onBreak: "Termina pausa"
        case .finished: "Timbra ingresso"
        }
    }
}

func selectedEmployeeAttendance(_ entries: [EmployeeAttendance], selectedID: String?) -> EmployeeAttendance? {
    entries.first { $0.id == selectedID } ?? entries.first
}

enum EmployeePushDestination: Equatable {
    case today, tasks, alerts, requests, internalMessages
}

@MainActor
final class EmployeeAppStore: ObservableObject {
    @Published private(set) var profile: EmployeeProfile?
    @Published private(set) var attendance: EmployeeAttendance?
    @Published private(set) var openAttendance: [EmployeeAttendance] = []
    @Published private(set) var calendarAbsence: EmployeeCalendarAbsence?
    @Published private(set) var calendarAbsences: [EmployeeCalendarAbsence] = []
    @Published private(set) var attendanceAvailable = false
    @Published private(set) var attendanceHistory: [EmployeeAttendance] = []
    @Published private(set) var attendanceHistoryLoading = false
    @Published private(set) var attendanceHistoryError: String?
    @Published private(set) var attendanceChangesUnread: [EmployeeAttendanceChange] = []
    @Published private(set) var attendanceEventsUnread: [EmployeeAttendanceEvent] = []
    @Published private(set) var attendanceChangesHistory: [EmployeeAttendanceChange] = []
    @Published private(set) var legacyAttendanceHistory: [EmployeeLegacyAttendanceHistory] = []
    @Published private(set) var attendanceHistoryEvents: [String: [EmployeeAttendanceHistoryEvent]] = [:]
    @Published private(set) var attendanceChangesError: String?
    @Published private(set) var attendanceChangesHistoryError: String?
    @Published private(set) var attendanceChangesLoading = false
    @Published private(set) var attendanceChangesSaving = false
    private var loadingAttendanceChangesUnread = false
    private var attendanceChangesRefreshAgain = false
    private var attendanceChangesUnreadRequest = UUID()
    private var attendanceChangesHistoryRequest = UUID()
    private var attendanceChangesSaveRequest = UUID()
    private var attendanceHistoryRequest = UUID()
    @Published private(set) var tasks: [EmployeeTask] = []
    @Published private(set) var communications: [EmployeeCommunication] = []
    @Published private(set) var requests: [EmployeeRequest] = []
    @Published private(set) var vehicles: [EmployeeVehicle] = []
    @Published private(set) var vehicleError: String?
    @Published private(set) var isLoadingVehicles = false
    @Published private(set) var internalThreads: [EmployeeInternalThread] = []
    @Published private(set) var internalMessages: [EmployeeInternalMessage] = []
    @Published private(set) var kit: EmployeeKit?
    @Published private(set) var kitComponents: [EmployeeKitComponent] = []
    @Published private(set) var verificationAllowed = false
    @Published private(set) var verificationArchive: EmployeeVerificationArchive?
    @Published private(set) var pushNotificationsEnabled = false
    @Published private(set) var pushPermissionDenied = false
    @Published private(set) var pushRegistrationMessage: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published var errorMessage: String?
    @Published private(set) var attendanceError: String?
    @Published private(set) var clockReminder: EmployeeClockReminder?
    @Published var pushDestination: EmployeePushDestination?
    private var isRefreshingAttendance = false
    private var isLoadingHome = false
    private var pendingPushAction: [AnyHashable: Any]?

    private let service = EmployeeSupabaseService()
    private var session: EmployeeSession?
    private var pushAuthorizationGranted = false
    private let pushTokenKey = "zg.employee.ios.push-token"

    var shiftState: EmployeeShiftState { EmployeeShiftState(attendance) }

    @Published private(set) var taskWorkState: EmployeeTaskWorkState?
    @Published private(set) var taskWorkTaskID: UUID?
    @Published private(set) var taskWorkPending: EmployeeTaskWorkPending?
    @Published private(set) var taskWorkBusy = false
    @Published private(set) var taskWorkError: String?
    private var taskWorkJournal = EmployeeTaskWorkJournal()
    private var taskWorkGeneration = UUID()
    private var taskWorkClockUptime: TimeInterval?

    var taskWorkNow: Date? {
        guard let state = taskWorkState, let taskWorkClockUptime else { return nil }
        return state.server_now.addingTimeInterval(max(0, ProcessInfo.processInfo.systemUptime - taskWorkClockUptime))
    }

    private func anchorTaskWorkClock() {
        taskWorkClockUptime = ProcessInfo.processInfo.systemUptime
    }

    func invalidateTaskWorkState() {
        taskWorkState = nil
    }

    func loadTaskWork(taskID: UUID) async {
        guard !taskWorkBusy, let profile, let session, let userID = UUID(uuidString: profile.id) else { return }
        let generation = taskWorkGeneration
        taskWorkBusy = true
        taskWorkTaskID = taskID
        taskWorkState = nil
        taskWorkError = nil
        defer { if taskWorkGeneration == generation { taskWorkBusy = false } }
        do {
            taskWorkPending = try taskWorkJournal.read(userID: userID)
            let state = try await service.taskWorkState(taskID: taskID, session: session)
            guard taskWorkGeneration == generation, self.profile?.id == profile.id else { return }
            anchorTaskWorkClock()
            taskWorkState = state
        } catch {
            guard taskWorkGeneration == generation, self.profile?.id == profile.id else { return }
            taskWorkError = "Stato ore effettive non disponibile. Controlli disabilitati: \(error.localizedDescription)"
        }
    }

    func performTaskWork(taskID: UUID, action: EmployeeTaskWorkAction?, finished: Bool) async {
        guard !taskWorkBusy, let profile, let session, let userID = UUID(uuidString: profile.id) else { return }
        let generation = taskWorkGeneration
        taskWorkBusy = true
        taskWorkError = nil
        var firstAttemptAwaitingResponse = false
        var receiptVerified = false
        var journalCleared = false
        defer { if taskWorkGeneration == generation { taskWorkBusy = false } }
        do {
            let pending: EmployeeTaskWorkPending
            if let saved = try taskWorkJournal.read(userID: userID) {
                // A retry never derives an action or a new UUID from the current screen.
                pending = saved
            } else {
                guard let action, taskWorkTaskID == taskID, let state = taskWorkState,
                      state.actions(taskID: taskID, finished: finished).contains(action) else {
                    throw EmployeeTaskWorkError.invalidState
                }
                pending = EmployeeTaskWorkPending(id: UUID(), taskID: taskID, userID: userID, action: action)
                try taskWorkJournal.save(pending)
                firstAttemptAwaitingResponse = true
            }
            taskWorkPending = pending
            taskWorkState = nil
            try await service.taskWorkAction(pending, session: session)
            receiptVerified = true
            firstAttemptAwaitingResponse = false
            guard taskWorkGeneration == generation, self.profile?.id == profile.id else { return }
            // A verified receipt confirms the action even if assignment revocation prevents a state refresh.
            try taskWorkJournal.remove(userID: userID)
            taskWorkPending = nil
            journalCleared = true
            let state = try await service.taskWorkState(taskID: taskID, session: session)
            guard taskWorkGeneration == generation, self.profile?.id == profile.id else { return }
            taskWorkTaskID = taskID
            anchorTaskWorkClock()
            taskWorkState = state
        } catch {
            guard taskWorkGeneration == generation, self.profile?.id == profile.id else { return }
            taskWorkState = nil
            if receiptVerified {
                taskWorkError = journalCleared
                    ? "Timbratura confermata dalla ricevuta. Stato non disponibile; controlli disabilitati finché l'aggiornamento non riesce: \(error.localizedDescription)"
                    : "Ricevuta verificata, ma diario locale non aggiornato. Richiesta conservata per riprova e controlli bloccati: \(error.localizedDescription)"
                return
            }
            if let rejection = error as? EmployeeTaskWorkRejection {
                if firstAttemptAwaitingResponse {
                    do {
                        try taskWorkJournal.remove(userID: userID)
                        taskWorkPending = nil
                        taskWorkError = "Richiesta rifiutata dal database: \(rejection.message) Nessuna timbratura registrata da questa richiesta. Aggiorna lo stato prima di proseguire."
                    } catch {
                        taskWorkError = "Richiesta rifiutata dal database, ma impossibile aggiornare il diario locale. Controlli bloccati: \(error.localizedDescription)"
                    }
                } else {
                    // A rolled-back retry does not prove that an earlier, unanswered attempt rolled back.
                    taskWorkError = "Il database ha rifiutato la riprova: \(rejection.message) L'esito del tentativo precedente resta non confermato; richiesta conservata per verifica e riprova."
                }
                return
            }
            taskWorkError = "Esito non confermato. Nessuna nuova azione consentita; riprova la stessa richiesta: \(error.localizedDescription)"
        }
    }

    private func resetTaskWork() {
        taskWorkGeneration = UUID()
        taskWorkState = nil
        taskWorkTaskID = nil
        taskWorkPending = nil
        taskWorkBusy = false
        taskWorkError = nil
        taskWorkClockUptime = nil
    }

    func refreshAttendanceChanges() async {
        guard let profile, let session else { return }
        if loadingAttendanceChangesUnread {
            attendanceChangesRefreshAgain = true
            return
        }
        let request = UUID()
        attendanceChangesUnreadRequest = request
        loadingAttendanceChangesUnread = true
        defer { if attendanceChangesUnreadRequest == request { loadingAttendanceChangesUnread = false } }
        repeat {
            attendanceChangesRefreshAgain = false
            do {
                let changes = try await service.loadAttendanceChanges(employeeID: profile.id, month: nil, session: session)
                let events = try await service.unreadAttendanceEvents(session: session)
                guard self.profile?.id == profile.id, attendanceChangesUnreadRequest == request, !Task.isCancelled else { return }
                attendanceChangesUnread = changes
                attendanceEventsUnread = events
                attendanceChangesError = nil
            } catch {
                guard self.profile?.id == profile.id, attendanceChangesUnreadRequest == request, !Task.isCancelled else { return }
                attendanceChangesError = "Impossibile caricare gli avvisi orari: \(error.localizedDescription)"
            }
        } while attendanceChangesRefreshAgain
    }

    func acknowledgeAttendanceEvent(_ event: EmployeeAttendanceEvent) async {
        guard let session, let profile else { return }
        do {
            try await service.acknowledgeAttendanceEvent(event, session: session)
            guard self.profile?.id == profile.id, !Task.isCancelled else { return }
            await refreshAttendanceChanges()
        } catch {
            guard self.profile?.id == profile.id, !Task.isCancelled else { return }
            attendanceChangesError = "Conferma avviso non riuscita: \(error.localizedDescription)"
        }
    }

    func acceptAttendanceChange(_ change: EmployeeAttendanceChange) async -> Bool {
        await performAttendanceAcceptance(change, index: nil)
    }

    private func performAttendanceAcceptance(_ change: EmployeeAttendanceChange, index: Int?) async -> Bool {
        guard let profile, let session, !attendanceChangesSaving else { return false }
        let request = UUID()
        attendanceChangesSaveRequest = request
        attendanceChangesSaving = true
        defer { if attendanceChangesSaveRequest == request { attendanceChangesSaving = false } }
        let key = "attendance-accept-uncertain:\(profile.id):\(change.id):\(index.map(String.init) ?? "all")"
        if !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            do {
                if let index {
                    try await service.decideAttendanceShift(change, index: index, accept: true, note: nil, session: session)
                } else {
                    try await service.acceptAttendanceChange(change, session: session)
                }
                guard self.profile?.id == profile.id, attendanceChangesSaveRequest == request, !Task.isCancelled else { return false }
                UserDefaults.standard.removeObject(forKey: key)
                await refreshAfterAttendanceAcceptance(change)
                await refreshAttendance()
                return true
            } catch {
                guard self.profile?.id == profile.id, attendanceChangesSaveRequest == request, !Task.isCancelled else { return false }
            }
        }
        do {
            let current = try await service.loadAttendanceChange(change, employeeID: profile.id, session: session)
            guard self.profile?.id == profile.id, attendanceChangesSaveRequest == request, !Task.isCancelled else { return false }
            let accepted: Bool
            if let index, case .object(let payload)? = current.alignmentPayload,
               case .object(let decisions)? = payload["shift_decisions"],
               case .object(let decision)? = decisions[String(index)] {
                accepted = decision["status"]?.stringValue == "accepted"
            } else {
                accepted = index == nil && current.status == "accepted"
            }
            UserDefaults.standard.removeObject(forKey: key)
            await refreshAfterAttendanceAcceptance(change)
            if accepted {
                await refreshAttendance()
                return true
            }
            attendanceChangesError = current.status == "pending" && current.revision == change.revision
                ? "La proposta risulta ancora in sospeso. Attendi qualche istante e riprova."
                : "La proposta è cambiata. Aggiorna lo storico e chiedi all’ufficio una nuova proposta."
        } catch {
            guard self.profile?.id == profile.id, attendanceChangesSaveRequest == request, !Task.isCancelled else { return false }
            attendanceChangesError = "Non è stato possibile verificare la conferma. Controlla la connessione e riprova la verifica."
        }
        return false
    }

    private func refreshAfterAttendanceAcceptance(_ change: EmployeeAttendanceChange) async {
        #if DEBUG
        let started = ProcessInfo.processInfo.systemUptime
        NSLog("AttendanceAccept fase=ricaricamento_successivo id=%@ revisione=%d utc=%@ inizio",
              change.id, change.revision, ISO8601DateFormatter().string(from: Date()))
        #endif
        await refreshAttendanceChanges()
        #if DEBUG
        NSLog("AttendanceAccept fase=ricaricamento_successivo id=%@ revisione=%d utc=%@ durata_ms=%d esito=%@",
              change.id, change.revision, ISO8601DateFormatter().string(from: Date()),
              Int((ProcessInfo.processInfo.systemUptime - started) * 1000), attendanceChangesError == nil ? "completato" : "fallito")
        #endif
    }

    func decideAttendanceShift(_ change: EmployeeAttendanceChange, index: Int, accept: Bool, note: String? = nil) async -> Bool {
        if accept { return await performAttendanceAcceptance(change, index: index) }
        guard let session, !attendanceChangesSaving else { return false }
        let request = UUID()
        attendanceChangesSaveRequest = request
        attendanceChangesSaving = true
        defer { if attendanceChangesSaveRequest == request { attendanceChangesSaving = false } }
        do {
            try await service.decideAttendanceShift(change, index: index, accept: accept, note: note, session: session)
            guard attendanceChangesSaveRequest == request, !Task.isCancelled else { return false }
            await refreshAttendanceChanges()
            return true
        } catch {
            guard attendanceChangesSaveRequest == request, !Task.isCancelled else { return false }
            attendanceChangesError = "Decisione non riuscita: \(error.localizedDescription)"
            return false
        }
    }

    func requestAttendanceCorrection(attendanceID: String?, proposal: EmployeeAttendanceChange?,
                                     values: [String: Any], note: String) async -> Bool {
        guard let session, !attendanceChangesSaving else { return false }
        let request = UUID()
        attendanceChangesSaveRequest = request
        attendanceChangesSaving = true
        defer { if attendanceChangesSaveRequest == request { attendanceChangesSaving = false } }
        do {
            try await service.requestAttendanceCorrection(attendanceID: attendanceID, proposal: proposal,
                                                          values: values, note: note, session: session)
            guard attendanceChangesSaveRequest == request, !Task.isCancelled else { return false }
            await refreshAttendanceChanges()
            return true
        } catch {
            guard attendanceChangesSaveRequest == request, !Task.isCancelled else { return false }
            attendanceChangesError = "Richiesta non riuscita: \(error.localizedDescription)"
            return false
        }
    }

    func loadAttendanceChangesHistory(month: Date) async {
        guard let profile, let session else { return }
        let request = UUID()
        attendanceChangesHistoryRequest = request
        attendanceChangesLoading = true
        defer { if attendanceChangesHistoryRequest == request { attendanceChangesLoading = false } }
        do {
            let changes = try await service.loadAttendanceChanges(employeeID: profile.id, month: month, session: session)
            let events = try await service.attendanceHistoryEvents(proposals: changes, session: session)
            let legacy = try await service.legacyAttendanceHistory(month: month, session: session)
            guard self.profile?.id == profile.id, attendanceChangesHistoryRequest == request, !Task.isCancelled else { return }
            attendanceChangesHistory = changes
            legacyAttendanceHistory = legacy
            attendanceHistoryEvents = Dictionary(grouping: events, by: \.proposalID)
            attendanceChangesHistoryError = nil
        } catch {
            guard self.profile?.id == profile.id, attendanceChangesHistoryRequest == request, !Task.isCancelled else { return }
            attendanceChangesHistoryError = "Impossibile caricare le modifiche: \(error.localizedDescription)"
        }
    }

    func restoreSession() async {
        guard profile == nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            guard let restored = try await service.restoreSession() else { return }
            profile = restored.0
            session = restored.1
            await loadHome()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestPushNotifications() async {
        guard profile != nil, profile?.firstLogin != true, session != nil else { return }
        do {
            let granted = try await EmployeePushCenter.shared.requestAuthorization()
            pushAuthorizationGranted = granted
            pushPermissionDenied = !granted
            guard granted else {
                pushNotificationsEnabled = false
                pushRegistrationMessage = "Notifiche disattivate. Puoi abilitarle nelle impostazioni dell’iPhone."
                if let token = UserDefaults.standard.string(forKey: pushTokenKey), let session {
                    try await service.unregisterPushToken(token, session: session)
                    UserDefaults.standard.removeObject(forKey: pushTokenKey)
                }
                return
            }
            await completePushRegistration()
        } catch {
            pushRegistrationMessage = error.localizedDescription
        }
    }

    func completePushRegistration() async {
        guard pushAuthorizationGranted, session != nil else { return }
        guard EmployeePushCenter.shared.hasAPNsToken else {
            pushNotificationsEnabled = false
            pushRegistrationMessage = "Registrazione notifiche Apple in corso…"
            return
        }
        do {
            let token = try await EmployeePushCenter.shared.registrationToken()
            await registerPushToken(token)
        } catch {
            pushNotificationsEnabled = false
            pushRegistrationMessage = error.localizedDescription
        }
    }

    func registerPushToken(_ token: String) async {
        guard pushAuthorizationGranted, EmployeePushCenter.shared.hasAPNsToken,
              !token.isEmpty, let session else { return }
        do {
            try await service.registerPushToken(token, session: session)
            UserDefaults.standard.set(token, forKey: pushTokenKey)
            pushNotificationsEnabled = true
            pushPermissionDenied = false
            pushRegistrationMessage = nil
        } catch {
            pushRegistrationMessage = error.localizedDescription
        }
    }

    func openPushSettings() {
        EmployeePushCenter.shared.openSystemSettings()
    }

    func setPushRegistrationMessage(_ message: String) {
        pushRegistrationMessage = message
    }

    func handlePushAction(_ info: [AnyHashable: Any]) async {
        guard let payload = info["payload"] as? [AnyHashable: Any] else { return }
        guard profile != nil, session != nil, profile?.firstLogin != true else {
            pendingPushAction = info
            return
        }
        guard payload["employee_id"] as? String == profile?.id else { return }
        if payload["type"] as? String != "clock_reminder" {
            switch payload["type"] as? String {
            case "task": pushDestination = .tasks
            case "request_response": pushDestination = .requests
            case "communication":
                pushDestination = payload["reason"] as? String == "internal_thread" ? .internalMessages : .alerts
            default: return
            }
            return
        }
        guard await validateClockPush(payload) else { return }
        if let action = info["action"] as? String, ["snooze", "mute_today"].contains(action) {
            await clockReminderAction(action)
        } else {
            pushDestination = .today
        }
    }

    func validateClockPush(_ payload: [AnyHashable: Any]) async -> Bool {
        guard payload["employee_id"] as? String == profile?.id else { return false }
        await refreshAttendance()
        await refreshClockReminder()
        return attendanceAvailable && calendarAbsence == nil
            && clockReminder?.stage == payload["stage"] as? String
            && clockReminder?.day == payload["day"] as? String
            && clockReminder != nil
    }

    func refreshClockReminder() async {
        guard let session, attendanceAvailable, calendarAbsence == nil else {
            clockReminder = nil
            return
        }
        do {
            let reminder = try await service.currentClockReminder(session: session)
            clockReminder = reminder?.matches(attendance) == true ? reminder : nil
        } catch {
            clockReminder = nil
            pushRegistrationMessage = "Impossibile verificare il promemoria: \(error.localizedDescription)"
        }
    }

    func clockReminderAction(_ action: String) async {
        guard let reminder = clockReminder, let session, !isSaving else { return }
        do {
            try await service.clockPushAction(action, stage: reminder.stage, session: session)
            clockReminder = nil
            pushRegistrationMessage = action == "snooze"
                ? "Promemoria rinviato di 15 minuti."
                : "Promemoria disattivati per oggi."
        } catch {
            pushRegistrationMessage = error.localizedDescription
        }
    }

    func signIn(email: String, password: String) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let signedIn = try await service.signIn(email: email, password: password)
            profile = signedIn.0
            session = signedIn.1
            await loadHome()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func changeOwnPassword(_ password: String) async -> Bool {
        guard let session else { return false }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await service.changeOwnPassword(password, session: session)
            profile?.firstLogin = false
            isSaving = false
            await loadHome()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func loadHome() async {
        guard let profile, let session, !isLoadingHome else { return }
        isLoadingHome = true
        isLoading = true
        defer {
            isLoading = false
            isLoadingHome = false
        }
        attendanceAvailable = false
        do {
            async let assignedTasks = service.loadTasks(employeeID: profile.id, session: session)
            async let currentCommunications = service.loadCommunications(profile: profile, session: session)
            async let currentRequests = service.loadRequests(employeeID: profile.id, session: session)
            async let currentVehicles = service.loadVehicles(session: session)
            async let employeeAbsences = service.loadCalendarAbsences(employeeID: profile.id, session: session)
            await refreshAttendance()
            let result = try await (assignedTasks, currentCommunications, currentRequests, currentVehicles, employeeAbsences)
            guard self.profile?.id == profile.id else { return }
            tasks = result.0
            communications = result.1
            requests = result.2
            vehicles = result.3
            calendarAbsences = result.4
            await refreshClockReminder()
            verificationAllowed = (try? await service.canAccessVerifications(session: session)) ?? false
            if ["titolare", "segreteria", "tecnico"].contains(profile.ruolo.lowercased()) {
                internalThreads = try await service.internalThreads(session: session)
            } else {
                internalThreads = []
            }
            errorMessage = nil
            if let pending = pendingPushAction, profile.firstLogin != true {
                pendingPushAction = nil
                await handlePushAction(pending)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshVehicles() async -> Bool {
        guard !isLoadingVehicles else { return false }
        guard let session else {
            vehicleError = "Sessione non disponibile: accedi nuovamente."
            errorMessage = vehicleError
            return false
        }
        isLoadingVehicles = true
        defer { isLoadingVehicles = false }
        do {
            vehicles = try await service.loadVehicles(session: session)
            vehicleError = nil
            errorMessage = nil
            return true
        } catch {
            vehicleError = error.localizedDescription
            errorMessage = error.localizedDescription
            return false
        }
    }

    func updateCommunication(_ message: EmployeeCommunication, action: EmployeeCommunicationAction) async {
        guard let profile, let session else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await service.setCommunicationState(message, profile: profile, session: session, action: action)
            communications = try await service.loadCommunications(profile: profile, session: session)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createRequest(type: String, title: String, description: String, startDate: String?, endDate: String) async -> Bool {
        guard let profile, let session else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await service.createRequest(employeeID: profile.id, type: type, title: title,
                                            description: description, startDate: startDate,
                                            endDate: endDate.isEmpty ? nil : endDate, session: session)
            requests = try await service.loadRequests(employeeID: profile.id, session: session)
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func takeVehicle(_ vehicle: EmployeeVehicle) async -> Bool {
        guard !isSaving else { return false }
        guard let profile, let session else {
            vehicleError = "Sessione non disponibile: accedi nuovamente."
            return false
        }
        isSaving = true
        vehicleError = nil
        defer { isSaving = false }
        do {
            try await service.takeVehicle(vehicle, employeeID: profile.id, session: session)
            vehicles = try await service.loadVehicles(session: session)
            errorMessage = nil
            return true
        } catch {
            vehicleError = error.localizedDescription
            errorMessage = error.localizedDescription
            return false
        }
    }

    func finishVehicle(_ vehicle: EmployeeVehicle) async -> Bool {
        guard !isSaving else { return false }
        guard let session else {
            vehicleError = "Sessione non disponibile: accedi nuovamente."
            return false
        }
        isSaving = true
        vehicleError = nil
        defer { isSaving = false }
        do {
            try await service.finishVehicle(vehicle, session: session)
            vehicles = try await service.loadVehicles(session: session)
            errorMessage = nil
            return true
        } catch {
            vehicleError = error.localizedDescription
            errorMessage = error.localizedDescription
            return false
        }
    }

    func loadInternalMessages(threadID: String) async {
        guard let session else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            internalMessages = try await service.internalMessages(threadID: threadID, session: session)
            if let last = internalMessages.last { try await service.markInternalThreadRead(threadID: threadID, through: last.publishedAt, session: session) }
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func loadInternalDraft(threadID: String) async -> EmployeeInternalDraft? {
        guard let session else { return nil }
        do { return try await service.internalDraft(threadID: threadID, session: session) }
        catch { errorMessage = error.localizedDescription; return nil }
    }

    func internalAttachmentURL(path: String) async throws -> URL {
        guard let session else { throw EmployeeServiceError.requestFailed("Sessione scaduta.") }
        return try await service.internalAttachmentURL(path: path, session: session)
    }

    func sendInternalMessage(
        threadID: String?,
        messageID: String,
        title: String,
        body: String,
        existingAttachments: [EmployeeInternalAttachment],
        originalAttachments: [EmployeeInternalAttachment],
        uploads: [EmployeeInternalUpload],
        saveAsDraft: Bool
    ) async -> (threadID: String, attachments: [EmployeeInternalAttachment])? {
        guard let session else { return nil }
        guard existingAttachments.count + uploads.count <= 5 else {
            errorMessage = "Puoi allegare al massimo 5 file."
            return nil
        }
        isSaving = true
        defer { isSaving = false }
        var uncommittedUploadPaths: [String] = []
        do {
            let prepared = try await service.prepareInternalMessage(id: messageID, threadID: threadID, title: title, body: body, session: session)
            var attachments = existingAttachments
            if !prepared.published {
                for upload in uploads {
                    let uploaded = try await service.uploadInternalAttachment(
                        upload, threadID: prepared.threadID, messageID: messageID, session: session
                    )
                    attachments.append(uploaded)
                    uncommittedUploadPaths.append(uploaded.path)
                }
                if saveAsDraft {
                    try await service.saveInternalDraft(id: messageID, attachments: attachments, session: session)
                } else {
                    try await service.publishInternalMessage(id: messageID, attachments: attachments, session: session)
                }
                uncommittedUploadPaths = []
            }
            let retainedPaths = Set(attachments.map(\.path))
            let removedPaths = originalAttachments.map(\.path).filter { !retainedPaths.contains($0) }
            var warning: String?
            do {
                try await service.deleteInternalAttachments(paths: removedPaths, session: session)
            } catch {
                warning = "Comunicazione salvata, ma alcuni allegati rimossi non sono stati eliminati: \(error.localizedDescription)"
            }
            do {
                internalThreads = try await service.internalThreads(session: session)
                if !saveAsDraft {
                    internalMessages = try await service.internalMessages(threadID: prepared.threadID, session: session)
                }
            } catch {
                warning = [warning, "Comunicazione salvata, ma non è stato possibile aggiornare l’elenco: \(error.localizedDescription)"]
                    .compactMap { $0 }
                    .joined(separator: "\n")
            }
            errorMessage = warning
            return (prepared.threadID, attachments)
        } catch {
            var message = error.localizedDescription
            if !uncommittedUploadPaths.isEmpty {
                do {
                    try await service.deleteInternalAttachments(paths: uncommittedUploadPaths, session: session)
                } catch {
                    message += "\nNon è stato possibile eliminare gli allegati caricati: \(error.localizedDescription)"
                }
            }
            errorMessage = message
            return nil
        }
    }

    func findKit(code: String) async -> Bool {
        guard let session else { return false }
        isLoading = true
        defer { isLoading = false }
        do {
            guard let result = try await service.findKit(code: code, session: session) else {
                kit = nil
                kitComponents = []
                errorMessage = "Nessun kit trovato con questo codice."
                return false
            }
            kit = result
            kitComponents = try await service.loadKitComponents(kitID: result.id, session: session)
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func confirmKitDelivery() async -> Bool {
        guard let kit, let profile, let session else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await service.confirmKitDelivery(kitID: kit.id, profile: profile, session: session)
            self.kit = nil
            kitComponents = []
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func loadVerificationArchive() async {
        guard let session else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            verificationAllowed = try await service.canAccessVerifications(session: session)
            guard verificationAllowed else {
                verificationArchive = nil
                errorMessage = "Accesso Verifiche non abilitato o revocato. Contatta l’ufficio."
                return
            }
            verificationArchive = try await service.loadVerifications(session: session)
            errorMessage = nil
        } catch {
            verificationAllowed = false
            verificationArchive = nil
            errorMessage = error.localizedDescription
        }
    }

    func saveVerification(_ sheet: EmployeeVerificationSheet) async -> EmployeeVerificationSheet? {
        guard let session else { return nil }
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await service.saveVerification(sheet, session: session)
            verificationArchive = try await service.loadVerifications(session: session)
            errorMessage = nil
            return saved
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func loadAttendanceHistory(month: Date) async {
        guard let profile, let session else { return }
        let request = UUID()
        attendanceHistoryRequest = request
        attendanceHistoryLoading = true
        attendanceHistoryError = nil
        defer {
            if attendanceHistoryRequest == request { attendanceHistoryLoading = false }
        }
        do {
            let entries = try await service.loadAttendance(employeeID: profile.id, month: month, session: session)
            guard attendanceHistoryRequest == request, self.profile?.id == profile.id else { return }
            attendanceHistory = entries.sorted {
                if $0.reportDay != $1.reportDay { return $0.reportDay > $1.reportDay }
                let firstEmpty = ($0.checkIn ?? "").isEmpty
                let secondEmpty = ($1.checkIn ?? "").isEmpty
                if firstEmpty != secondEmpty { return !firstEmpty }
                let firstClosed = !($0.checkOut ?? "").isEmpty
                let secondClosed = !($1.checkOut ?? "").isEmpty
                if firstClosed != secondClosed { return !firstClosed }
                return $0.id < $1.id
            }
        } catch {
            guard attendanceHistoryRequest == request, self.profile?.id == profile.id else { return }
            attendanceHistory = []
            attendanceHistoryError = error.localizedDescription
        }
    }

    func attendanceReport(month: Date) async throws -> (String, [EmployeeAttendance]) {
        guard let profile, let session else {
            throw EmployeeServiceError.requestFailed("Sessione non disponibile.")
        }
        let entries = try await service.loadAttendance(employeeID: profile.id, month: month, session: session)
        guard self.profile?.id == profile.id, self.session?.accessToken == session.accessToken else {
            throw EmployeeServiceError.requestFailed("La sessione è cambiata. Riprova.")
        }
        return (profile.displayName, entries)
    }

    func updateTask(_ task: EmployeeTask, notes: String,
                    startTime: String, endTime: String) async -> Bool {
        guard let session else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await service.updateTask(task, notes: notes,
                                         startTime: startTime, endTime: endTime, session: session)
            tasks = try await service.loadTasks(employeeID: profile?.id ?? "", session: session)
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func signTask(_ task: EmployeeTask, signaturePNG: Data) async -> (Bool, String?) {
        guard let session else { return (false, nil) }
        isSaving = true
        defer { isSaving = false }
        do {
            let reportURL = try await service.signTask(task, signaturePNG: signaturePNG, session: session)
            tasks = try await service.loadTasks(employeeID: profile?.id ?? "", session: session)
            errorMessage = nil
            return (true, reportURL)
        } catch {
            errorMessage = error.localizedDescription
            return (false, nil)
        }
    }

    func performPrimaryShiftAction() async {
        guard let profile, let session, attendanceAvailable, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            if let absence = try await service.loadCurrentCalendarAbsence(employeeID: profile.id, session: session) {
                calendarAbsence = absence
                throw EmployeeServiceError.requestFailed("Timbratura non richiesta durante \(absence.type ?? "l'assenza").")
            }
            switch shiftState {
            case .notStarted, .finished:
                try await service.clockIn(employeeID: profile.id, session: session)
            case .working:
                guard let attendance else { return }
                try await service.clockOut(attendanceID: attendance.id, session: session)
            case .onBreak:
                guard let attendance else { return }
                try await service.endBreak(attendance: attendance, session: session)
            }

            isSaving = false
            await loadHome()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshAttendance() async {
        guard let profile, let session, !isSaving, !isRefreshingAttendance else { return }
        isRefreshingAttendance = true
        defer { isRefreshingAttendance = false }
        do {
            let absence = try await service.loadCurrentCalendarAbsence(employeeID: profile.id, session: session)
            let entries = absence == nil
                ? try await service.loadOpenAttendance(employeeID: profile.id, session: session) : []
            guard self.profile?.id == profile.id else { return }
            calendarAbsence = absence
            openAttendance = entries
            attendance = selectedEmployeeAttendance(entries, selectedID: attendance?.id)
            attendanceAvailable = true
            attendanceError = nil
            if absence != nil { clockReminder = nil }
        } catch {
            attendanceAvailable = false
            attendanceError = error.localizedDescription
        }
    }

    func selectAttendance(_ id: String) {
        guard !isSaving, calendarAbsence == nil else { return }
        attendance = selectedEmployeeAttendance(openAttendance, selectedID: id)
        if clockReminder?.matches(attendance) != true { clockReminder = nil }
    }

    func startBreak() async {
        guard let profile, let attendance, let session, attendanceAvailable, !isSaving,
              shiftState == .working, (attendance.breakStart ?? "").isEmpty else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            if let absence = try await service.loadCurrentCalendarAbsence(employeeID: profile.id, session: session) {
                calendarAbsence = absence
                throw EmployeeServiceError.requestFailed("Pausa non richiesta durante \(absence.type ?? "l'assenza").")
            }
            try await service.startBreak(attendanceID: attendance.id, session: session)
            isSaving = false
            await loadHome()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() async {
        if let token = UserDefaults.standard.string(forKey: pushTokenKey), let session {
            do {
                try await service.unregisterPushToken(token, session: session)
                UserDefaults.standard.removeObject(forKey: pushTokenKey)
            } catch {
                pushRegistrationMessage = "Impossibile revocare le notifiche: \(error.localizedDescription)"
                return
            }
        }
        await service.signOut(session: session)
        resetTaskWork()
        profile = nil
        attendance = nil
        openAttendance = []
        calendarAbsence = nil
        calendarAbsences = []
        attendanceAvailable = false
        attendanceError = nil
        clockReminder = nil
        pushDestination = nil
        pendingPushAction = nil
        attendanceHistory = []
        attendanceHistoryRequest = UUID()
        attendanceHistoryLoading = false
        attendanceHistoryError = nil
        attendanceChangesUnread = []
        attendanceEventsUnread = []
        attendanceChangesUnreadRequest = UUID()
        attendanceChangesRefreshAgain = false
        loadingAttendanceChangesUnread = false
        attendanceChangesHistory = []
        legacyAttendanceHistory = []
        attendanceHistoryEvents = [:]
        attendanceChangesHistoryRequest = UUID()
        attendanceChangesLoading = false
        attendanceChangesSaveRequest = UUID()
        attendanceChangesSaving = false
        attendanceChangesError = nil
        attendanceChangesHistoryError = nil
        tasks = []
        communications = []
        requests = []
        vehicles = []
        vehicleError = nil
        internalThreads = []
        internalMessages = []
        kit = nil
        kitComponents = []
        verificationAllowed = false
        verificationArchive = nil
        pushAuthorizationGranted = false
        pushNotificationsEnabled = false
        pushPermissionDenied = false
        pushRegistrationMessage = nil
        session = nil
        errorMessage = nil
    }

    func uploadProfilePhoto(_ data: Data) async -> Bool {
        guard let profile, let session else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            let url = try await service.uploadProfilePhoto(data, profile: profile, session: session)
            self.profile = profile.updatingPhoto(url)
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
