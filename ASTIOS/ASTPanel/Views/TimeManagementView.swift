import Combine
import SwiftUI

@MainActor
private final class TimeManagementStore: ObservableObject {
    @Published private(set) var entries: [AdminTimeEntry] = []
    @Published private(set) var users: [AdminUser] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    private let service: SupabaseService

    init(service: SupabaseService) {
        self.service = service
    }

    func load(from start: Date, through end: Date, userID: UUID?, type: String?) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let entries = service.loadTimeEntries(
                from: dateOnly(start),
                through: dateOnly(end),
                userID: userID,
                type: nil
            )
            async let users = service.loadUsers()
            self.entries = try await entries
            self.users = try await users
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func review(_ entry: AdminTimeEntry, status: String, reason: String?, range: ClosedRange<Date>, userID: UUID?, type: String?) async {
        errorMessage = nil
        do {
            try await service.reviewTimeEntry(id: entry.id, status: status, rejectionReason: reason)
            await load(from: range.lowerBound, through: range.upperBound, userID: userID, type: type)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func create(values: [String: Any], range: ClosedRange<Date>, userID: UUID?, type: String?) async -> Bool {
        errorMessage = nil
        do {
            try await service.createManualTimeEntry(values: values)
            await load(from: range.lowerBound, through: range.upperBound, userID: userID, type: type)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

struct TimeManagementView: View {
    @StateObject private var store: TimeManagementStore
    @State private var startDate = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State private var endDate = Date()
    @State private var employeeFilter = "all"
    @State private var typeFilter = "tutti"
    @State private var statusFilter = "tutti"
    @State private var searchText = ""
    @State private var selectedEntry: AdminTimeEntry?
    @State private var entryToReview: AdminTimeEntry?
    @State private var isCreatingEntry = false
    @State private var isRejecting = false

    private let types = ["tutti", "normale", "straordinario", "permesso", "ferie", "malattia", "trasferta"]
    private let statuses = ["tutti", "pending", "approved", "rejected"]

    init(service: SupabaseService) {
        _store = StateObject(wrappedValue: TimeManagementStore(service: service))
    }

    private var selectedUserID: UUID? {
        employeeFilter == "all" ? nil : UUID(uuidString: employeeFilter)
    }

    private var dateRange: ClosedRange<Date> {
        min(startDate, endDate)...max(startDate, endDate)
    }

    private var filteredEntries: [AdminTimeEntry] {
        store.entries.filter { entry in
            let stateMatches = statusFilter == "tutti" || entry.stato == statusFilter
            let typeMatches = typeFilter == "tutti" || entry.tipo == typeFilter
            let searchMatches = searchText.isEmpty
                || (entry.user?.displayName ?? "").localizedCaseInsensitiveContains(searchText)
                || (entry.note ?? "").localizedCaseInsensitiveContains(searchText)
            return stateMatches && typeMatches && searchMatches
        }
    }

    private var pendingEntries: [AdminTimeEntry] {
        filteredEntries.filter { $0.stato == "pending" }
    }

    private var totalHours: Double {
        filteredEntries.compactMap(\.reportHours).reduce(0, +)
    }

    private var approvedHoursBreakdown: AttendanceHoursBreakdown {
        let rows = store.entries.filter { entry in
            ["approved", "approvato"].contains(entry.stato?.lowercased() ?? "")
                && (selectedUserID == nil || entry.userId == selectedUserID)
                && (searchText.isEmpty || (entry.user?.displayName ?? "").localizedCaseInsensitiveContains(searchText))
        }
        return AttendanceHoursBreakdown.calculate(rows.map(\.workInterval))
    }

    private var activeEmployees: [AdminUser] {
        store.users.filter {
            ["dipendente", "tecnico", "segreteria"].contains($0.ruolo.lowercased())
                && ($0.stato == nil || $0.stato?.lowercased() == "attivo")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ASTSectionHeading(
                    title: "Gestione Orari Dipendenti",
                    subtitle: "Riepilogo presenze e approvazioni",
                    trailing: AnyView(
                        Menu {
                            Button("Nuova timbratura", systemImage: "plus.circle") { isCreatingEntry = true }
                            ShareLink(item: csvExport) {
                                Label("Esporta CSV", systemImage: "square.and.arrow.up")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle.fill")
                                .font(.title2)
                                .foregroundStyle(ASTTheme.blue)
                        }
                    )
                )

                statistics
                TimeBandSummary(breakdown: approvedHoursBreakdown)
                filters

                if !pendingEntries.isEmpty && statusFilter != "rejected" && statusFilter != "approved" {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Richieste in attesa", systemImage: "exclamationmark.circle.fill")
                                .font(.headline)
                                .foregroundStyle(ASTTheme.orange)
                            Spacer()
                            ASTPill(title: "\(pendingEntries.count)", symbol: "clock", tint: ASTTheme.orange)
                        }
                        ForEach(pendingEntries, id: \.reportID) { entry in
                            TimeEntryRow(entry: entry) {
                                entryToReview = entry
                            } onOpen: {
                                selectedEntry = entry
                            }
                        }
                    }
                    .astCard(padding: 16)
                }

                HStack {
                    Text("Timbrature")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(ASTTheme.ink)
                    Spacer()
                    Text("\(filteredEntries.count) registrazioni")
                        .font(.caption)
                        .foregroundStyle(ASTTheme.muted)
                }

                if let error = store.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                }

                if store.isLoading && store.entries.isEmpty {
                    ProgressView("Caricamento presenze…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if filteredEntries.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Nessuna timbratura" : "Nessun risultato",
                        systemImage: "clock",
                        description: Text("Prova a cambiare intervallo, dipendente o filtri.")
                    )
                    .frame(minHeight: 180)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredEntries, id: \.reportID) { entry in
                            TimeEntryRow(entry: entry) {
                                entryToReview = entry
                            } onOpen: {
                                selectedEntry = entry
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(red: 0.97, green: 0.97, blue: 0.98))
        .navigationTitle("Orari")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isCreatingEntry = true } label: {
                    Label("Nuova timbratura", systemImage: "plus")
                }
            }
        }
        .refreshable { await load() }
        .sheet(isPresented: $isCreatingEntry) {
            ManualTimeEntryView(
                employees: activeEmployees,
                onSave: { values in
                    await store.create(
                        values: values,
                        range: dateRange,
                        userID: selectedUserID,
                        type: typeFilter == "tutti" ? nil : typeFilter
                    )
                }
            )
        }
        .sheet(item: $selectedEntry) { entry in
            TimeEntryDetailView(entry: entry)
        }
        .sheet(isPresented: $isRejecting) {
            if let entryToReview {
                RejectTimeEntryView { reason in
                    Task {
                        await store.review(
                            entryToReview,
                            status: "rejected",
                            reason: reason,
                            range: dateRange,
                            userID: selectedUserID,
                            type: typeFilter == "tutti" ? nil : typeFilter
                        )
                        self.entryToReview = nil
                    }
                }
            }
        }
        .confirmationDialog(
            "Approvare la timbratura di \(entryToReview?.user?.displayName ?? "questo dipendente")?",
            isPresented: Binding(
                get: { entryToReview != nil && !isRejecting },
                set: { if !$0 { entryToReview = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Approva", systemImage: "checkmark.circle.fill") {
                guard let entryToReview else { return }
                Task {
                    await store.review(
                        entryToReview,
                        status: "approved",
                        reason: nil,
                        range: dateRange,
                        userID: selectedUserID,
                        type: typeFilter == "tutti" ? nil : typeFilter
                    )
                    self.entryToReview = nil
                }
            }
            Button("Rifiuta", role: .destructive) {
                isRejecting = true
            }
            Button("Annulla", role: .cancel) { entryToReview = nil }
        } message: {
            Text("La decisione sarà registrata sull’account del responsabile.")
        }
        .task { await load() }
        .onChange(of: employeeFilter) { _, _ in Task { await load() } }
        .onChange(of: typeFilter) { _, _ in Task { await load() } }
    }

    private var statistics: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
            TimeMetric(title: "Timbrature", value: "\(filteredEntries.count)", symbol: "clock", tint: ASTTheme.blue)
            TimeMetric(title: "Ore registrate", value: totalHours.formatted(.number.precision(.fractionLength(1))), symbol: "hourglass", tint: ASTTheme.teal)
            TimeMetric(title: "In attesa", value: "\(store.entries.filter { $0.stato == "pending" }.count)", symbol: "clock.badge.exclamationmark", tint: ASTTheme.orange)
            TimeMetric(title: "Dipendenti", value: "\(activeEmployees.count)", symbol: "person.2", tint: .purple)
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(ASTTheme.muted)
                TextField("Cerca dipendente o nota…", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(ASTTheme.muted) }
                }
            }
            .padding(11)
            .background(ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 11))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { filterControls }
                VStack(alignment: .leading, spacing: 10) { filterControls }
            }
            HStack(spacing: 12) {
                DatePicker("Da", selection: $startDate, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                Text("—").foregroundStyle(ASTTheme.muted)
                DatePicker("A", selection: $endDate, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                Spacer(minLength: 0)
                Button("Applica") { Task { await load() } }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(ASTTheme.blue)
            }
        }
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(ASTTheme.border, lineWidth: 1) }
    }

    @ViewBuilder
    private var filterControls: some View {
        Menu {
            Button("Tutti i dipendenti") { employeeFilter = "all" }
            ForEach(activeEmployees) { employee in
                Button(employee.displayName) { employeeFilter = employee.id.uuidString }
            }
        } label: {
            Label(
                activeEmployees.first(where: { $0.id.uuidString == employeeFilter })?.displayName ?? "Dipendente",
                systemImage: "person"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(ASTTheme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 10))
        }

        Menu {
            ForEach(types, id: \.self) { type in
                Button(type.capitalized) { typeFilter = type }
            }
        } label: {
            Label(typeFilter == "tutti" ? "Tipo" : typeFilter.capitalized, systemImage: "tag")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ASTTheme.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 10))
        }

        Menu {
            ForEach(statuses, id: \.self) { status in
                Button(status == "tutti" ? "Tutti gli stati" : timeStatusLabel(status)) { statusFilter = status }
            }
        } label: {
            Label(statusFilter == "tutti" ? "Stato" : timeStatusLabel(statusFilter), systemImage: "line.3.horizontal.decrease")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ASTTheme.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var csvExport: String {
        let allWorkRows = store.entries
            .filter { !["rejected", "rifiutato"].contains($0.stato?.lowercased() ?? "") }
            .map(\.workInterval)
        let dailyBreakdowns = AttendanceHoursBreakdown.byEmployeeDay(allWorkRows)
        var exportedDays = Set<String>()
        let rows = filteredEntries.map { entry in
            let key = "\(entry.userId.uuidString):\(entry.reportDay)"
            let breakdown = exportedDays.insert(key).inserted ? dailyBreakdowns[key] : nil
            return [
                csv(entry.reportDay),
                csv(entry.data),
                csv(entry.user?.displayName ?? ""),
                csv(entry.tipo),
                csv(entry.oraIngresso == nil ? "" : entry.entryLabel),
                csv(entry.exitLabel),
                csv(String(entry.reportHours ?? 0)),
                csv(breakdown.map { String($0.ordinary) } ?? ""),
                csv(breakdown.map { String($0.overtime) } ?? ""),
                csv(breakdown.map { String($0.festive) } ?? ""),
                csv(breakdown.map { String($0.night) } ?? ""),
                csv(breakdown.map { String($0.festiveNight) } ?? ""),
                csv(breakdown.map { $0.unverifiedRows > 0 ? "Da verificare" : "Calcolato" } ?? ""),
                csv(timeStatusLabel(entry.stato ?? "")),
                csv(entry.note ?? "")
            ].joined(separator: ",")
        }
        return (["Giorno,Data ingresso,Dipendente,Tipo,Ingresso,Uscita,Ore,Ordinarie,Straordinarie,Festive,Notturne 22-06,Notturne festive,Stato calcolo fasce,Stato,Note"] + rows).joined(separator: "\n")
    }

    private func load() async {
        let range = dateRange
        await store.load(
            from: range.lowerBound,
            through: range.upperBound,
            userID: selectedUserID,
            type: typeFilter == "tutti" ? nil : typeFilter
        )
    }
}

