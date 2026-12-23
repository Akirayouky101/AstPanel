import Combine
import SwiftUI

@MainActor
final class TaskStore: ObservableObject {
    @Published private(set) var tasks: [AdminTask] = []
    @Published private(set) var isLoading = false
    @Published private(set) var updatingTaskIDs: Set<UUID> = []
    @Published private(set) var errorMessage: String?

    private let service: SupabaseService

    init(service: SupabaseService) {
        self.service = service
    }

    @discardableResult
    func refresh() async -> Bool {
        guard !isLoading else { return false }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            tasks = try await service.loadTasks()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func updateStatus(_ task: AdminTask, to status: String) async -> Bool {
        updatingTaskIDs.insert(task.id)
        errorMessage = nil
        defer { updatingTaskIDs.remove(task.id) }

        do {
            try await service.updateTaskStatus(task, to: status)
            return await refresh()
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func updateVisibility(_ task: AdminTask, isVisible: Bool) async -> Bool {
        errorMessage = nil
        do {
            try await service.updateTaskVisibility(task, isVisible: isVisible)
            return await refresh()
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func saveTask(id: UUID, values: [String: Any], assignedUserIDs: [UUID]) async throws {
        errorMessage = nil
        try await service.saveTask(id: id, values: values, assignedUserIDs: assignedUserIDs)
        await refresh()
    }

    func loadTaskWorkSummary(taskID: UUID) async throws -> TaskWorkSummary {
        try await service.loadTaskWorkSummary(taskID: taskID)
    }

    func createTask(id: UUID, values: [String: Any], assignedUserIDs: [UUID]) async throws {
        errorMessage = nil
        try await service.createAppleTaskAtomically(id: id, values: values, assignedUserIDs: assignedUserIDs)
        await refresh()
    }

    func root(for task: AdminTask) -> AdminTask? {
        var current = task
        var visited: Set<UUID> = []
        while let parent = current.parentTaskId {
            guard visited.insert(current.id).inserted,
                  let next = tasks.first(where: { $0.id == parent }) else { return nil }
            current = next
        }
        return current
    }

    func previousIntervention(for root: AdminTask, on date: Date) -> AdminTask {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        return tasks.filter {
            $0.id != root.id && self.root(for: $0)?.id == root.id &&
            ($0.dataInizio ?? $0.scadenza ?? "") <= day &&
            !($0.dataInizio ?? $0.scadenza ?? "").isEmpty
        }.max {
            ($0.dataInizio ?? $0.scadenza ?? "") < ($1.dataInizio ?? $1.scadenza ?? "")
        } ?? root
    }

    func loadReturnUsers() async throws -> [AdminUser] {
        try await service.loadUsers().filter {
            ["dipendente", "tecnico", "titolare", "segreteria", "esterno"].contains($0.ruolo.lowercased())
        }
    }

    func createReturn(id: UUID, values: [String: Any]) async throws {
        try await service.createTaskAtomically(id: id, values: values)
        await refresh()
    }

    @discardableResult
    func deleteTask(_ task: AdminTask) async -> Bool {
        errorMessage = nil
        do {
            try await service.deleteTask(id: task.id)
            await refresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func clearError() {
        errorMessage = nil
    }
}

private enum TaskStatusFilter: String, CaseIterable, Identifiable {
    case all = "Tutte"
    case toDo = "Da fare"
    case inProgress = "In corso"
    case review = "In revisione"
    case completed = "Completate"
    case cancelled = "Annullate"

    var id: String { rawValue }

    var taskStatus: String? {
        switch self {
        case .all: nil
        case .toDo: "da_fare"
        case .inProgress: "in_corso"
        case .review: "revisione"
        case .completed: "completato"
        case .cancelled: "annullato"
        }
    }
}

private enum TaskManagementSheet: Identifiable {
    case detail(AdminTask)
    case editor(AdminTask?)

    var id: String {
        switch self {
        case .detail(let task): "detail-\(task.id.uuidString)"
        case .editor(let task): "editor-\(task?.id.uuidString ?? "new")"
        }
    }
}

enum AdminTaskStatus: String, CaseIterable, Identifiable {
    case toDo = "da_fare"
    case inProgress = "in_corso"
    case review = "revisione"
    case completed = "completato"
    case cancelled = "annullato"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toDo: "Da fare"
        case .inProgress: "In corso"
        case .review: "In revisione"
        case .completed: "Completata"
        case .cancelled: "Annullata"
        }
    }
}

struct TaskManagementView: View {
    @StateObject private var store: TaskStore
    private let service: SupabaseService
    @State private var searchText = ""
    @State private var selectedFilter: TaskStatusFilter = .all
    @State private var presentedSheet: TaskManagementSheet?
    init(service: SupabaseService) {
        self.service = service
        _store = StateObject(wrappedValue: TaskStore(service: service))
    }

    private var filteredTasks: [AdminTask] {
        store.tasks.filter { task in
            let matchesStatus = selectedFilter.taskStatus.map { task.status == $0 } ?? true
            guard matchesStatus else { return false }
            guard !searchText.isEmpty else { return true }
            return task.title.localizedCaseInsensitiveContains(searchText)
                || (task.clientName ?? "").localizedCaseInsensitiveContains(searchText)
                || task.assigneeNames.joined(separator: " ").localizedCaseInsensitiveContains(searchText)
                || (task.assignedTeam?.nome ?? "").localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ASTPill(title: "\(filteredTasks.count) lavorazioni", symbol: "wrench.and.screwdriver")
                Spacer()
                Menu {
                    ForEach(TaskStatusFilter.allCases) { filter in
                        Button {
                            selectedFilter = filter
                        } label: {
                            if selectedFilter == filter {
                                Label(filter.rawValue, systemImage: "checkmark")
                            } else {
                                Text(filter.rawValue)
                            }
                        }
                    }
                } label: {
                    Label(selectedFilter.rawValue, systemImage: "line.3.horizontal.decrease.circle")
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 12)

            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Cerca lavorazione, cliente o assegnatario", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Cancella ricerca")
                }
            }
            .padding(12)
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(ASTTheme.border, lineWidth: 1)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            if let error = store.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            if store.isLoading && store.tasks.isEmpty {
                ProgressView("Caricamento lavorazioni…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.tasks.isEmpty && store.errorMessage != nil {
                ContentUnavailableView {
                    Label("Impossibile caricare le lavorazioni", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(store.errorMessage ?? "")
                } actions: {
                    Button("Riprova") {
                        Task { await store.refresh() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredTasks.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "Nessuna lavorazione" : "Nessun risultato",
                    systemImage: searchText.isEmpty ? "tray" : "magnifyingglass",
                    description: Text(searchText.isEmpty ? "Non ci sono lavorazioni con questo stato." : "Prova a modificare la ricerca o il filtro.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredTasks) { task in
                    Button {
                        presentedSheet = .detail(task)
                    } label: {
                        TaskRowView(task: task)
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .refreshable {
                    await store.refresh()
                }
            }
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Lavorazioni")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Label("Aggiorna", systemImage: "arrow.clockwise")
                }
                .disabled(store.isLoading)
            }
        }
        .sheet(item: $presentedSheet) { route in
            switch route {
            case .detail(let task):
                TaskDetailView(task: task, store: store) {
                    presentedSheet = .editor(task)
                }
            case .editor(let task):
                TaskDetailView.TaskEditorView(task: task, service: service) { requestID, values, assignedUserIDs in
                    if let task {
                        try await store.saveTask(id: task.id, values: values, assignedUserIDs: assignedUserIDs)
                    } else {
                        try await store.createTask(id: requestID, values: values, assignedUserIDs: assignedUserIDs)
                    }
                }
            }
        }
        .task {
            await store.refresh()
        }
    }
}

private struct TaskRowView: View {
    let task: AdminTask

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(task.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if let client = task.clientName {
                        Label(client, systemImage: "building.2")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                StatusBadge(status: task.status)
            }

            HStack(spacing: 14) {
                Label(assigneeSummary, systemImage: task.assignedTeam != nil ? "person.3" : "person")
                Label(task.priority.capitalized, systemImage: "flag")
                if let dueDate = task.scadenza {
                    Label(dueDate.formattedItalianDate, systemImage: "calendar")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .astCard(padding: 16)
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }

    private var assigneeSummary: String {
        let names = task.assigneeNames
        return names.isEmpty ? "Non assegnata" : names.joined(separator: ", ")
    }
}

struct TaskDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: TaskStore
    @State private var displayedStatus: String
    @State private var displayedProgress: Int
    @State private var displayedVisibility: Bool
    @State private var isDeleteConfirmationPresented = false
    @State private var isUpdatingVisibility = false
    @State private var isReturnPresented = false
    @State private var isWorkSummaryPresented = false
    @State private var isReadOnlySummaryPresented = false

    let task: AdminTask
    let onEdit: () -> Void

    init(task: AdminTask, store: TaskStore, onEdit: @escaping () -> Void = {}) {
        self.task = task
        self.store = store
        self.onEdit = onEdit
        _displayedStatus = State(initialValue: task.status)
        _displayedProgress = State(initialValue: task.progresso ?? 0)
        _displayedVisibility = State(initialValue: task.visibile ?? true)
    }

    struct TaskEditorView: View {
        @Environment(\.dismiss) private var dismiss
        let task: AdminTask?
        let service: SupabaseService
        let onSave: (UUID, [String: Any], [UUID]) async throws -> Void

        private struct CreateAttempt {
            let id: UUID
            let values: [String: Any]
            let assignedUserIDs: [UUID]
        }

        @State private var title: String
        @State private var description: String
        @State private var address: String
        @State private var category: String
        @State private var estimatedHours: Double
        @State private var estimatedCost: Double
        @State private var priority: String
        @State private var status: String
        @State private var progress: Int
        @State private var progressNote: String
        @State private var startDate: Date
        @State private var dueDate: Date
        @State private var startTime: String
        @State private var endTime: String
        @State private var selectedClientID: UUID?
        @State private var selectedUserIDs: Set<UUID>
        @State private var selectedTeamID: UUID?
        @State private var clients: [AdminClient] = []
        @State private var users: [AdminUser] = []
        @State private var teams: [AdminTeam] = []
        @State private var isLoadingOptions = false
        @State private var isSaving = false
        @State private var createAttempt: CreateAttempt?
        @State private var confirmAbandon = false
        @State private var errorMessage: String?
        @State private var isWorkSummaryPresented = false

        init(task: AdminTask?, service: SupabaseService, initialDate: Date = Date(), onSave: @escaping (UUID, [String: Any], [UUID]) async throws -> Void) {
            self.task = task
            self.service = service
            self.onSave = onSave
            _title = State(initialValue: task?.titolo ?? "")
            _description = State(initialValue: task?.descrizione ?? "")
            _address = State(initialValue: task?.indirizzoLavoro ?? "")
            _category = State(initialValue: task?.categoria ?? "")
            _estimatedHours = State(initialValue: task?.oreStimate ?? 0)
            _estimatedCost = State(initialValue: task?.costoStimato ?? 0)
            _priority = State(initialValue: task?.priority ?? "media")
            _status = State(initialValue: task?.status ?? "da_fare")
            _progress = State(initialValue: task?.progresso ?? 0)
            _progressNote = State(initialValue: task?.noteProgresso ?? "")
            _startDate = State(initialValue: Self.date(from: task?.dataInizio) ?? initialDate)
            _dueDate = State(initialValue: Self.date(from: task?.scadenza) ?? initialDate)
            _startTime = State(initialValue: task?.oraInizio ?? "")
            _endTime = State(initialValue: task?.oraFine ?? "")
            _selectedClientID = State(initialValue: task?.client?.id)
            let assignedUsers = Set((task?.taskAssignments ?? []).compactMap(\.userId))
            _selectedUserIDs = State(initialValue: assignedUsers.isEmpty ? Set(task?.assignedUser?.id.map { [$0] } ?? []) : assignedUsers)
            _selectedTeamID = State(initialValue: task?.assignedTeam?.id)
        }

        var body: some View {
            NavigationStack {
                VStack(spacing: 0) {
                    HStack {
                        Label(task == nil ? "Nuova Lavorazione" : "Modifica Lavorazione", systemImage: "pencil")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button {
                            closeEditor()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(isSaving)
                        .accessibilityLabel("Chiudi")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 17)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.22, green: 0.37, blue: 0.90), ASTTheme.purple, Color(red: 0.31, green: 0.35, blue: 0.86)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )

                    ScrollView {
                        VStack(spacing: 12) {
                            Group {
                            editorCard("Titolo lavorazione", symbol: "doc.text", tint: Color(red: 0.24, green: 0.40, blue: 0.91), background: Color(red: 0.91, green: 0.94, blue: 1)) {
                                TextField("Inserisci il titolo", text: $title)
                                    .font(.subheadline.weight(.semibold))
                                    .textFieldStyle(.plain)
                                    .padding(11)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(red: 0.66, green: 0.75, blue: 0.98), lineWidth: 1.5))
                            }

                            editorCard("Cliente / progetto", symbol: "building.2", tint: Color(red: 0.08, green: 0.52, blue: 0.34), background: Color(red: 0.90, green: 0.98, blue: 0.93)) {
                                Picker(selection: $selectedClientID) {
                                    Text("Nessun cliente").tag(UUID?.none)
                                    ForEach(clients) { client in
                                        Text(client.ragioneSociale).tag(Optional(client.id))
                                    }
                                } label: {
                                    Label(selectedClientName, systemImage: "chevron.down")
                                        .font(.subheadline)
                                        .foregroundStyle(Color(red: 0.13, green: 0.35, blue: 0.25))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(11)
                                        .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                }
                                .pickerStyle(.menu)
                                .disabled(isLoadingOptions)
                            }

                            editorCard("Date", symbol: "calendar", tint: Color(red: 0.82, green: 0.35, blue: 0.05), background: Color(red: 1, green: 0.95, blue: 0.88)) {
                                HStack(alignment: .top, spacing: 10) {
                                    DatePicker("Dal (inizio)", selection: $startDate, displayedComponents: .date)
                                        .datePickerStyle(.compact)
                                    DatePicker("Al (scadenza)", selection: $dueDate, displayedComponents: .date)
                                        .datePickerStyle(.compact)
                                }
                                .font(.caption.weight(.medium))
                                if dueDate < startDate {
                                    Label("La scadenza non può precedere la data d’inizio.", systemImage: "exclamationmark.triangle")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }

                            editorCard("Assegnazione *", symbol: "person.2.fill", tint: Color(red: 0.45, green: 0.25, blue: 0.73), background: Color(red: 0.96, green: 0.93, blue: 1)) {
                                VStack(spacing: 9) {
                                    assignmentPicker
                                    if isLoadingOptions {
                                        ProgressView("Caricamento assegnatari…")
                                            .font(.caption)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    } else if users.isEmpty && teams.isEmpty {
                                        Text("Non sono disponibili dipendenti o squadre.")
                                            .font(.caption)
                                            .foregroundStyle(ASTTheme.muted)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }

                            DisclosureGroup("Altri dettagli") {
                            VStack(spacing: 12) {
                            editorCard("Priorità", symbol: "exclamationmark.circle", tint: Color(red: 0.79, green: 0.16, blue: 0.35), background: Color(red: 1, green: 0.93, blue: 0.95)) {
                                HStack(spacing: 8) {
                                    priorityButton("Bassa", value: "bassa", color: Color(red: 0.13, green: 0.65, blue: 0.33))
                                    priorityButton("Media", value: "media", color: Color(red: 0.82, green: 0.60, blue: 0.02))
                                    priorityButton("Alta", value: "alta", color: Color(red: 0.88, green: 0.24, blue: 0.20))
                                }
                            }

                            editorCard("Stato", symbol: "activity", tint: Color(red: 0.36, green: 0.30, blue: 0.83), background: Color(red: 0.94, green: 0.93, blue: 1)) {
                                HStack(spacing: 8) {
                                    ForEach(AdminTaskStatus.allCases.filter { $0.rawValue != "annullato" }) { value in
                                        Button {
                                            status = value.rawValue
                                            if status == "completato" { progress = 100 }
                                            if status == "da_fare" { progress = 0 }
                                        } label: {
                                            Text(value.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(status == value.rawValue ? .white : Color(red: 0.36, green: 0.30, blue: 0.83))
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 9)
                                                .frame(maxWidth: .infinity)
                                                .background(status == value.rawValue ? Color(red: 0.36, green: 0.30, blue: 0.83) : .white, in: RoundedRectangle(cornerRadius: 10))
                                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(red: 0.76, green: 0.73, blue: 0.95), lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            editorCard("Orari pianificati intervento", symbol: "clock", tint: Color(red: 0.18, green: 0.49, blue: 0.76), background: Color(red: 0.91, green: 0.96, blue: 1)) {
                                VStack(spacing: 8) {
                                    HStack(spacing: 10) {
                                        TextField("Ora inizio (HH:mm)", text: $startTime)
                                            .keyboardType(.numbersAndPunctuation)
                                            .textFieldStyle(.roundedBorder)
                                        TextField("Ora fine (HH:mm)", text: $endTime)
                                            .keyboardType(.numbersAndPunctuation)
                                            .textFieldStyle(.roundedBorder)
                                    }
                                    if (!startTime.isEmpty && !Self.isValidTime(startTime))
                                        || (!endTime.isEmpty && !Self.isValidTime(endTime)) {
                                        Label("Inserisci l’orario nel formato 24 ore HH:mm.", systemImage: "exclamationmark.triangle")
                                            .font(.caption)
                                            .foregroundStyle(.red)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }

                            editorCard("Descrizione", symbol: "text.alignleft", tint: Color(red: 0.37, green: 0.40, blue: 0.45), background: Color(red: 0.96, green: 0.97, blue: 0.98)) {
                                TextField("Descrizione della lavorazione", text: $description, axis: .vertical)
                                    .lineLimit(3...7)
                                    .textFieldStyle(.plain)
                                    .padding(11)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(red: 0.82, green: 0.84, blue: 0.87), lineWidth: 1.5))
                            }

                            editorCard("Dettagli e avanzamento", symbol: "chart.bar", tint: Color(red: 0.12, green: 0.48, blue: 0.48), background: Color(red: 0.90, green: 0.97, blue: 0.96)) {
                                VStack(spacing: 10) {
                                    TextField("Indirizzo intervento", text: $address)
                                        .textFieldStyle(.roundedBorder)
                                    TextField("Categoria", text: $category)
                                        .textFieldStyle(.roundedBorder)
                                    HStack(spacing: 10) {
                                        TextField("Ore stimate", value: $estimatedHours, format: .number.precision(.fractionLength(0...2)))
                                            .keyboardType(.decimalPad)
                                            .textFieldStyle(.roundedBorder)
                                        TextField("Costo stimato", value: $estimatedCost, format: .number.precision(.fractionLength(0...2)))
                                            .keyboardType(.decimalPad)
                                            .textFieldStyle(.roundedBorder)
                                    }
                                    HStack {
                                        Text("Completamento")
                                        Spacer()
                                        Text("\(progress)%").fontWeight(.bold)
                                    }
                                    .font(.caption)
                                    Slider(value: Binding(get: { Double(progress) }, set: { progress = Int($0) }), in: 0...100, step: 5)
                                        .tint(ASTTheme.teal)
                                    TextField("Note di avanzamento", text: $progressNote, axis: .vertical)
                                        .lineLimit(2...4)
                                        .textFieldStyle(.roundedBorder)
                                }
                            }
                            }
                            }
                            }
                            .disabled(isSaving || createAttempt != nil)

                            if let errorMessage {
                                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.red)
                                    .padding(13)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: 720, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                    .background(Color(red: 0.97, green: 0.97, blue: 0.98))

                    HStack {
                        Button {
                            closeEditor()
                        } label: {
                            Label("Annulla", systemImage: "arrow.left")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color(red: 0.40, green: 0.43, blue: 0.49))
                                .padding(.vertical, 11)
                                .padding(.horizontal, 14)
                        }
                        .disabled(isSaving)
                        Spacer()
                        Button {
                            if let task, TaskWorkSummary.needsSummary(
                                taskExists: true, previousProgress: task.progresso ?? 0, previousStatus: task.status,
                                newProgress: progress, newStatus: status
                            ) {
                                isWorkSummaryPresented = true
                            } else {
                                Task { await save() }
                            }
                        } label: {
                            if isSaving {
                                ProgressView().tint(.white)
                            } else {
                                Label(createAttempt != nil ? "Riprova salvataggio" : (task == nil ? "Crea lavorazione" : "Salva modifiche"), systemImage: "checkmark.circle")
                            }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(
                            LinearGradient(colors: [Color(red: 0.22, green: 0.37, blue: 0.90), ASTTheme.purple, Color(red: 0.31, green: 0.35, blue: 0.86)], startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: 13)
                        )
                        .disabled((!canSave && createAttempt == nil) || isSaving || isLoadingOptions)
                        .opacity((!canSave && createAttempt == nil) || isSaving || isLoadingOptions ? 0.55 : 1)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.white)
                    .overlay(alignment: .top) { Color(red: 0.91, green: 0.92, blue: 0.94).frame(height: 1) }
                }
                .toolbar(.hidden, for: .navigationBar)
                .task { await loadOptions() }
                .sheet(isPresented: $isWorkSummaryPresented) {
                    if let task {
                        TaskWorkSummaryView(taskID: task.id, load: { try await service.loadTaskWorkSummary(taskID: $0) }) {
                            Task { await save() }
                        }
                    }
                }
                .alert("Uscire senza conferma?", isPresented: $confirmAbandon) {
                    Button("Resta", role: .cancel) {}
                    Button("Esci", role: .destructive) { dismiss() }
                } message: {
                    Text("L'esito può essere incerto. Prima di creare un'altra lavorazione controlla il calendario: uscendo non sarà possibile ripetere questo stesso tentativo.")
                }
            }
            .interactiveDismissDisabled(isSaving || createAttempt != nil)
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(18)
        }

        @ViewBuilder
        private func editorCard<Content: View>(
            _ title: String,
            symbol: String,
            tint: Color,
            background: Color,
            @ViewBuilder content: () -> Content
        ) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: symbol)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tint)
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [background, background.opacity(0.68)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 13)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13).stroke(tint.opacity(0.22), lineWidth: 1.5)
            }
        }

        private var assignmentPicker: some View {
            VStack(spacing: 8) {
                if users.isEmpty {
                    Text("Non sono disponibili dipendenti.")
                        .font(.caption)
                        .foregroundStyle(ASTTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(users) { user in
                                Button {
                                    if selectedUserIDs.contains(user.id) {
                                        selectedUserIDs.remove(user.id)
                                    } else {
                                        selectedUserIDs.insert(user.id)
                                        selectedTeamID = nil
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: selectedUserIDs.contains(user.id) ? "checkmark.square.fill" : "square")
                                            .font(.system(size: 18))
                                            .foregroundStyle(selectedUserIDs.contains(user.id) ? Color(red: 0.48, green: 0.27, blue: 0.76) : ASTTheme.muted)
                                        Text(user.displayName)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(ASTTheme.ink)
                                        Spacer()
                                        Text(user.ruolo.capitalized)
                                            .font(.caption2)
                                            .foregroundStyle(ASTTheme.muted)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if user.id != users.last?.id {
                                    Divider().padding(.leading, 38)
                                }
                            }
                        }
                    }
                    .frame(height: min(CGFloat(users.count) * 43, 190))
                    .background(.white, in: RoundedRectangle(cornerRadius: 9))
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                }

                if !selectedUserIDs.isEmpty {
                    Text("Dipendenti selezionati: \(selectedUserIDs.count)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.38, green: 0.22, blue: 0.62))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Picker(selection: $selectedTeamID) {
                    Text("Seleziona squadra").tag(UUID?.none)
                    ForEach(teams) { team in
                        Text(team.nome).tag(Optional(team.id))
                    }
                } label: {
                    Label(selectedTeamID.flatMap { id in teams.first { $0.id == id }?.nome } ?? "Seleziona squadra", systemImage: "person.3")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(11)
                        .background(.white, in: RoundedRectangle(cornerRadius: 9))
                }
                .pickerStyle(.menu)
                .disabled(isLoadingOptions)
                .onChange(of: selectedTeamID) { _, value in
                    if value != nil { selectedUserIDs = [] }
                }

                if selectedUserIDs.isEmpty && selectedTeamID == nil {
                    Text("Scegli un dipendente o una squadra.")
                        .font(.caption)
                        .foregroundStyle(ASTTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.subheadline)
            .foregroundStyle(ASTTheme.ink)
        }

        private func priorityButton(_ title: String, value: String, color: Color) -> some View {
            Button {
                priority = value
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(priority == value ? color : ASTTheme.ink.opacity(0.72))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(priority == value ? color.opacity(0.12) : .white, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(priority == value ? color.opacity(0.55) : color.opacity(0.25), lineWidth: 1.5))
            }
            .buttonStyle(.plain)
        }

        private var selectedClientName: String {
            selectedClientID.flatMap { id in clients.first { $0.id == id }?.ragioneSociale } ?? "Nessun cliente"
        }

        private var canSave: Bool {
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && dueDate >= startDate
                && estimatedHours.isFinite
                && estimatedCost.isFinite
                && (startTime.isEmpty || Self.isValidTime(startTime))
                && (endTime.isEmpty || Self.isValidTime(endTime))
                && (!selectedUserIDs.isEmpty || selectedTeamID != nil)
        }

        private func loadOptions() async {
            isLoadingOptions = true
            defer { isLoadingOptions = false }
            do {
                async let loadedClients = service.loadClients()
                async let loadedUsers = service.loadUsers()
                async let loadedTeams = service.loadTeams()
                (clients, users, teams) = try await (loadedClients, loadedUsers, loadedTeams)
            } catch {
                errorMessage = error.localizedDescription
            }
        }

        private func save() async {
            guard !isSaving, canSave || createAttempt != nil else { return }
            isSaving = true
            defer { isSaving = false }
            errorMessage = nil
            let values: [String: Any] = [
                "titolo": title.trimmingCharacters(in: .whitespacesAndNewlines),
                "descrizione": Self.nullableValue(description),
                "indirizzo_lavoro": Self.nullableValue(address),
                "categoria": Self.nullableValue(category),
                "ore_stimate": max(0, estimatedHours),
                "costo_stimato": max(0, estimatedCost),
                "priorita": priority,
                "stato": status,
                "wizard_completed": true,
                "progresso": progress,
                "note_progresso": Self.nullableValue(progressNote),
                "data_inizio": Self.isoDate(startDate),
                "scadenza": Self.isoDate(dueDate),
                "ora_inizio": Self.nullableValue(startTime),
                "ora_fine": Self.nullableValue(endTime),
                "client_id": selectedClientID?.uuidString as Any? ?? NSNull(),
                "assigned_user_id": users.first(where: { selectedUserIDs.contains($0.id) })?.id.uuidString as Any? ?? NSNull(),
                "assigned_team_id": selectedTeamID?.uuidString as Any? ?? NSNull()
            ]
            do {
                let orderedUserIDs = users.map(\.id).filter(selectedUserIDs.contains)
                if task == nil {
                    let attempt = createAttempt ?? CreateAttempt(id: UUID(), values: values, assignedUserIDs: orderedUserIDs)
                    createAttempt = attempt
                    try await onSave(attempt.id, attempt.values, attempt.assignedUserIDs)
                } else {
                    try await onSave(UUID(), values, orderedUserIDs)
                }
                dismiss()
            } catch {
                if task == nil {
                    errorMessage = "\(error.localizedDescription) Riprova senza modificare i dati: verrà usato lo stesso tentativo. Se esci o chiudi l'app, controlla il calendario prima di crearne un'altra."
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }

        private func closeEditor() {
            if createAttempt != nil {
                confirmAbandon = true
            } else {
                dismiss()
            }
        }

        private static func date(from value: String?) -> Date? {
            guard let value else { return nil }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: String(value.prefix(10)))
        }

        private static func isoDate(_ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone.current
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: date)
        }

        private static func isValidTime(_ value: String) -> Bool {
            let parts = value.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 && (0...23).contains(parts[0]) && (0...59).contains(parts[1])
        }

        private static func nullableValue(_ string: String) -> Any {
            let value = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? NSNull() : value
        }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            StatusBadge(status: displayedStatus)
                            Spacer()
                            Text(task.priority.capitalized)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .labelStyle(.titleAndIcon)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                        }
                        Text(task.title)
                            .font(.largeTitle.bold())
                        if let client = task.clientName {
                            Label(client, systemImage: "building.2")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let root = store.root(for: task) {
                        if taskIsOpenForReturn(root) {
                            Button("Programma rientro") { isReturnPresented = true }
                                .buttonStyle(.borderedProminent)
                        }
                    } else {
                        Label("Lavorazione principale non disponibile: impossibile programmare il rientro.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }

                    if let error = store.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .font(.callout)
                    }

                    VStack(alignment: .leading, spacing: 9) {
                        Text("Cambia stato")
                            .font(.caption.weight(.bold))
                            .tracking(0.6)
                            .foregroundStyle(Color(red: 0.52, green: 0.55, blue: 0.60))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(AdminTaskStatus.allCases) { status in
                                    Button {
                                        changeStatus(to: status.rawValue)
                                    } label: {
                                        Text(status.title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(displayedStatus == status.rawValue ? .white : statusTint(status.rawValue))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                displayedStatus == status.rawValue ? statusTint(status.rawValue) : statusTint(status.rawValue).opacity(0.10),
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(store.updatingTaskIDs.contains(task.id))
                                }
                            }
                        }
                    }

                    detailCard("Pianificazione") {
                        VStack(alignment: .leading, spacing: 12) {
                            detailLine("Inizio", value: task.dataInizio?.formattedItalianDate ?? "Non specificato", symbol: "calendar")
                            detailLine("Scadenza", value: task.scadenza?.formattedItalianDate ?? "Non specificata", symbol: "calendar.badge.clock")
                            if let startTime = task.oraInizio, !startTime.isEmpty {
                                detailLine("Orario", value: [startTime, task.oraFine].compactMap { $0 }.joined(separator: " – "), symbol: "clock")
                            }
                            detailLine("Avanzamento", value: "\(task.progresso ?? 0)%", symbol: "chart.bar")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    detailCard("Assegnazione") {
                        VStack(alignment: .leading, spacing: 12) {
                            detailLine("Responsabili", value: task.assigneeNames.isEmpty ? "Non assegnata" : task.assigneeNames.joined(separator: ", "), symbol: "person.2")
                            if let team = task.assignedTeam?.nome {
                                detailLine("Squadra", value: team, symbol: "person.3")
                            }
                            if let address = task.indirizzoLavoro, !address.isEmpty {
                                detailLine("Indirizzo", value: address, symbol: "mappin.and.ellipse")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if let root = store.root(for: task) {
                        Button("Mostra ore degli interventi") { isReadOnlySummaryPresented = true }
                        let interventions = store.tasks.filter { $0.parentTaskId == root.id }
                            .sorted { ($0.dataInizio ?? $0.scadenza ?? "9999") < ($1.dataInizio ?? $1.scadenza ?? "9999") }
                        if !interventions.isEmpty {
                            detailCard("Storico interventi") {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(interventions) { intervention in
                                        let label = intervention.visitKind == "return" ? "Rientro" : intervention.visitKind == "maintenance" ? "Manutenzione" : "Intervento storico"
                                        Text("\(label) · \(intervention.title)").font(.subheadline.weight(.semibold))
                                        Text("\((intervention.dataInizio ?? intervention.scadenza)?.formattedItalianDate ?? "Senza data") · \(intervention.assigneeNames.isEmpty ? "Nessun assegnatario" : intervention.assigneeNames.joined(separator: ", "))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }

                    detailCard("Visibilità dipendenti") {
                        Button {
                            Task {
                                isUpdatingVisibility = true
                                let updated = await store.updateVisibility(task, isVisible: !displayedVisibility)
                                if updated { displayedVisibility.toggle() }
                                isUpdatingVisibility = false
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: displayedVisibility ? "eye" : "lock.fill")
                                Text(displayedVisibility ? "Visibile ai dipendenti" : "Standby · nascosta ai dipendenti")
                                Spacer()
                                if isUpdatingVisibility {
                                    ProgressView()
                                } else {
                                    Image(systemName: "arrow.left.arrow.right")
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(displayedVisibility ? Color(red: 0.12, green: 0.52, blue: 0.34) : Color(red: 0.37, green: 0.40, blue: 0.45))
                            .padding(12)
                            .background(displayedVisibility ? Color.green.opacity(0.09) : Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                        }
                        .buttonStyle(.plain)
                        .disabled(isUpdatingVisibility)
                    }

                    if let description = task.descrizione, !description.isEmpty {
                        detailCard("Descrizione") {
                            Text(description)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }

                    if let notes = task.noteProgresso, !notes.isEmpty {
                        detailCard("Note di avanzamento") {
                            Text(notes)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(ASTTheme.canvas)
            .navigationTitle("Dettaglio lavorazione")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            onEdit()
                        } label: {
                            Label("Modifica lavorazione", systemImage: "pencil")
                        }
                        Divider()
                        Button(role: .destructive) {
                            isDeleteConfirmationPresented = true
                        } label: {
                            Label("Elimina lavorazione", systemImage: "trash")
                        }
                        Divider()
                        ForEach(AdminTaskStatus.allCases) { status in
                            Button {
                                changeStatus(to: status.rawValue)
                            } label: {
                                if displayedStatus == status.rawValue {
                                    Label(status.title, systemImage: "checkmark")
                                } else {
                                    Text(status.title)
                                }
                            }
                            .disabled(store.updatingTaskIDs.contains(task.id))
                        }
                    } label: {
                        if store.updatingTaskIDs.contains(task.id) {
                            ProgressView()
                        } else {
                            Label("Cambia stato", systemImage: "arrow.trianglehead.2.clockwise")
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 10) {
                    Button(role: .destructive) {
                        isDeleteConfirmationPresented = true
                    } label: {
                        Label("Elimina", systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                    }
                    Button {
                        onEdit()
                    } label: {
                        Label("Modifica", systemImage: "pencil")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                LinearGradient(colors: [ASTTheme.blue, ASTTheme.purple], startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 11)
                            )
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.regularMaterial)
                .overlay(alignment: .top) { ASTTheme.border.frame(height: 1) }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(22)
        .sheet(isPresented: $isReturnPresented) {
            if let root = store.root(for: task) {
                TaskReturnForm(root: root, previous: task.id == root.id ? store.previousIntervention(for: root, on: Date()) : task,
                               initialDate: Date(), store: store)
            }
        }
        .sheet(isPresented: $isWorkSummaryPresented) {
            TaskWorkSummaryView(taskID: task.id, load: { try await store.loadTaskWorkSummary(taskID: $0) }) {
                Task { await applyStatus("completato") }
            }
            .sheet(isPresented: $isReadOnlySummaryPresented) {
                TaskWorkSummaryView(taskID: task.id, load: { try await store.loadTaskWorkSummary(taskID: $0) }) { }
            }
        }
        .confirmationDialog(
            "Eliminare la lavorazione?",
            isPresented: $isDeleteConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Elimina", role: .destructive) {
                Task {
                    if await store.deleteTask(task) {
                        dismiss()
                    }
                }
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("L’azione non può essere annullata.")
        }
    }

    private func changeStatus(to status: String) {
        if TaskWorkSummary.needsSummary(taskExists: true, previousProgress: displayedProgress,
                                        previousStatus: displayedStatus, newProgress: status == "completato" ? 100 : displayedProgress,
                                        newStatus: status) {
            isWorkSummaryPresented = true
        } else {
            Task { await applyStatus(status) }
        }
    }

    private func applyStatus(_ status: String) async {
        if await store.updateStatus(task, to: status) {
            displayedStatus = status
            switch status {
            case "da_fare": displayedProgress = 0
            case "in_corso": displayedProgress = (task.progresso ?? 0) == 0 ? 25 : (task.progresso ?? 0)
            case "completato": displayedProgress = 100
            default: displayedProgress = task.progresso ?? 0
            }
        }
    }

    private func detailLine(_ title: String, value: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.body)
                    .textSelection(.enabled)
            }
        }
    }

    private func detailCard<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(0.6)
                .foregroundStyle(Color(red: 0.52, green: 0.55, blue: 0.60))
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(ASTTheme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.035), radius: 4, y: 2)
    }

    private func statusTint(_ status: String) -> Color {
        switch status {
        case "da_fare": Color(red: 0.15, green: 0.39, blue: 0.92)
        case "in_corso": Color(red: 0.08, green: 0.61, blue: 0.36)
        case "revisione": Color(red: 0.78, green: 0.55, blue: 0.03)
        case "completato": Color(red: 0.09, green: 0.55, blue: 0.28)
        case "annullato": Color(red: 0.82, green: 0.20, blue: 0.22)
        default: ASTTheme.purple
        }
    }
}

func taskIsOpenForReturn(_ task: AdminTask) -> Bool {
    !["completato", "completata", "annullato", "annullata"].contains(task.status.lowercased())
}

struct TaskReturnForm: View {
    @Environment(\.dismiss) private var dismiss
    let root: AdminTask
    let previous: AdminTask
    @ObservedObject var store: TaskStore
    @State private var date: Date
    @State private var start = ""
    @State private var end = ""
    @State private var note = ""
    @State private var selected: Set<UUID>
    @State private var users: [AdminUser] = []
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var error: String?
    @State private var pending: (id: UUID, values: [String: Any])?

    init(root: AdminTask, previous: AdminTask, initialDate: Date, store: TaskStore) {
        self.root = root
        self.previous = previous
        self.store = store
        _date = State(initialValue: initialDate)
        let assignments = Set((previous.taskAssignments ?? []).compactMap(\.userId))
        _selected = State(initialValue: assignments.isEmpty ? Set(previous.assignedUser?.id.map { [$0] } ?? []) : assignments)
    }

    var body: some View {
        NavigationStack {
            Form {
                Text(root.title).font(.headline)
                Text("Cliente: \(root.clientName ?? "Non disponibile")")
                if pending == nil {
                    DatePicker("Data", selection: $date, displayedComponents: .date)
                    TextField("Ora inizio (HH:mm)", text: $start)
                        .keyboardType(.numbersAndPunctuation)
                    TextField("Ora fine (HH:mm)", text: $end)
                        .keyboardType(.numbersAndPunctuation)
                    Section("Assegnatari") {
                        if isLoading { ProgressView() }
                        ForEach(users) { user in
                            Button {
                                if selected.contains(user.id) { selected.remove(user.id) }
                                else { selected.insert(user.id) }
                            } label: {
                                Label(user.displayName, systemImage: selected.contains(user.id) ? "checkmark.square.fill" : "square")
                            }
                        }
                    }
                    TextField("Nota facoltativa", text: $note, axis: .vertical)
                    Text("Il rientro non copia materiali o preventivi e non chiude la lavorazione principale.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Esito non confermato: riprova la stessa richiesta. Se chiudi, verifica la lavorazione prima di crearne un'altra.")
                        .foregroundStyle(.orange)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button(pending == nil ? "Programma rientro" : "Riprova salvataggio") {
                    Task { await save() }
                }
                .disabled(isLoading || isSaving)
            }
            .navigationTitle("Programma rientro")
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("Chiudi") { dismiss() }.disabled(isSaving)
            } }
            .interactiveDismissDisabled(isSaving)
            .task {
                do { users = try await store.loadReturnUsers() }
                catch { self.error = error.localizedDescription }
                isLoading = false
            }
        }
    }

    private func save() async {
        if pending == nil {
            let validTime = { (value: String) in
                value.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil
            }
            guard let clientID = root.client?.id, taskIsOpenForReturn(root) else {
                error = "Cliente o lavorazione principale non disponibile."
                return
            }
            guard !selected.isEmpty, selected.isSubset(of: Set(users.map(\.id))) else {
                error = "Seleziona assegnatari disponibili."
                return
            }
            guard (start.isEmpty && end.isEmpty) || (validTime(start) && validTime(end) && start < end) else {
                error = "Inserisci un intervallo orario valido."
                return
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            let day = formatter.string(from: date)
            let title = String("Rientro - \(root.title)".prefix(255))
            let values: [String: Any] = [
                "titolo": title, "descrizione": note, "categoria": "", "cliente_id": clientID.uuidString,
                "priorita": "media", "data_inizio": day, "scadenza": day,
                "giornate": [["data": day, "ora_inizio": start, "ora_fine": end, "giornata_intera": false]],
                "dipendenti": users.filter { selected.contains($0.id) }.map { $0.id.uuidString },
                "materiali": [], "preventivi": [], "parent_task_id": root.id.uuidString,
                "visit_kind": "return"
            ]
            pending = (UUID(), values)
        }
        guard let request = pending else { return }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            try await store.createReturn(id: request.id, values: request.values)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct StatusBadge: View {
    let status: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
    }

    private var title: String {
        AdminTaskStatus(rawValue: status)?.title ?? status.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private var color: Color {
        switch status {
        case "da_fare": .secondary
        case "in_corso": ASTTheme.blue
        case "revisione": ASTTheme.orange
        case "completato": .green
        case "annullato": .red
        default: .purple
        }
    }
}

private extension String {
    var formattedItalianDate: String {
        let components = split(separator: "-").compactMap { Int($0) }
        guard components.count == 3 else { return self }
        var dateParts = DateComponents()
        dateParts.year = components[0]
        dateParts.month = components[1]
        dateParts.day = components[2]
        guard let date = Calendar.current.date(from: dateParts) else { return self }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
