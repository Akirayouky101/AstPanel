import SwiftUI

struct EmployeeVerificationsView: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @State private var currentGroupID: String?
    @State private var search = ""
    @State private var selectedSheet: EmployeeVerificationSheet?
    @State private var pendingConfirmation: EmployeeVerificationAlert?
    @State private var approvedGroupID: String?
    @State private var hasInitializedRound = false

    private var archive: EmployeeVerificationArchive? { store.verificationArchive }
    private var searchTerm: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var visibleGroups: [EmployeeVerificationGroup] {
        guard let archive else { return [] }
        return archive.groups
            .filter { group in
                searchTerm.isEmpty
                    ? group.parentID == currentGroupID
                    : group.name.localizedCaseInsensitiveContains(searchTerm)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var visibleSheets: [EmployeeVerificationSheet] {
        guard let archive else { return [] }
        let descendants = descendantIDs(of: currentGroupID, groups: archive.groups)
        return archive.sheets.filter { sheet in
            if !searchTerm.isEmpty {
                return [sheet.place, sheet.panel].contains { $0.localizedCaseInsensitiveContains(searchTerm) }
            }
            guard currentGroupID != nil else { return sheet.groupID == nil }
            return descendants.contains(sheet.groupID ?? "")
        }
    }

    var body: some View {
        Group {
            Group {
                if !store.verificationAllowed {
                    ContentUnavailableView("Verifiche non abilitate", systemImage: "lock.fill",
                        description: Text("Chiedi all’ufficio di abilitare la sezione nel pannello."))
                } else if store.isLoading && archive == nil {
                    ProgressView("Caricamento verifiche…")
                } else if let archive {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 15) {
                            SectionTitle(title: currentGroupID == nil ? "Verifiche" : currentGroupName(in: archive),
                                         subtitle: "Apri una scheda, scegli gli esiti e salva.")
                            HStack(spacing: 9) {
                                Image(systemName: "magnifyingglass").foregroundStyle(EmployeePalette.muted)
                                TextField("Cerca sede, tornata o quadro", text: $search)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                                if !searchTerm.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") } }
                            }
                            .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                            if !searchTerm.isEmpty {
                                Text(archive.activeRoundID == nil ? "Risultati nell’intero archivio" : "Risultati nella tornata attiva")
                                    .font(.caption).foregroundStyle(EmployeePalette.muted)
                            }
                            if let currentGroupID, currentGroupID != archive.activeRoundID {
                                Button { self.currentGroupID = archive.groups.first(where: { $0.id == currentGroupID })?.parentID; search = "" } label: {
                                    Label("Cartella precedente", systemImage: "chevron.left").font(.subheadline.weight(.semibold))
                                }
                            }
                            ForEach(visibleGroups) { group in
                                Button {
                                    if groupIsComplete(group.id, archive: archive) {
                                        pendingConfirmation = .completedGroup(group)
                                    } else {
                                        currentGroupID = group.id
                                        search = ""
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "folder.fill").font(.title3).foregroundStyle(EmployeePalette.accent)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(group.name).font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.ink)
                                            Text(group.notes.isEmpty ? "Tocca per aprire" : group.notes).font(.caption).foregroundStyle(EmployeePalette.muted).lineLimit(2)
                                        }
                                        Spacer()
                                        if groupIsComplete(group.id, archive: archive) {
                                            Image(systemName: "checkmark.circle.fill").foregroundStyle(EmployeePalette.success)
                                        }
                                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(EmployeePalette.muted)
                                    }
                                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
                                }.buttonStyle(.plain)
                            }
                            ForEach(visibleSheets) { sheet in
                                Button { open(sheet, in: archive) } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: sheet.isComplete ? "checkmark.circle.fill" : "doc.text.magnifyingglass")
                                            .font(.title3).foregroundStyle(sheet.isComplete ? EmployeePalette.success : EmployeePalette.accent)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(sheet.place.isEmpty ? "Senza luogo" : sheet.place).font(.subheadline.weight(.semibold)).foregroundStyle(EmployeePalette.ink)
                                            Text(sheet.panel).font(.caption).foregroundStyle(EmployeePalette.muted)
                                            if let date = sheet.date { Text(date).font(.caption2).foregroundStyle(EmployeePalette.muted) }
                                        }
                                        Spacer()
                                        Text("\(sheet.pendingCount) da verificare").font(.caption).foregroundStyle(EmployeePalette.muted)
                                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(EmployeePalette.muted)
                                    }
                                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
                                }.buttonStyle(.plain)
                            }
                            if visibleGroups.isEmpty && visibleSheets.isEmpty {
                                EmptyModuleState(title: "Nessuna scheda", message: "Non ci sono verifiche visibili in questa cartella.", symbol: "checklist")
                            }
                            if let error = store.errorMessage { Text(error).font(.footnote).foregroundStyle(.red) }
                        }
                        .padding(18)
                    }
                    .background(EmployeePalette.canvas)
                    .refreshable { await loadArchive(initializeRound: true) }
                } else {
                    EmptyModuleState(title: "Verifiche non disponibili", message: store.errorMessage ?? "Riprova tra poco.", symbol: "exclamationmark.triangle")
                }
            }
            .navigationTitle("Verifiche")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .task { await loadArchive(initializeRound: true) }
            .sheet(item: $selectedSheet) { sheet in
                let previousArchive = archive
                EmployeeVerificationEditor(sheet: sheet) { saved in
                    selectedSheet = nil
                    if let previousArchive, let updatedArchive = store.verificationArchive {
                        let newlyCompleted = updatedArchive.groups
                            .filter { group in
                                guard let savedGroupID = saved.groupID,
                                      descendantIDs(of: group.id, groups: updatedArchive.groups).contains(savedGroupID) else {
                                    return false
                                }
                                return !groupIsComplete(group.id, archive: previousArchive)
                                    && groupIsComplete(group.id, archive: updatedArchive)
                            }
                            .map(\.name)
                        if !newlyCompleted.isEmpty {
                            pendingConfirmation = .completedGroups(newlyCompleted)
                        }
                    }
                }
            }
            .alert(item: $pendingConfirmation) { alert in
                switch alert {
                case .completedGroup(let group):
                    return Alert(
                        title: Text("Verifiche già completate"),
                        message: Text("La cartella \(group.name) è già stata completata. Vuoi modificarla?"),
                        primaryButton: .default(Text("Sì, modifica")) {
                            approvedGroupID = group.id
                            currentGroupID = group.id
                            search = ""
                        },
                        secondaryButton: .cancel(Text("No"))
                    )
                case .completedSheet(let sheet):
                    return Alert(
                        title: Text("Verifica già completata"),
                        message: Text("La scheda \(sheet.place) è già stata completata. Vuoi modificarla?"),
                        primaryButton: .default(Text("Sì, modifica")) {
                            selectedSheet = sheet
                        },
                        secondaryButton: .cancel(Text("No"))
                    )
                case .completedGroups(let names):
                    return Alert(
                        title: Text("Verifiche completate"),
                        message: Text(names.map { "Hai completato \($0)." }.joined(separator: "\n")),
                        dismissButton: .default(Text("Continua"))
                    )
                }
            }
        }
    }

    private func loadArchive(initializeRound: Bool = false) async {
        await store.loadVerificationArchive()
        guard initializeRound, !hasInitializedRound, let archive = store.verificationArchive else { return }
        currentGroupID = archive.activeRoundID
        hasInitializedRound = true
    }

    private func open(_ sheet: EmployeeVerificationSheet, in archive: EmployeeVerificationArchive) {
        let isApproved = approvedGroupID.map { groupID in
            guard let sheetGroupID = sheet.groupID else { return false }
            return descendantIDs(of: groupID, groups: archive.groups).contains(sheetGroupID)
        } ?? false
        let belongsToCompletedGroup = archive.groups.contains { group in
            guard let sheetGroupID = sheet.groupID,
                  descendantIDs(of: group.id, groups: archive.groups).contains(sheetGroupID) else {
                return false
            }
            return groupIsComplete(group.id, archive: archive)
        }
        if (sheet.isComplete || belongsToCompletedGroup) && !isApproved {
            pendingConfirmation = .completedSheet(sheet)
        } else {
            selectedSheet = sheet
        }
    }

    private func currentGroupName(in archive: EmployeeVerificationArchive) -> String {
        archive.groups.first(where: { $0.id == currentGroupID })?.name ?? "Verifiche"
    }

    private func descendantIDs(of parent: String?, groups: [EmployeeVerificationGroup]) -> Set<String> {
        guard let parent else { return Set(groups.filter { $0.parentID == nil }.map(\.id)) }
        var result: Set<String> = [parent]
        var changed = true
        while changed {
            let previousCount = result.count
            result.formUnion(groups.filter { result.contains($0.parentID ?? "") }.map(\.id))
            changed = result.count != previousCount
        }
        return result
    }

    private func groupIsComplete(_ id: String, archive: EmployeeVerificationArchive) -> Bool {
        let ids = descendantIDs(of: id, groups: archive.groups)
        let sheets = archive.sheets.filter { ids.contains($0.groupID ?? "") }
        return !sheets.isEmpty && sheets.allSatisfy(\.isComplete)
    }
}