private struct TimeBandSummary: View {
    let breakdown: AttendanceHoursBreakdown

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Riepilogo approvato")
                .font(.headline)
                .foregroundStyle(ASTTheme.ink)
            summaryRow("Ordinarie", breakdown.ordinary)
            summaryRow("Straordinarie", breakdown.overtime)
            summaryRow("Festive", breakdown.festive)
            summaryRow("Notturne · 22:00–06:00", breakdown.night)
            Text("Di cui notturne festive: \(hours(breakdown.festiveNight)), già comprese nelle festive.")
                .font(.caption)
                .foregroundStyle(ASTTheme.muted)
            if breakdown.unverifiedRows > 0 {
                Text("\(breakdown.unverifiedRows) intervalli da verificare: \(hours(breakdown.unverifiedHours)) non ripartite per fascia.")
                    .font(.caption)
                    .foregroundStyle(ASTTheme.orange)
            }
            summaryRow("Totale ore", breakdown.total, strong: true)
        }
        .astCard(padding: 16)
    }

    private func summaryRow(_ title: String, _ value: Double, strong: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(strong ? .subheadline.weight(.bold) : .subheadline)
                .foregroundStyle(ASTTheme.ink)
            Spacer()
            Text(hours(value))
                .font(strong ? .subheadline.weight(.bold) : .subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(strong ? ASTTheme.blue : ASTTheme.ink)
        }
    }

    private func hours(_ value: Double) -> String {
        String(format: "%.1f h", locale: Locale(identifier: "it_IT"), value)
    }
}

