import SwiftUI

struct TaskCalendarView: View {
    @StateObject private var store: TaskStore
    private let service: SupabaseService
    @State private var selectedDate = Date()
    @State private var selectedTask: AdminTask?
    @State private var creatingTask = false
    @State private var choosingReturn = false
    @State private var returnRoot: AdminTask?

    init(service: SupabaseService) {
        self.service = service
        _store = StateObject(wrappedValue: TaskStore(service: service))
    }

    private var dateKey: String {
        Self.isoDate(selectedDate)
    }

    private var dayTasks: [(task: AdminTask, entry: TaskCalendarEntry)] {
        store.tasks
            .flatMap { task in
                task.calendarEntries
                    .filter { $0.date == dateKey }
                    .map { (task: task, entry: $0) }
            }
            .sorted {
                let first = $0.entry.startTime ?? ""
                let second = $1.entry.startTime ?? ""
                return first == second ? $0.task.title < $1.task.title : first < second
            }
    }

    var body: some View {
        Group {
            if store.isLoading && store.tasks.isEmpty {
                ProgressView("Caricamento calendario…")
            } else if store.tasks.isEmpty && store.errorMessage != nil {
                ContentUnavailableView {
                    Label("Calendario non disponibile", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(store.errorMessage ?? "")
                } actions: {
                    Button("Riprova") { Task { await store.refresh() } }
                }
            } else {
                GeometryReader { geometry in
                    if geometry.size.width > 760 {
                        HStack(alignment: .top, spacing: 32) {
                            calendarPicker
                                .frame(width: 360)
                            Divider()
                            agenda
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .padding(28)
                    } else {
                        ScrollView {
                            VStack(spacing: 24) {
                                calendarPicker
                                agenda
                            }
                            .padding(20)
                        }
                    }
                }
            }
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Calendario")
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
        .sheet(item: $selectedTask) { task in
            TaskDetailView(task: task, store: store)
        }
        .sheet(isPresented: $creatingTask) {
            TaskDetailView.TaskEditorView(task: nil, service: service, initialDate: selectedDate) { requestID, values, assignedUserIDs in
                try await store.createTask(id: requestID, values: values, assignedUserIDs: assignedUserIDs)
            }
            .sheet(item: $returnRoot) { root in
                TaskReturnForm(root: root, previous: store.previousIntervention(for: root, on: selectedDate),
                               initialDate: selectedDate, store: store)
            }
            .confirmationDialog("Rientro su lavorazione aperta", isPresented: $choosingReturn, titleVisibility: .visible) {
                ForEach(store.tasks.filter { $0.parentTaskId == nil && taskIsOpenForReturn($0) }) { root in
                    Button("\(root.title) · \(root.clientName ?? "Cliente non disponibile")") {
                        returnRoot = root
                    }
                }
                Button("Annulla", role: .cancel) {}
            }
        }
        .task {
            await store.refresh()
        }
    }

    private var calendarPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(selectedDate.formatted(.dateTime.month(.wide).year()).capitalized)
                .font(.title2.bold())
            DatePicker(
                "Seleziona un giorno",
                selection: $selectedDate,
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            .tint(.blue)
        }
        .astCard(padding: 18)
    }

    private var agenda: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedDate.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                        .font(.title2.bold())
                    Text("\(dayTasks.count) \(dayTasks.count == 1 ? "lavorazione" : "lavorazioni")")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            Button {
                creatingTask = true
            } label: {
                Label("Nuova lavorazione", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            Button("Rientro su lavorazione aperta") {
                choosingReturn = true
            }

            if let error = store.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .font(.callout)
            }

            if dayTasks.isEmpty {
                ContentUnavailableView(
                    "Nessuna lavorazione",
                    systemImage: "calendar.badge.checkmark",
                    description: Text("Non risultano lavorazioni pianificate per questa data.")
                )
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(dayTasks, id: \.entry.id) { item in
                            Button {
                                selectedTask = item.task
                            } label: {
                                CalendarTaskRow(task: item.task, entry: item.entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private static func isoDate(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}

private struct CalendarTaskRow: View {
    let task: AdminTask
    let entry: TaskCalendarEntry

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 2)
                .fill(statusColor)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Text(task.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    StatusBadge(status: task.status)
                }
                if task.parentTaskId != nil {
                    Text(task.visitKind == "return" ? "Rientro" : task.visitKind == "maintenance" ? "Manutenzione" : "Intervento storico").font(.caption.weight(.semibold)).foregroundStyle(ASTTheme.blue)
                }

                if let client = task.clientName {
                    Label(client, systemImage: "building.2")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 14) {
                    if let startTime = entry.startTime {
                        Label(
                            [startTime, entry.endTime].compactMap { $0 }.joined(separator: " – "),
                            systemImage: "clock"
                        )
                    }
                    let assignees = task.assigneeNames
                    if !assignees.isEmpty {
                        Label(assignees.joined(separator: ", "), systemImage: "person.2")
                            .lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .astCard(padding: 16)
    }

    private var statusColor: Color {
        switch task.status {
        case "in_corso": ASTTheme.blue
        case "revisione": ASTTheme.orange
        case "completato": .green
        case "annullato": .red
        default: .gray
        }
    }
}
