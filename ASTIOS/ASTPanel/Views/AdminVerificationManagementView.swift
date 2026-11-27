import SwiftUI

struct AdminVerificationManagementView: View {
    let sector: String
    let service: SupabaseService
    let profile: AdminProfile

    @State private var records: [AdminVerification] = []
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var editorRequest: VerificationEditorRequest?
    @State private var recordToDelete: AdminVerification?

    private var title: String {
        "Verifiche \(sector.capitalized)"
    }

    private var visibleRecords: [AdminVerification] {
        guard !searchText.isEmpty else { return records }
        return records.filter { record in
            [
                record.luogoNome, record.piano, record.ubicazione,
                record.marcaNPoli, record.codice, record.note
            ]
            .compactMap { $0 }
            .contains { $0.localizedCaseInsensitiveContains(searchText) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ASTSectionHeading(
                    title: title,
                    subtitle: "Archivio delle verifiche periodiche di settore."
                )

                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(ASTTheme.muted)
                    TextField("Cerca luogo, piano, ubicazione o codice", text: $searchText)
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
                    Text("\(records.count) verifiche archiviate")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.muted)
                    Spacer()
                    Button {
                        editorRequest = VerificationEditorRequest(record: nil)
                    } label: {
                        Label("Nuova verifica", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if isLoading {
                    ProgressView("Caricamento verifiche…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("Archivio non disponibile", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Riprova") { Task { await load() } }
                    }
                } else if visibleRecords.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Nessuna verifica registrata" : "Nessun risultato",
                        systemImage: "checkmark.shield",
                        description: Text("Le verifiche di questo settore compariranno qui.")
                    )
                    .frame(minHeight: 160)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(visibleRecords) { record in
                            verificationCard(record)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1050, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $editorRequest) { request in
            VerificationEditor(
                sector: sector,
                record: request.record,
                service: service,
                profileID: profile.id,
                onSave: { id, values in
                    try await service.saveVerification(id: id, values: values)
                    await load()
                }
            )
        }
        .confirmationDialog(
            "Eliminare definitivamente questa verifica?",
            isPresented: Binding(
                get: { recordToDelete != nil },
                set: { if !$0 { recordToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Elimina verifica", role: .destructive) {
                guard let recordToDelete else { return }
                Task { await delete(recordToDelete) }
            }
        } message: {
            Text(recordToDelete?.luogoNome ?? "La verifica selezionata verrà eliminata.")
        }
    }

    private func verificationCard(_ record: AdminVerification) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(record.luogoNome?.isEmpty == false ? record.luogoNome! : "Luogo non specificato")
                    .font(.headline)
                    .foregroundStyle(ASTTheme.ink)
                Spacer()
                Text(record.esito.replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(record.esito == "conforme" ? .green : .orange)
            }
            Text([
                record.tipoVerifica.capitalized,
                record.dataVerifica.map(Self.displayDate) ?? "Data non indicata"
            ].joined(separator: " · "))
            .font(.subheadline)
            .foregroundStyle(ASTTheme.muted)
            let details = [record.piano, record.ubicazione, record.marcaNPoli, record.codice]
                .compactMap({ $0 })
                .filter({ !$0.isEmpty })
                .joined(separator: " · ")
            if !details.isEmpty {
                Text(details)
                    .font(.caption)
                    .foregroundStyle(ASTTheme.muted)
            }
            HStack {
                Spacer()
                Button("Modifica", systemImage: "pencil") {
                    editorRequest = VerificationEditorRequest(record: record)
                }
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    recordToDelete = record
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Elimina verifica")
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
            records = try await service.loadVerifications(for: sector)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ record: AdminVerification) async {
        defer { recordToDelete = nil }
        do {
            try await service.deleteVerification(id: record.id)
            await load()
        } catch {
            errorMessage = "Eliminazione non riuscita: \(error.localizedDescription)"
        }
    }

    private static func displayDate(_ value: String) -> String {
        guard let date = dateFormatter.date(from: value) else { return value }
        return date.formatted(date: .abbreviated, time: .omitted)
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

private struct VerificationEditorRequest: Identifiable {
    let id = UUID()
    let record: AdminVerification?
}

private struct VerificationEditor: View {
    let sector: String
    let record: AdminVerification?
    let service: SupabaseService
    let profileID: UUID
    let onSave: (UUID?, [String: Any]) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var clients: [AdminClient] = []
    @State private var clientLoadError: String?
    @State private var clientID: String
    @State private var locationName: String
    @State private var inspectionType: String
    @State private var floor: String
    @State private var location: String
    @State private var poles: String
    @State private var code: String
    @State private var outcome: String
    @State private var notes: String
    @State private var verificationDate: Date
    @State private var hasNextDate: Bool
    @State private var nextDate: Date
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(
        sector: String,
        record: AdminVerification?,
        service: SupabaseService,
        profileID: UUID,
        onSave: @escaping (UUID?, [String: Any]) async throws -> Void
    ) {
        self.sector = sector
        self.record = record
        self.service = service
        self.profileID = profileID
        self.onSave = onSave
        _clientID = State(initialValue: record?.clienteID?.uuidString ?? "")
        _locationName = State(initialValue: record?.luogoNome ?? "")
        _inspectionType = State(initialValue: record?.tipoVerifica ?? "semestrale")
        _floor = State(initialValue: record?.piano ?? "")
        _location = State(initialValue: record?.ubicazione ?? "")
        _poles = State(initialValue: record?.marcaNPoli ?? "")
        _code = State(initialValue: record?.codice ?? "")
        _outcome = State(initialValue: record?.esito ?? "conforme")
        _notes = State(initialValue: record?.note ?? "")
        let initialDate = Self.dateFormatter.date(from: record?.dataVerifica ?? "") ?? Date()
        _verificationDate = State(initialValue: initialDate)
        let initialNextDate = Self.dateFormatter.date(from: record?.dataProssima ?? "") ?? Date()
        _hasNextDate = State(initialValue: record?.dataProssima != nil)
        _nextDate = State(initialValue: initialNextDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Luogo e periodo") {
                    Picker("Cliente collegato", selection: $clientID) {
                        Text("Nessun cliente").tag("")
                        ForEach(clients) { client in
                            Text(client.ragioneSociale).tag(client.id.uuidString)
                        }
                    }
                    TextField("Nome luogo / cliente", text: $locationName)
                    Picker("Tipo verifica", selection: $inspectionType) {
                        Text("Semestrale").tag("semestrale")
                        Text("Annuale").tag("annuale")
                    }
                    DatePicker("Data verifica", selection: $verificationDate, displayedComponents: .date)
                    Toggle("Imposta prossima verifica", isOn: $hasNextDate)
                    if hasNextDate {
                        DatePicker("Prossima verifica", selection: $nextDate, displayedComponents: .date)
                    }
                }

                Section("Ubicazione e dispositivo") {
                    TextField("Piano", text: $floor)
                    TextField("Ubicazione", text: $location)
                    TextField("Marca / numero poli", text: $poles)
                    TextField("Codice", text: $code)
                }

                Section("Esito") {
                    Picker("Esito", selection: $outcome) {
                        Text("Conforme").tag("conforme")
                        Text("Non conforme").tag("non_conforme")
                        Text("Condizionato").tag("condizionato")
                    }
                    TextField("Note", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }

                if let clientLoadError {
                    Section("Clienti non disponibili") {
                        Text(clientLoadError).foregroundStyle(.orange)
                        TextField("Nome luogo / cliente", text: $locationName)
                    }
                }
                if let errorMessage {
                    Section("Errore") {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(record == nil ? "Nuova verifica" : "Modifica verifica")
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
                    .disabled(isSaving)
                }
            }
            .task { await loadClients() }
        }
        .frame(minWidth: 540, minHeight: 600)
    }

    private func loadClients() async {
        do {
            clients = try await service.loadClients()
        } catch {
            clientLoadError = error.localizedDescription
        }
    }

    private func save() async {
        guard !hasNextDate || nextDate >= verificationDate else {
            errorMessage = "La prossima verifica non può precedere quella corrente."
            return
        }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        let selectedClient = clients.first { $0.id.uuidString == clientID }
        let name = locationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: Any] = [
            "tipo_verifica": inspectionType,
            "settore": sector,
            "cliente_id": selectedClient?.id.uuidString as Any? ?? NSNull(),
            "luogo_nome": name.isEmpty ? (selectedClient?.ragioneSociale as Any? ?? NSNull()) : name,
            "data_verifica": Self.dateFormatter.string(from: verificationDate),
            "piano": floor.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "ubicazione": location.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "marca_n_poli": poles.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "codice": code.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "esito": outcome,
            "data_prossima": hasNextDate ? Self.dateFormatter.string(from: nextDate) : NSNull(),
            "note": notes.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "created_by": profileID.uuidString
        ]
        do {
            try await onSave(record?.id, payload)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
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
}

private extension String {
    var nullable: Any {
        isEmpty ? NSNull() : self
    }
}