private struct TimeMetric: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption).foregroundStyle(ASTTheme.muted)
                Text(value).font(.title3.weight(.bold)).foregroundStyle(ASTTheme.ink)
            }
            Spacer(minLength: 0)
        }
        .astCard(padding: 13)
    }
}

private struct TimeEntryRow: View {
    let entry: AdminTimeEntry
    let onReview: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 13) {
            Button(action: onOpen) {
                HStack(spacing: 13) {
                    Text(String((entry.user?.nome ?? "?").prefix(1)).uppercased())
                        .font(.headline.weight(.bold))
                        .foregroundStyle(ASTTheme.blue)
                        .frame(width: 43, height: 43)
                        .background(ASTTheme.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(entry.user?.displayName ?? "Utente")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ASTTheme.ink)
                            Spacer()
                            TimeStatusBadge(status: entry.stato)
                        }
                        HStack(spacing: 10) {
                            Text(formatDay(entry.reportDay))
                            if entry.reportDay != entry.data {
                                Text("Turno iniziato il \(formatDay(entry.data))").font(.caption)
                            }
                            Text(entry.tipo.capitalized)
                            if let hours = entry.reportHours {
                                Text("\(hours.formatted(.number.precision(.fractionLength(1)))) h")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(ASTTheme.muted)
                        HStack(spacing: 12) {
                            Label(entry.oraIngresso == nil ? "—:—" : entry.entryLabel, systemImage: "arrow.down.to.line")
                            Label(entry.exitLabel, systemImage: "arrow.up.from.line")
                            if entry.pausaInizio != nil {
                                Label("Pausa", systemImage: "cup.and.saucer")
                            }
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(ASTTheme.muted)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if entry.stato == "pending" {
                Button(action: onReview) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(ASTTheme.teal)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Esamina richiesta")
            }
        }
        .astCard(padding: 14)
    }
}

private struct TimeStatusBadge: View {
    let status: String?

    var body: some View {
        let tint: Color = switch status {
        case "approved": .green
        case "rejected": .red
        default: ASTTheme.orange
        }
        Text(timeStatusLabel(status ?? "pending"))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(0.10), in: Capsule())
    }
}

private struct TimeEntryDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let entry: AdminTimeEntry

    var body: some View {
        NavigationStack {
            Form {
                Section("Dipendente") {
                    LabeledContent("Nome", value: entry.user?.displayName ?? "Non disponibile")
                    LabeledContent("Data", value: formatDay(entry.data))
                    if let day = entry.giorno, day != entry.data {
                        LabeledContent("Giorno conteggiato", value: formatDay(day))
                    }
                    LabeledContent("Tipo", value: entry.tipo.capitalized)
                    LabeledContent("Stato", value: timeStatusLabel(entry.stato ?? "pending"))
                }
                Section("Orari") {
                    LabeledContent("Ingresso", value: entry.entryLabel)
                    LabeledContent("Uscita", value: entry.exitLabel)
                    LabeledContent("Inizio pausa", value: AdminTimeEntry.clockLabel(entry.pausaInizio))
                    LabeledContent("Fine pausa", value: AdminTimeEntry.clockLabel(entry.pausaFine))
                    LabeledContent("Durata pausa", value: entry.pausaMinuti.map { "\($0) min" } ?? "—")
                    LabeledContent("Ore lavorate", value: entry.oreLavorate.map { "\($0) h" } ?? "—")
                    LabeledContent("Ore nel giorno", value: entry.reportHours.map { "\($0) h" } ?? "—")
                }
                if let note = entry.note, !note.isEmpty {
                    Section("Note") { Text(note) }
                }
                if let rejection = entry.rejectionReason, !rejection.isEmpty {
                    Section("Motivo rifiuto") { Text(rejection).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Dettaglio timbratura")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Chiudi") { dismiss() }
                }
            }
        }
    }
}