private enum EmployeeVerificationAlert: Identifiable {
    case completedGroup(EmployeeVerificationGroup)
    case completedSheet(EmployeeVerificationSheet)
    case completedGroups([String])

    var id: String {
        switch self {
        case .completedGroup(let group): "group-\(group.id)"
        case .completedSheet(let sheet): "sheet-\(sheet.id)"
        case .completedGroups(let names): "completed-\(names.joined(separator: "-"))"
        }
    }
}

private struct EmployeeVerificationEditor: View {
    @EnvironmentObject private var store: EmployeeAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: EmployeeVerificationSheet
    @State private var editingRow: Int?
    @State private var confirmDiscard = false
    @State private var rowsPage = 0
    let onSaved: (EmployeeVerificationSheet) -> Void

    private let originalSheet: EmployeeVerificationSheet
    private let rowsPerPage = 25

    init(sheet: EmployeeVerificationSheet, onSaved: @escaping (EmployeeVerificationSheet) -> Void) {
        _sheet = State(initialValue: sheet)
        originalSheet = sheet
        self.onSaved = onSaved
    }

    private var hasChanges: Bool { sheet != originalSheet }
    private var pageStart: Int { rowsPage * rowsPerPage }
    private var pageEnd: Int { min(pageStart + rowsPerPage, sheet.rows.count) }
    private var pageCount: Int { max(1, (sheet.rows.count + rowsPerPage - 1) / rowsPerPage) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Luogo", text: $sheet.place)
                    TextField("Quadro / pannello", text: $sheet.panel)
                    if let date = sheet.date { LabeledContent("Data tornata", value: date) }
                }
                Section("Riepilogo") {
                    LabeledContent("Verifiche", value: "\(sheet.checkCount)")
                    LabeledContent("Da verificare", value: "\(sheet.pendingCount)")
                    LabeledContent("NON OK", value: "\(sheet.failedCount)")
                    if sheet.rows.isEmpty {
                        Text("La scheda non contiene verifiche. Contatta l’ufficio.")
                            .font(.footnote).foregroundStyle(EmployeePalette.muted)
                    }
                }
                Section("Esiti · \(sheet.pendingCount) da verificare") {
                    ForEach(pageStart..<pageEnd, id: \.self) { index in
                        let row = sheet.rows[index]
                        if row.isDivider {
                            Text(row.description).font(.subheadline.bold()).foregroundStyle(EmployeePalette.accent)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(row.description).font(.subheadline.weight(.semibold))
                                Text([
                                    row.values["marca"]?.stringValue,
                                    row.values["npoli"]?.stringValue.map { "\($0) poli" },
                                    row.values["codice"]?.stringValue
                                ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(EmployeePalette.muted)
                                Button {
                                    editingRow = index
                                } label: {
                                    Label("Modifica dettagli", systemImage: "pencil")
                                        .font(.caption.weight(.semibold))
                                }
                                Picker("Esito", selection: Binding(
                                    get: { row.result },
                                    set: { sheet.rows[index].values["esito"] = .string($0) }
                                )) {
                                    Text("Da verificare").tag("")
                                    Text("OK").tag("OK")
                                    Text("NON OK").tag("NON OK")
                                }
                                .pickerStyle(.segmented)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if pageCount > 1 {
                        HStack {
                            Button("Precedenti") { rowsPage = max(0, rowsPage - 1) }
                                .disabled(rowsPage == 0)
                            Spacer()
                            Text("\(rowsPage + 1) / \(pageCount)")
                                .font(.caption).foregroundStyle(EmployeePalette.muted)
                            Spacer()
                            Button("Successive") { rowsPage = min(pageCount - 1, rowsPage + 1) }
                                .disabled(rowsPage + 1 >= pageCount)
                        }
                    }
                }
                if let error = store.errorMessage { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle(sheet.place.isEmpty ? "Scheda verifica" : sheet.place)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") {
                        if hasChanges { confirmDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.isSaving ? "Salvataggio…" : "Salva") {
                        Task {
                            if let saved = await store.saveVerification(sheet) {
                                sheet = saved
                                onSaved(saved)
                            }
                        }
                    }
                    .disabled(store.isSaving || !hasChanges)
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .sheet(item: Binding(
                get: { editingRow.map(EmployeeVerificationRowSelection.init(index:)) },
                set: { editingRow = $0?.index }
            )) { selection in
                EmployeeVerificationRowEditor(row: sheet.rows[selection.index]) { updatedRow in
                    sheet.rows[selection.index] = updatedRow
                }
            }
            .alert("Modifiche non salvate", isPresented: $confirmDiscard) {
                Button("Scarta modifiche", role: .destructive) { dismiss() }
                Button("Continua a compilare", role: .cancel) {}
            } message: {
                Text("Salva la scheda prima di uscire, oppure scarta le modifiche.")
            }
            .onChange(of: sheet.rows.count) { _, count in
                rowsPage = min(rowsPage, max(0, (count - 1) / rowsPerPage))
            }
        }
    }
}

private struct EmployeeVerificationRowSelection: Identifiable {
    let index: Int
    var id: Int { index }
}

private struct EmployeeVerificationRowEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var row: EmployeeVerificationRow
    @State private var customBrand: Bool
    @State private var validationMessage: String?
    let onApply: (EmployeeVerificationRow) -> Void

    private static let brands = [
        "ABB", "AVE", "BTicino", "Came", "Chint", "Eaton", "Finder", "Gewiss", "Hager",
        "Legrand", "Merlin Gerin", "MKS", "Nice", "SACE", "Sarel", "Schneider", "Siemens",
        "Urmet", "Vimar"
    ]

    init(row: EmployeeVerificationRow, onApply: @escaping (EmployeeVerificationRow) -> Void) {
        _row = State(initialValue: row)
        _customBrand = State(initialValue: row.values["marca"]?.stringValue.map { value in
            !value.isEmpty && !Self.brands.contains(value)
        } ?? false)
        self.onApply = onApply
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Dettagli") {
                    TextField("Ubicazione", text: valueBinding("ubicazione"))
                        .textInputAutocapitalization(.characters)
                    Picker("Marca", selection: Binding(
                        get: { customBrand ? "Altro" : row.values["marca"]?.stringValue ?? "" },
                        set: { selection in
                            customBrand = selection == "Altro"
                            setValue("marca", customBrand ? "" : selection)
                        }
                    )) {
                        Text("Non specificata").tag("")
                        ForEach(Self.brands, id: \.self) { Text($0).tag($0) }
                        Text("Altro").tag("Altro")
                    }
                    if customBrand {
                        TextField("Specifica marca", text: valueBinding("marca"))
                    }
                    TextField("Numero poli (1-6)", text: valueBinding("npoli"))
                        .keyboardType(.numberPad)
                    TextField("Codice", text: valueBinding("codice"))
                        .textInputAutocapitalization(.characters)
                }
                Section("Esito") {
                    Picker("Esito", selection: Binding(
                        get: { row.result },
                        set: { setValue("esito", $0) }
                    )) {
                        Text("Da verificare").tag("")
                        Text("OK").tag("OK")
                        Text("NON OK").tag("NON OK")
                    }
                    .pickerStyle(.segmented)
                    if !row.result.isEmpty {
                        Button("Annulla esito", role: .destructive) { setValue("esito", "") }
                    }
                }
                if let validationMessage {
                    Section { Text(validationMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Modifica verifica")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Applica") {
                        let brand = row.values["marca"]?.stringValue ?? ""
                        let poles = row.values["npoli"]?.stringValue ?? ""
                        if customBrand && brand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            validationMessage = "Specifica la marca oppure scegline una dall’elenco."
                        } else if !poles.isEmpty && !(Int(poles).map { (1...6).contains($0) } ?? false) {
                            validationMessage = "Numero poli: inserisci un valore da 1 a 6."
                        } else {
                            onApply(row)
                            dismiss()
                        }
                    }
                }
            }
        }
    }

    private func valueBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { row.values[key]?.stringValue ?? "" },
            set: { setValue(key, ["ubicazione", "codice"].contains(key) ? $0.uppercased() : $0) }
        )
    }

    private func setValue(_ key: String, _ value: String) {
        row.values[key] = .string(value)
        validationMessage = nil
    }
}

private extension EmployeeVerificationSheet {
    var checkCount: Int { rows.filter { !$0.isDivider }.count }
    var pendingCount: Int { rows.filter { !$0.isDivider && $0.result.isEmpty }.count }
    var failedCount: Int { rows.filter { !$0.isDivider && $0.result == "NON OK" }.count }
    var isComplete: Bool {
        let checks = rows.filter { !$0.isDivider }
        return !checks.isEmpty && checks.allSatisfy { ["OK", "NON OK"].contains($0.result) }
    }
}
