import SwiftUI

struct VehicleManagementView: View {
    let service: SupabaseService
    let profile: AdminProfile

    @State private var vehicles: [AdminVehicle] = []
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var editorRequest: VehicleEditorRequest?
    @State private var selectedVehicle: AdminVehicle?

    private var filteredVehicles: [AdminVehicle] {
        guard !searchText.isEmpty else { return vehicles }
        return vehicles.filter {
            [$0.nome, $0.targa, $0.tipo, $0.marca, $0.modello, $0.aziendaNoleggio]
                .compactMap { $0 }
                .contains { $0.localizedCaseInsensitiveContains(searchText) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ASTSectionHeading(
                    title: "Mezzi",
                    subtitle: "Anagrafica, proprietà e dati di noleggio dei veicoli."
                )
                WarehouseNotice(
                    text: "È possibile creare e modificare la scheda anagrafica del mezzo. Le assegnazioni sono consultabili nello storico; non sono modificabili qui per evitare conflitti con le prenotazioni attive."
                )

                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(ASTTheme.muted)
                    TextField("Cerca mezzo, targa, marca o modello", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(ASTTheme.muted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(13)
                .background(.white, in: RoundedRectangle(cornerRadius: 14))

                HStack {
                    Text("\(vehicles.count) mezzi registrati")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.muted)
                    Spacer()
                    Button {
                        editorRequest = VehicleEditorRequest(vehicle: nil)
                    } label: {
                        Label("Nuovo mezzo", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if isLoading {
                    ProgressView("Caricamento mezzi…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("Dati non disponibili", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Riprova") { Task { await load() } }
                    }
                } else if filteredVehicles.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Nessun mezzo registrato" : "Nessun risultato",
                        systemImage: "car",
                        description: Text("Aggiungi un mezzo o modifica la ricerca.")
                    )
                    .frame(minHeight: 160)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredVehicles) { vehicle in
                            vehicleCard(vehicle)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1050, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Mezzi")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $editorRequest) { request in
            VehicleEditor(
                vehicle: request.vehicle,
                profileID: profile.id,
                onSave: { id, values in
                    try await service.saveVehicle(id: id, values: values)
                    await load()
                }
            )
        }
        .sheet(item: $selectedVehicle) { vehicle in
            VehicleDetailsSheet(vehicle: vehicle, service: service)
        }
    }

    private func vehicleCard(_ vehicle: AdminVehicle) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(vehicle.nome)
                    .font(.headline)
                    .foregroundStyle(ASTTheme.ink)
                Spacer()
                Text(vehicle.stato.replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(vehicle.stato == "disponibile" ? .green : .orange)
            }
            HStack(spacing: 12) {
                Label(vehicle.targa, systemImage: "number")
                Text([vehicle.marca, vehicle.modello].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " "))
            }
            .font(.subheadline)
            .foregroundStyle(ASTTheme.muted)
            HStack {
                Text("\(vehicle.tipo.capitalized) · \(vehicle.proprieta.capitalized)")
                    .font(.caption)
                    .foregroundStyle(ASTTheme.muted)
                Spacer()
                Button("Storico", systemImage: "clock.arrow.circlepath") {
                    selectedVehicle = vehicle
                }
                .buttonStyle(.bordered)
                Button("Modifica", systemImage: "pencil") {
                    editorRequest = VehicleEditorRequest(vehicle: vehicle)
                }
                .buttonStyle(.bordered)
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
            vehicles = try await service.loadVehicles()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct VehicleEditorRequest: Identifiable {
    let id = UUID()
    let vehicle: AdminVehicle?
}

private struct VehicleEditor: View {
    let vehicle: AdminVehicle?
    let profileID: UUID
    let onSave: (UUID?, [String: Any]) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var plate: String
    @State private var type: String
    @State private var brand: String
    @State private var model: String
    @State private var ownership: String
    @State private var startLease: Date
    @State private var endLease: Date
    @State private var rentalCompany: String
    @State private var dailyCost: String
    @State private var rentalNotes: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(
        vehicle: AdminVehicle?,
        profileID: UUID,
        onSave: @escaping (UUID?, [String: Any]) async throws -> Void
    ) {
        self.vehicle = vehicle
        self.profileID = profileID
        self.onSave = onSave
        _name = State(initialValue: vehicle?.nome ?? "")
        _plate = State(initialValue: vehicle?.targa ?? "")
        _type = State(initialValue: vehicle?.tipo ?? "furgone")
        _brand = State(initialValue: vehicle?.marca ?? "")
        _model = State(initialValue: vehicle?.modello ?? "")
        _ownership = State(initialValue: vehicle?.proprieta ?? "aziendale")
        _startLease = State(initialValue: Self.dateFormatter.date(from: vehicle?.dataInizioNoleggio ?? "") ?? Date())
        _endLease = State(initialValue: Self.dateFormatter.date(from: vehicle?.dataFineNoleggio ?? "") ?? Date())
        _rentalCompany = State(initialValue: vehicle?.aziendaNoleggio ?? "")
        _dailyCost = State(initialValue: vehicle?.costoGiornaliero.map { String($0) } ?? "")
        _rentalNotes = State(initialValue: vehicle?.noteNoleggio ?? "")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ASTModalHeader(
                    title: vehicle == nil ? "Nuovo Mezzo" : "Modifica Mezzo",
                    subtitle: "Anagrafica e proprietà del veicolo",
                    symbol: "car",
                    onClose: { dismiss() }
                )

                ScrollView {
                    VStack(spacing: 12) {
                        ASTTintedSectionCard(
                            title: "Dati mezzo",
                            symbol: "car.side",
                            tint: Color(red: 0.16, green: 0.40, blue: 0.82),
                            background: Color(red: 0.92, green: 0.95, blue: 1)
                        ) {
                            vehicleField("Nome mezzo *", text: $name)
                            HStack(spacing: 10) {
                                vehicleField("Targa *", text: $plate)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                vehicleField("Tipo (furgone, auto…)", text: $type)
                            }
                            HStack(spacing: 10) {
                                vehicleField("Marca", text: $brand)
                                vehicleField("Modello", text: $model)
                            }
                            Text("Proprietà")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ASTTheme.muted)
                            HStack(spacing: 10) {
                                ownershipOption("Aziendale", value: "aziendale", symbol: "building.2")
                                ownershipOption("A noleggio", value: "noleggio", symbol: "key.horizontal")
                            }
                            if let vehicle {
                                HStack(spacing: 8) {
                                    Image(systemName: vehicle.stato == "disponibile" ? "checkmark.circle.fill" : "car.side.fill")
                                    Text("Stato operativo: \(vehicle.stato.replacingOccurrences(of: "_", with: " ").capitalized)")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(vehicle.stato == "disponibile" ? .green : .orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(11)
                                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                Text("Lo stato operativo viene aggiornato dal flusso di assegnazione e non si modifica dall’anagrafica.")
                                    .font(.caption)
                                    .foregroundStyle(ASTTheme.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }

                        if ownership == "noleggio" {
                            ASTTintedSectionCard(
                                title: "Dati noleggio",
                                symbol: "key.horizontal",
                                tint: Color(red: 0.48, green: 0.27, blue: 0.72),
                                background: Color(red: 0.96, green: 0.93, blue: 1)
                            ) {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Inizio noleggio").font(.caption.weight(.semibold)).foregroundStyle(ASTTheme.muted)
                                        DatePicker("Inizio noleggio", selection: $startLease, displayedComponents: .date)
                                            .labelsHidden()
                                    }
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Fine noleggio").font(.caption.weight(.semibold)).foregroundStyle(ASTTheme.muted)
                                        DatePicker("Fine noleggio", selection: $endLease, displayedComponents: .date)
                                            .labelsHidden()
                                    }
                                }
                                vehicleField("Società di noleggio", text: $rentalCompany)
                                HStack(spacing: 10) {
                                    vehicleField("Costo giornaliero", text: $dailyCost)
                                        .keyboardType(.decimalPad)
                                    Text("€/giorno")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(ASTTheme.muted)
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Note noleggio").font(.caption.weight(.semibold)).foregroundStyle(ASTTheme.muted)
                                    TextField("Aggiungi note", text: $rentalNotes, axis: .vertical)
                                        .lineLimit(2...5)
                                        .padding(11)
                                        .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
                                }
                            }
                        }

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

                HStack(spacing: 12) {
                    Button("Annulla") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.muted)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .disabled(isSaving)
                    Spacer()
                    Button {
                        Task { await save() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSaving { ProgressView().tint(.white) }
                            else { Label("Salva mezzo", systemImage: "checkmark") }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.48, blue: 0.33), Color(red: 0.08, green: 0.62, blue: 0.48)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(isSaving)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(.white)
                .overlay(alignment: .top) { ASTTheme.border.frame(height: 1) }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(18)
    }

    private func vehicleField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .padding(11)
            .background(.white, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
    }

    private func ownershipOption(_ title: String, value: String, symbol: String) -> some View {
        let selected = ownership == value
        return Button {
            ownership = value
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                Text(title).font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark.circle.fill") }
            }
            .foregroundStyle(selected ? .white : ASTTheme.ink)
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected
                    ? LinearGradient(colors: [Color(red: 0.16, green: 0.40, blue: 0.82), Color(red: 0.38, green: 0.28, blue: 0.76)], startPoint: .leading, endPoint: .trailing)
                    : LinearGradient(colors: [.white, .white], startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected ? .clear : ASTTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func save() async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPlate = plate.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmedName.isEmpty, !trimmedPlate.isEmpty, !type.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Nome, targa e tipo sono obbligatori."
            return
        }
        let cost: Double?
        if ownership == "noleggio", !dailyCost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let parsed = Double(dailyCost.replacingOccurrences(of: ",", with: ".")), parsed >= 0, parsed.isFinite else {
                errorMessage = "Il costo giornaliero deve essere un importo numerico non negativo."
                return
            }
            cost = parsed
            guard endLease >= startLease else {
                errorMessage = "La fine del noleggio non può precedere l’inizio."
                return
            }
        } else {
            cost = nil
        }

        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        var values: [String: Any] = [
            "nome": trimmedName,
            "targa": trimmedPlate,
            "tipo": type.trimmingCharacters(in: .whitespacesAndNewlines),
            "marca": brand.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "modello": model.trimmingCharacters(in: .whitespacesAndNewlines).nullable,
            "proprieta": ownership,
            "data_inizio_noleggio": ownership == "noleggio" ? Self.dateFormatter.string(from: startLease) : NSNull(),
            "data_fine_noleggio": ownership == "noleggio" ? Self.dateFormatter.string(from: endLease) : NSNull(),
            "azienda_noleggio": ownership == "noleggio" ? rentalCompany.trimmingCharacters(in: .whitespacesAndNewlines).nullable : NSNull(),
            "costo_giornaliero": cost as Any? ?? NSNull(),
            "note_noleggio": ownership == "noleggio" ? rentalNotes.trimmingCharacters(in: .whitespacesAndNewlines).nullable : NSNull()
        ]
        if vehicle == nil {
            values["stato"] = "disponibile"
            values["created_by"] = profileID.uuidString
        }
        do {
            try await onSave(vehicle?.id, values)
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

private struct VehicleDetailsSheet: View {
    let vehicle: AdminVehicle
    let service: SupabaseService

    @Environment(\.dismiss) private var dismiss
    @State private var assignments: [WarehouseRecord] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Mezzo") {
                    LabeledContent("Nome", value: vehicle.nome)
                    LabeledContent("Targa", value: vehicle.targa)
                    LabeledContent("Tipo", value: vehicle.tipo)
                    LabeledContent("Proprietà", value: vehicle.proprieta == "noleggio" ? "A noleggio" : "Aziendale")
                    LabeledContent("Stato", value: vehicle.stato)
                }
                Section("Storico assegnazioni") {
                    if isLoading {
                        ProgressView("Caricamento…")
                    } else if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    } else if assignments.isEmpty {
                        ContentUnavailableView("Nessuna assegnazione", systemImage: "person.crop.rectangle")
                    } else {
                        ForEach(assignments) { assignment in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(assignment.value("destinazione", "data_inizio") ?? "Assegnazione")
                                    .font(.headline)
                                Text(assignment.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(ASTTheme.muted)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Dettaglio mezzo")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Chiudi") { dismiss() }
                }
            }
            .task { await loadAssignments() }
        }
    }

    private func loadAssignments() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            assignments = try await service.loadWarehouseRecords(
                from: "vehicle_assignments",
                filters: ["vehicle_id": vehicle.id.uuidString],
                orderBy: "data_inizio"
            ).map(WarehouseRecord.init)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension String {
    var nullable: Any {
        isEmpty ? NSNull() : self
    }
}