private struct ManualTimeEntryView: View {
    @Environment(\.dismiss) private var dismiss

    let employees: [AdminUser]
    let onSave: ([String: Any]) async -> Bool

    @State private var employeeID: UUID?
    @State private var day = Date()
    @State private var exitDay = Date()
    @State private var entryTime = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var exitTime = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var hasExit = true
    @State private var hasBreak = false
    @State private var breakStart = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var breakEnd = Calendar.current.date(bySettingHour: 13, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var type = "normale"
    @State private var reason = ""
    @State private var notes = ""
    @State private var errorMessage: String?
    @State private var isSaving = false

    private let types = ["normale", "straordinario", "permesso", "ferie", "malattia", "trasferta"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Dipendente e causale") {
                    Picker("Dipendente", selection: $employeeID) {
                        Text("Seleziona dipendente").tag(UUID?.none)
                        ForEach(employees) { employee in
                            Text(employee.displayName).tag(Optional(employee.id))
                        }
                    }
                    DatePicker("Data", selection: $day, displayedComponents: .date)
                    Picker("Tipo", selection: $type) {
                        ForEach(types, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }
                Section("Orari") {
                    DatePicker("Ingresso", selection: $entryTime, displayedComponents: .hourAndMinute)
                    Toggle("Inserisci uscita", isOn: $hasExit)
                    if hasExit {
                        DatePicker("Data uscita", selection: $exitDay, displayedComponents: .date)
                        DatePicker("Uscita", selection: $exitTime, displayedComponents: .hourAndMinute)
                    }
                    Toggle("Inserisci pausa timbrata", isOn: $hasBreak)
                    if hasBreak {
                        DatePicker("Inizio pausa", selection: $breakStart, displayedComponents: [.date, .hourAndMinute])
                        DatePicker("Fine pausa", selection: $breakEnd, displayedComponents: [.date, .hourAndMinute])
                    }
                    Text("Una sola pausa sullo stesso turno. Si sottrae solo la durata registrata, non un permesso.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Motivazione e note") {
                    TextField("Motivo inserimento manuale (obbligatorio)", text: $reason, axis: .vertical)
                        .lineLimit(2...4)
                    TextField("Note aggiuntive", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }
                if let errorMessage {
                    Section { Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
            }
            .navigationTitle("Nuova timbratura")
            .environment(\.timeZone, TimeZone(identifier: "Europe/Rome")!)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView() } else { Text("Salva") }
                    }
                    .disabled(isSaving)
                }
            }
        }
    }

