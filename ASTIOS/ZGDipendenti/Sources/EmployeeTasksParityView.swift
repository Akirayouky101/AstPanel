import SwiftUI
import UIKit

struct EmployeeTasksParityView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var filter = "Attivi"
    @State private var search = ""
    @State private var selectedTask: EmployeeTask?
    private let filters = ["Attivi", "Da fare", "In corso", "Completate", "Tutte"]

    private var filteredTasks: [EmployeeTask] {
        store.tasks.filter { task in
            let status = task.status?.lowercased() ?? ""
            let matchesFilter: Bool
            switch filter {
            case "Attivi": matchesFilter = !task.isFinished
            case "Da fare": matchesFilter = status == "da_fare"
            case "In corso": matchesFilter = status == "in_corso" || status == "in-corso"
            case "Completate": matchesFilter = status == "completato" || status == "completata"
            default: matchesFilter = true
            }
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
            let haystack = [task.title, task.description ?? "", task.client?.name ?? "", task.client?.city ?? ""]
                .joined(separator: " ").localizedLowercase
            return matchesFilter && (query.isEmpty || haystack.contains(query))
        }
        .sorted {
            let firstInProgress = ($0.status ?? "").contains("corso")
            let secondInProgress = ($1.status ?? "").contains("corso")
            if firstInProgress != secondInProgress { return firstInProgress }
            return ($0.deadline ?? "9999") < ($1.deadline ?? "9999")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("I tuoi lavori").font(.title2.bold()).foregroundStyle(EmployeePalette.ink)
                        Text("Apri un lavoro per aggiornarlo.").font(.subheadline).foregroundStyle(EmployeePalette.muted)
                    }
                    HStack(spacing: 9) {
                        Image(systemName: "magnifyingglass").foregroundStyle(EmployeePalette.muted)
                        TextField("Cerca lavoro o cliente", text: $search)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !search.isEmpty {
                            Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(EmployeePalette.muted) }
                        }
                    }
                    .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 13))

                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(filters, id: \.self) { item in
                                Button(item) { filter = item }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(filter == item ? .white : EmployeePalette.ink)
                                    .padding(.horizontal, 13).padding(.vertical, 8)
                                    .background(filter == item ? EmployeePalette.accent : .white, in: Capsule())
                                    .overlay(Capsule().stroke(filter == item ? .clear : EmployeePalette.line, lineWidth: 1))
                            }
                        }
                    }
                    .scrollIndicators(.hidden)

                    HStack {
                        Text(store.isLoading ? "Caricamento…" : "\(filteredTasks.count) lavori")
                            .font(.caption).foregroundStyle(EmployeePalette.muted)
                        Spacer()
                        Button { Task { await store.loadHome() } } label: {
                            Label("Aggiorna", systemImage: "arrow.clockwise").font(.caption.weight(.semibold))
                        }.disabled(store.isLoading)
                    }

                    if store.isLoading && store.tasks.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 25)
                    } else if filteredTasks.isEmpty {
                        ContentUnavailableView("Nessun lavoro", systemImage: "wrench.and.screwdriver",
                            description: Text("Prova un altro filtro o una ricerca diversa."))
                    } else {
                        ForEach(filteredTasks) { task in
                            EmployeeTaskParityCard(task: task) { selectedTask = task }
                        }
                    }
                }
                .padding(18)
            }
            .background(EmployeePalette.canvas)
            .refreshable { await store.loadHome() }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selectedTask) { task in EmployeeTaskEditorView(task: task) }
        }
    }
}

