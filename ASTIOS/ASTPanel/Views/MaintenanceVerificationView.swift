import SwiftUI

struct MaintenanceVerificationView: View {
    let service: SupabaseService
    let profile: AdminProfile

    @State private var sheets: [AdminMaintenanceSheet] = []
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var editorRequest: MaintenanceEditorRequest?
    @State private var sheetToDelete: AdminMaintenanceSheet?

    private var filteredSheets: [AdminMaintenanceSheet] {
        guard !searchText.isEmpty else { return sheets }
        return sheets.filter {
            $0.cliente.localizedCaseInsensitiveContains(searchText) ||
            ($0.indirizzo ?? "").localizedCaseInsensitiveContains(searchText) ||
            ($0.idCentrale ?? "").localizedCaseInsensitiveContains(searchText)
        }
    }

    private var sheetsThisMonth: Int {
        let calendar = Calendar(identifier: .gregorian)
        return sheets.filter { sheet in
            guard let date = Self.dateFormatter.date(from: sheet.dataVerifica) else { return false }
            return calendar.isDate(date, equalTo: Date(), toGranularity: .month)
        }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ASTSectionHeading(
                    title: "Manutenzione Tecnoalarm",
                    subtitle: "Archivio e schede native per gli interventi sugli impianti."
                )

                HStack(spacing: 12) {
                    summaryCard(title: "Schede archiviate", value: "\(sheets.count)", color: ASTTheme.teal)
                    summaryCard(title: "Questo mese", value: "\(sheetsThisMonth)", color: ASTTheme.blue)
                }

                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(ASTTheme.muted)
                    TextField("Cerca cliente, indirizzo o centrale", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(ASTTheme.muted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(13)
                .background(.white, in: RoundedRectangle(cornerRadius: 14))

                HStack {
                    Text("Storico verifiche")
                        .font(.headline)
                        .foregroundStyle(ASTTheme.ink)
                    Spacer()
                    Button {
                        editorRequest = MaintenanceEditorRequest(sheet: nil)
                    } label: {
                        Label("Nuova scheda", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if isLoading {
                    ProgressView("Caricamento schede…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("Archivio non disponibile", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Riprova") { Task { await load() } }
                    }
                } else if filteredSheets.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Nessuna scheda salvata" : "Nessun risultato",
                        systemImage: "doc.text.magnifying glass",
                        description: Text("Le schede di manutenzione compariranno qui.")
                    )
                    .frame(minHeight: 160)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredSheets) { sheet in
                            sheetCard(sheet)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1050, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Manutenzione Tecnoalarm")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $editorRequest) { request in
            MaintenanceSheetEditor(
                sheet: request.sheet,
                profileID: profile.id,
                onSave: { id, payload in
                    try await service.saveMaintenanceSheet(id: id, payload: payload)
                    await load()
                },
                onDelete: { id in
                    try await service.deleteMaintenanceSheet(id: id)
                    await load()
                }
            )
        }
        .confirmationDialog(
            "Eliminare definitivamente questa scheda?",
            isPresented: Binding(
                get: { sheetToDelete != nil },
                set: { if !$0 { sheetToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Elimina scheda", role: .destructive) {
                guard let sheetToDelete else { return }
                Task { await delete(sheetToDelete) }
            }
        } message: {
            if let sheetToDelete {
                Text("\(sheetToDelete.cliente) · \(Self.displayDate(sheetToDelete.dataVerifica))")
            }
        }
    }

    private func summaryCard(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
            Text(value)
                .font(.title2.weight(.bold))
                .foregroundStyle(ASTTheme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
    }

    private func sheetCard(_ sheet: AdminMaintenanceSheet) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(sheet.cliente)
                    .font(.headline)
                    .foregroundStyle(ASTTheme.ink)
                    .lineLimit(2)
                Spacer()
                Text(Self.displayDate(sheet.dataVerifica))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ASTTheme.teal)
            }
            if let address = sheet.indirizzo, !address.isEmpty {
                Label(address, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .foregroundStyle(ASTTheme.muted)
            }
            if let panelID = sheet.idCentrale, !panelID.isEmpty {
                Label("Centrale: \(panelID)", systemImage: "number")
                    .font(.caption)
                    .foregroundStyle(ASTTheme.muted)
            }
            HStack {
                Label("\(sheet.controlli.filter { $0 }.count)/22 controlli", systemImage: "checklist")
                    .font(.caption)
                    .foregroundStyle(ASTTheme.muted)
                Spacer()
                Button("Modifica", systemImage: "pencil") {
                    editorRequest = MaintenanceEditorRequest(sheet: sheet)
                }
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    sheetToDelete = sheet
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Elimina scheda")
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            sheets = try await service.loadMaintenanceSheets()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ sheet: AdminMaintenanceSheet) async {
        defer { sheetToDelete = nil }
        do {
            try await service.deleteMaintenanceSheet(id: sheet.id)
            await load()
        } catch {
            errorMessage = "Eliminazione non riuscita: \(error.localizedDescription)"
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    private static func displayDate(_ value: String) -> String {
        guard let date = dateFormatter.date(from: value) else { return value }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

private struct MaintenanceEditorRequest: Identifiable {
    let id = UUID()
    let sheet: AdminMaintenanceSheet?
}

private struct MaintenanceSheetEditor: View {
    let sheet: AdminMaintenanceSheet?
    let profileID: UUID
    let onSave: (UUID?, AdminMaintenanceSheetPayload) async throws -> Void
    let onDelete: (UUID) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var customer: String
    @State private var address: String
    @State private var panelID: String
    @State private var activities: MaintenanceActivities
    @State private var checks: [Bool]
    @State private var customLabels: [String]
    @State private var measurements: [MaintenanceMeasure]
    @State private var notes: String
    @State private var gsmLevel: String
    @State private var operatorName: String
    @State private var firmware: String
    @State private var placeDate: String
    @State private var customerSignature: String
    @State private var verificationDate: Date
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showingDeleteConfirmation = false

    private let checkNames = [
        "Verifica anomalie", "Controllo orologio", "Controllo batteria centrale",
        "Controllo batteria moduli alimentati", "Controllo batteria sirene",
        "Controllo batteria Tecnocell", "Controllo batteria rivelatori",
        "Controllo alimentazione centrale", "Controllo alimentazione sirena",
        "Controllo alimentazione Tecnocell", "Controllo alimentazione dispositivi",
        "Controllo alimentazioni rivelatori", "Connessione servizio TCS",
        "Livello segnale GSM", "Test funzionamento comunicatori", "Pulizia sensori",
        "Aggiornamento firmware", "Controllo zone", "Test funzionamento sirene",
        "PSNT network type"
    ]

    init(
        sheet: AdminMaintenanceSheet?,
        profileID: UUID,
        onSave: @escaping (UUID?, AdminMaintenanceSheetPayload) async throws -> Void,
        onDelete: @escaping (UUID) async throws -> Void
    ) {
        self.sheet = sheet
        self.profileID = profileID
        self.onSave = onSave
        self.onDelete = onDelete
        _customer = State(initialValue: sheet?.cliente ?? "")
        _address = State(initialValue: sheet?.indirizzo ?? "")
        _panelID = State(initialValue: sheet?.idCentrale ?? "")
        _activities = State(initialValue: sheet?.attivita ?? MaintenanceActivities())
        let savedChecks = sheet?.controlli ?? []
        _checks = State(initialValue: Array(savedChecks.prefix(22)) + Array(repeating: false, count: max(0, 22 - savedChecks.count)))
        var labels = Array(repeating: "", count: 2)
        for item in sheet?.controlliTesto ?? [] where (20..<22).contains(item.index) {
            labels[item.index - 20] = item.label
        }
        _customLabels = State(initialValue: labels)
        let savedMeasurements = sheet?.misure ?? []
        _measurements = State(initialValue: savedMeasurements.isEmpty ? Self.defaultMeasurements : savedMeasurements)
        _notes = State(initialValue: sheet?.note ?? "")
        _gsmLevel = State(initialValue: sheet?.livelloGsm ?? "")
        _operatorName = State(initialValue: sheet?.operatore ?? "")
        _firmware = State(initialValue: sheet?.versioneFirmware ?? "")
        _placeDate = State(initialValue: sheet?.luogoData ?? Self.defaultPlaceDate)
        _customerSignature = State(initialValue: sheet?.clienteFirma ?? "")
        _verificationDate = State(initialValue: Self.dateFormatter.date(from: sheet?.dataVerifica ?? "") ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Impianto") {
                    TextField("Cliente *", text: $customer)
                    TextField("Indirizzo", text: $address)
                    TextField("ID Centrale", text: $panelID)
                    DatePicker("Data verifica", selection: $verificationDate, displayedComponents: .date)
                }

                Section("Attività") {
                    Toggle("Manutenzione in loco", isOn: $activities.inLoco)
                    Toggle("In loco · Ordinaria", isOn: $activities.inLocoOrdinaria)
                    Toggle("In loco · Straordinaria", isOn: $activities.inLocoStraordinaria)
                    Toggle("Manutenzione remota", isOn: $activities.remota)
                    Toggle("Remota · Ordinaria", isOn: $activities.remotaOrdinaria)
                    Toggle("Remota · Straordinaria", isOn: $activities.remotaStraordinaria)
                    Toggle("Intervento in garanzia", isOn: $activities.garanzia)
                }

                Section("Controlli") {
                    ForEach(0..<22, id: \.self) { index in
                        if index < checkNames.count {
                            Toggle(checkNames[index], isOn: $checks[index])
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                TextField("Controllo personalizzato \(index - 19)", text: $customLabels[index - 20])
                                Toggle("Verificato", isOn: $checks[index])
                            }
                        }
                    }
                }

                Section("Misure elettriche · Volt") {
                    ForEach(measurements.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Dispositivo", text: $measurements[index].name)
                                .font(.headline)
                            HStack {
                                TextField("Alimentazione", text: $measurements[index].supply)
                                    .keyboardType(.decimalPad)
                                TextField("Batteria", text: $measurements[index].battery)
                                    .keyboardType(.decimalPad)
                                TextField("Disalimentata", text: $measurements[index].disconnected)
                                    .keyboardType(.decimalPad)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    Button("Aggiungi misura", systemImage: "plus") {
                        measurements.append(MaintenanceMeasure(name: "", supply: "", battery: "", disconnected: ""))
                    }
                    if measurements.count > 0 {
                        Button("Rimuovi ultima misura", systemImage: "minus", role: .destructive) {
                            measurements.removeLast()
                        }
                    }
                }

                Section("Rapporto") {
                    TextField("Note", text: $notes, axis: .vertical)
                        .lineLimit(3...7)
                    TextField("Segnale GSM", text: $gsmLevel)
                    TextField("Operatore telefonico", text: $operatorName)
                    TextField("Versione firmware", text: $firmware)
                    TextField("Luogo e data", text: $placeDate)
                    TextField("Cliente / firma", text: $customerSignature)
                }

                if let errorMessage {
                    Section("Errore") {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }

                if sheet != nil {
                    Section {
                        Button("Elimina scheda", systemImage: "trash", role: .destructive) {
                            showingDeleteConfirmation = true
                        }
                    }
                }
            }
            .navigationTitle(sheet == nil ? "Nuova scheda" : "Modifica scheda")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Salvataggio…" : "Salva") {
                        Task { await save() }
                    }
                    .disabled(isSaving || customer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Eliminare definitivamente questa scheda?", isPresented: $showingDeleteConfirmation, titleVisibility: .visible) {
                Button("Elimina scheda", role: .destructive) {
                    Task { await delete() }
                }
            }
        }
        .frame(minWidth: 560, minHeight: 650)
    }

    private func save() async {
        let customerName = customer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !customerName.isEmpty else {
            errorMessage = "Inserisci il cliente."
            return
        }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        let payload = AdminMaintenanceSheetPayload(
            cliente: customerName,
            indirizzo: address.trimmingCharacters(in: .whitespacesAndNewlines),
            idCentrale: panelID.trimmingCharacters(in: .whitespacesAndNewlines),
            attivita: activities,
            controlli: checks,
            controlliTesto: (0..<2).map { index in
                MaintenanceCustomCheck(index: index + 20, label: customLabels[index].trimmingCharacters(in: .whitespacesAndNewlines))
            },
            misure: measurements,
            note: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            livelloGsm: gsmLevel.trimmingCharacters(in: .whitespacesAndNewlines),
            operatore: operatorName.trimmingCharacters(in: .whitespacesAndNewlines),
            versioneFirmware: firmware.trimmingCharacters(in: .whitespacesAndNewlines),
            luogoData: placeDate.trimmingCharacters(in: .whitespacesAndNewlines),
            clienteFirma: customerSignature.trimmingCharacters(in: .whitespacesAndNewlines),
            dataVerifica: Self.dateFormatter.string(from: verificationDate),
            createdBy: profileID
        )
        do {
            try await onSave(sheet?.id, payload)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete() async {
        guard let sheet else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await onDelete(sheet.id)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static let defaultMeasurements = [
        "Centrale", "Sirena 1", "Sirena 2", "", "", ""
    ].map { MaintenanceMeasure(name: $0, supply: "", battery: "", disconnected: "") }

    private static var defaultPlaceDate: String {
        "Caluso, \(Date.now.formatted(date: .numeric, time: .omitted))"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()
}