    private func save() async {
        guard let employeeID else {
            errorMessage = "Seleziona un dipendente."
            return
        }
        guard !reason.trimmed.isEmpty else {
            errorMessage = "Inserisci il motivo dell’inserimento manuale."
            return
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        guard let entry = formatter.date(from: "\(dateOnly(day)) \(timeOnly(entryTime))"),
              let exit = formatter.date(from: "\(dateOnly(exitDay)) \(timeOnly(exitTime))") else {
            errorMessage = "Data o ora non valida."
            return
        }
        if hasExit && exit <= entry {
            errorMessage = "La data e ora di uscita devono essere successive all'ingresso."
            return
        }
        if hasBreak && (breakStart < entry || breakEnd < breakStart || (hasExit && breakEnd > exit)) {
            errorMessage = "La pausa deve iniziare dopo l'ingresso e terminare prima dell'uscita."
            return
        }

        isSaving = true
        defer { isSaving = false }
        var values: [String: Any] = [
            "user_id": employeeID.uuidString,
            "data": dateOnly(day),
            "tipo": type,
            "ora_ingresso": timeOnly(entryTime),
            "ora_uscita": hasExit ? timeOnly(exitTime) : NSNull(),
            "ingresso_at": ISO8601DateFormatter().string(from: entry),
            "uscita_at": hasExit ? ISO8601DateFormatter().string(from: exit) : NSNull(),
            "calcolo_versione": 2,
            "pausa_minuti": 0,
            "note": "[INSERIMENTO MANUALE ADMIN] \(reason.trimmed)" + (notes.trimmed.isEmpty ? "" : " | \(notes.trimmed)")
        ]
        values["stato"] = "approved"
        if hasBreak {
            values["pausa_inizio_at"] = ISO8601DateFormatter().string(from: breakStart)
            values["pausa_fine_at"] = ISO8601DateFormatter().string(from: breakEnd)
        }
        if await onSave(values) {
            dismiss()
        }
    }
}

private struct RejectTimeEntryView: View {
    @Environment(\.dismiss) private var dismiss
    let onReject: (String) -> Void
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Motivo del rifiuto") {
                    TextField("Inserisci la motivazione", text: $reason, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle("Rifiuta timbratura")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Rifiuta", role: .destructive) {
                        onReject(reason.trimmed)
                        dismiss()
                    }
                    .disabled(reason.trimmed.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private func dateOnly(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Europe/Rome")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

private func timeOnly(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Europe/Rome")
    formatter.dateFormat = "HH:mm:ss"
    return formatter.string(from: date)
}

private func formatDay(_ value: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    guard let date = formatter.date(from: value) else { return value }
    formatter.locale = Locale(identifier: "it_IT")
    formatter.dateStyle = .medium
    return formatter.string(from: date)
}

private func timeStatusLabel(_ value: String) -> String {
    switch value {
    case "approved": "Approvata"
    case "rejected": "Rifiutata"
    case "pending": "In attesa"
    case "tutti": "Tutti"
    default: value.capitalized
    }
}

private func csv(_ value: String) -> String {
    "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