private struct EmployeeTaskParityCard: View {
    let task: EmployeeTask
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text((task.status ?? "da_fare").replacingOccurrences(of: "_", with: " ").capitalized)
                        .font(.caption.weight(.bold)).foregroundStyle(EmployeePalette.accent)
                    Spacer()
                    if let deadline = task.deadline, !deadline.isEmpty {
                        Text(String(deadline.prefix(10))).font(.caption).foregroundStyle(EmployeePalette.muted)
                    }
                }
                Text(task.title).font(.headline).foregroundStyle(EmployeePalette.ink).frame(maxWidth: .infinity, alignment: .leading)
                if let parent = task.parentTaskID, !parent.isEmpty {
                    Text("Rientro · Lavorazione principale: \(parent)")
                        .font(.caption).foregroundStyle(EmployeePalette.accent)
                }
                if !task.plannedTime.isEmpty {
                    Label(task.plannedTime, systemImage: "clock")
                        .font(.caption).foregroundStyle(EmployeePalette.muted)
                }
                if let name = task.client?.name, !name.isEmpty {
                    Label(name, systemImage: "building.2").font(.subheadline).foregroundStyle(EmployeePalette.muted)
                }
                if let description = task.description, !description.isEmpty {
                    Text(description).font(.subheadline).foregroundStyle(EmployeePalette.muted).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                }
                ProgressView(value: Double(task.progress ?? 0), total: 100).tint(EmployeePalette.accent)
                Text("\(task.progress ?? 0)% completato").font(.caption).foregroundStyle(EmployeePalette.muted)
            }
            .padding(15)
            .background(.white, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(EmployeePalette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct EmployeeTaskEditorView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Environment(\.dismiss) private var dismiss
    let task: EmployeeTask
    @State private var notes: String
    @State private var startTime: String
    @State private var endTime: String
    @State private var showingSignature = false
    @State private var reportURL: String?

    init(task: EmployeeTask) {
        self.task = task
        _notes = State(initialValue: task.progressNotes ?? "")
        _startTime = State(initialValue: task.startTime ?? "")
        _endTime = State(initialValue: task.endTime ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(task.title).font(.headline)
                    if let client = task.client?.name { Text(client).foregroundStyle(EmployeePalette.muted) }
                    if let description = task.description, !description.isEmpty { Text(description) }
                }
                EmployeeTaskWorkSection(task: task)
                Section("Avanzamento") {
                    Text((task.status ?? "da_fare").replacingOccurrences(of: "_", with: " ").capitalized)
                    HStack {
                        Text("Progresso")
                        Spacer()
                        Text("\(task.progress ?? 0)%").monospacedDigit()
                    }
                    Text("Stato, avanzamento e chiusura sono gestiti solo dall'amministrazione.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("Note avanzamento", text: $notes, axis: .vertical).lineLimit(3...6)
                }
                Section("Orario pianificato") {
                    TextField("Ora inizio · HH:mm", text: $startTime)
                    TextField("Ora fine · HH:mm", text: $endTime)
                }
                Section("Firma cliente e report") {
                    Text("La firma non modifica avanzamento o stato e non chiude la lavorazione.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let reportURL, let url = URL(string: reportURL) {
                        Link(destination: url) { Label("Apri report PDF", systemImage: "doc.richtext") }
                    }
                    if (task.customerSignature ?? "").isEmpty {
                        Button { showingSignature = true } label: {
                            Label("Firma cliente e genera PDF", systemImage: "signature")
                        }
                        .disabled(store.isSaving)
                    } else {
                        Label("Firma cliente già registrata", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(EmployeePalette.success)
                    }
                }
                if let error = store.errorMessage { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Lavorazione")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { reportURL = task.pdfReportURL }
            .sheet(isPresented: $showingSignature) {
                EmployeeTaskSignatureView(task: task) { reportURL = $0 }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.isSaving ? "Salvataggio…" : "Salva") {
                        Task {
                            if await store.updateTask(task, notes: notes,
                                                     startTime: startTime, endTime: endTime) { dismiss() }
                        }
                    }.disabled(store.isSaving)
                }
            }
        }
    }

    private struct EmployeeTaskWorkSection: View {
            @EnvironmentObject private var store: EmployeeAppStore
            @Environment(\.scenePhase) private var scenePhase
            let task: EmployeeTask

            private var taskID: UUID? { UUID(uuidString: task.id) }
            private var state: EmployeeTaskWorkState? {
                store.taskWorkTaskID == taskID ? store.taskWorkState : nil
            }

            var body: some View {
                Section("Le mie ore effettive") {
                    Text("Tempo personale su questa lavorazione, al netto delle pause. Non modifica presenza, orari pianificati o avanzamento.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("«Termina lavorazione» termina solo la tua sessione: non chiude la lavorazione amministrativa.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let state {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            if let now = store.taskWorkNow {
                                let seconds = Int(state.netSeconds(at: now))
                                Text(String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60))
                                    .font(.title2.monospacedDigit())
                            } else {
                                Text("Tempo non disponibile: orologio server non confermato.")
                            }
                        }
                        Text(state.activeSession == nil ? "Nessuna sessione attiva su questo lavoro" :
                                (state.isPaused ? "Lavoro in pausa" : "Lavoro in corso"))
                        if state.activeSession != nil {
                            Text("Tempo in corso stimato: gli intervalli aperti non sono definitivi.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let open = state.open_task_id, open != taskID {
                            Text("Hai una sessione aperta su un'altra lavorazione (\(open.uuidString)). Terminala prima di avviare questa.")
                                .font(.caption)
                        }
                    } else {
                        Text("Tempo non disponibile: attendi la conferma dello stato dal server.")
                            .font(.caption)
                    }
                    if let pending = store.taskWorkPending {
                        Text("Esito non confermato: \(pending.action.title). Lavorazione: \(pending.taskID.uuidString). La riprova riusa la richiesta salvata.")
                            .font(.caption).foregroundStyle(.orange)
                        Button("Riprova richiesta salvata") {
                            if let taskID { Task { await store.performTaskWork(taskID: taskID, action: nil, finished: task.isFinished) } }
                        }
                        .disabled(store.taskWorkBusy || taskID == nil || scenePhase != .active)
                    } else if let taskID, let state {
                        ForEach(state.actions(taskID: taskID, finished: task.isFinished), id: \.self) { action in
                            Button(action.title) {
                                Task { await store.performTaskWork(taskID: taskID, action: action, finished: task.isFinished) }
                            }
                            .disabled(store.taskWorkBusy || scenePhase != .active)
                        }
                    }
                    if let error = store.taskWorkError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                    if taskID == nil {
                        Text("Timbratura non disponibile: identificativo lavorazione non valido.").foregroundStyle(.red)
                    }
                    if store.taskWorkBusy { ProgressView("Conferma dal server…") }
                    Button("Aggiorna ore effettive") {
                        if let taskID { Task { await store.loadTaskWork(taskID: taskID) } }
                    }
                    .disabled(store.taskWorkBusy || taskID == nil)
                }
                .task(id: task.id) {
                    if let taskID { await store.loadTaskWork(taskID: taskID) }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, let taskID {
                        Task { await store.loadTaskWork(taskID: taskID) }
                    } else {
                        store.invalidateTaskWorkState()
                    }
                }
            }
    }
}
