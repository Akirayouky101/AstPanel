import SwiftUI

struct WarehouseDamageView: View {
    let service: SupabaseService
    let profile: AdminProfile

    @State private var damages: [WarehouseRecord] = []
    @State private var tasks: [WarehouseRecord] = []
    @State private var products: [WarehouseRecord] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var saveError: String?
    @State private var savedMessage: String?
    @State private var searchText = ""
    @State private var stateFilter = "Tutti"
    @State private var selectedDamage: WarehouseRecord?
    @State private var showingForm = false

    @State private var selectedTaskID = ""
    @State private var selectedProductID = ""
    @State private var quantity = "1"
    @State private var cause = "errore_installazione"
    @State private var description = ""
    @State private var dynamics = ""
    @State private var damageDate = Date()
    @State private var isSaving = false

    private let causes: [(String, String)] = [
        ("errore_installazione", "Errore installazione"),
        ("collegamento_errato", "Collegamento errato"),
        ("urto_caduta", "Urto o caduta"),
        ("sovratensione", "Sovratensione"),
        ("uso_improprio", "Uso improprio"),
        ("difetto_rilevato", "Difetto rilevato"),
        ("altro", "Altro")
    ]

    private var selectedProduct: WarehouseRecord? {
        products.first { $0.id == selectedProductID }
    }

    private var selectedProductStock: Double? {
        selectedProduct?.fields["giacenza"].flatMap(Double.init)
    }

    private var numericQuantity: Int? {
        Int(quantity.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var availableDamages: [WarehouseRecord] {
        damages.filter { record in
            let matchesState = stateFilter == "Tutti" || record.fields["stato"] == stateFilter
            let matchesText = searchText.isEmpty ||
                record.fields.values.contains { $0.localizedCaseInsensitiveContains(searchText) }
            return matchesState && matchesText
        }
    }

    private var damageStates: [String] {
        ["Tutti"] + Array(Set(damages.compactMap { $0.fields["stato"] })).sorted()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ASTSectionHeading(
                    title: "Danni Lavorazione",
                    subtitle: "Registrazione danni, controllo disponibilità e storico."
                )

                WarehouseNotice(
                    text: "La registrazione invia un singolo INSERT: il trigger SQL registra il movimento e scala la giacenza nella stessa transazione, bloccando quantità insufficienti. Il modulo non modifica né annulla danni esistenti."
                )

                HStack {
                    TextField("Cerca danno, prodotto o lavorazione", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .padding(13)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(ASTTheme.muted)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 12)
                    }
                }
                .background(.white, in: RoundedRectangle(cornerRadius: 14))

                if damageStates.count > 1 {
                    Picker("Stato", selection: $stateFilter) {
                        ForEach(damageStates, id: \.self) { state in
                            Text(state == "Tutti" ? "Tutti gli stati" : state.capitalized)
                                .tag(state)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                HStack {
                    Text("Storico danni")
                        .font(.headline)
                        .foregroundStyle(ASTTheme.ink)
                    Spacer()
                    Button {
                        showingForm = true
                        saveError = nil
                    } label: {
                        Label("Registra danno", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isLoading || tasks.isEmpty || products.isEmpty)
                }

                if isLoading {
                    ProgressView("Caricamento dati…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("Dati non disponibili", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Riprova") { Task { await load() } }
                    }
                } else if availableDamages.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Nessun danno registrato" : "Nessun risultato",
                        systemImage: "checkmark.shield",
                        description: Text("I record visibili compariranno qui.")
                    )
                    .frame(minHeight: 150)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(availableDamages) { damage in
                            Button { selectedDamage = damage } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(damage.value("descrizione", "codice") ?? "Componente")
                                            .font(.headline)
                                            .foregroundStyle(ASTTheme.ink)
                                        Spacer()
                                        Text(damage.value("stato")?.capitalized ?? "—")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color.orange)
                                    }
                                    Text("Quantità: \(damage.value("quantita") ?? "—") · \(damage.value("causa") ?? "—")")
                                        .font(.subheadline)
                                        .foregroundStyle(ASTTheme.muted)
                                    Text("Data: \(damage.value("data_danno") ?? "—")")
                                        .font(.caption)
                                        .foregroundStyle(ASTTheme.muted)
                                }
                                .padding(15)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.white, in: RoundedRectangle(cornerRadius: 15))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1050, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Danni Lavorazione")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $showingForm) { damageForm }
        .sheet(item: $selectedDamage) { damage in
            NavigationStack {
                List {
                    Section("Danno") {
                        ForEach(damage.fields.keys.sorted(), id: \.self) { key in
                            if let value = damage.fields[key] {
                                LabeledContent(key.replacingOccurrences(of: "_", with: " ").capitalized, value: value)
                            }
                        }
                    }
                }
                .navigationTitle("Dettaglio danno")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Chiudi") { selectedDamage = nil }
                    }
                }
            }
        }
        .alert("Danno registrato", isPresented: Binding(
            get: { savedMessage != nil },
            set: { if !$0 { savedMessage = nil } }
        )) {
            Button("OK") { savedMessage = nil }
        } message: {
            Text(savedMessage ?? "")
        }
    }

    private var damageForm: some View {
        NavigationStack {
            Form {
                Section("Riferimenti") {
                    Picker("Lavorazione", selection: $selectedTaskID) {
                        Text("Seleziona lavorazione").tag("")
                        ForEach(tasks) { task in
                            Text(task.value("titolo", "codice_lavorazione") ?? "Lavorazione")
                                .tag(task.id)
                        }
                    }
                    Picker("Prodotto", selection: $selectedProductID) {
                        Text("Seleziona prodotto").tag("")
                        ForEach(products) { product in
                            Text(product.value("nome", "codice") ?? "Prodotto")
                                .tag(product.id)
                        }
                    }
                    if let selectedProduct {
                        LabeledContent(
                            "Giacenza disponibile",
                            value: "\(selectedProductStock.map { $0.formatted() } ?? "Non disponibile") \(selectedProduct.value("unita_misura") ?? "pz")"
                        )
                    }
                }

                Section("Dettagli danno") {
                    TextField("Quantità intera", text: $quantity)
                        .keyboardType(.numberPad)
                    Picker("Causa", selection: $cause) {
                        ForEach(causes, id: \.0) { value, label in
                            Text(label).tag(value)
                        }
                    }
                    TextField("Descrizione", text: $description)
                    TextField("Dinamica / note", text: $dynamics, axis: .vertical)
                        .lineLimit(3...6)
                    DatePicker("Data danno", selection: $damageDate, displayedComponents: .date)
                }

                if selectedProductStock == nil {
                    Section {
                        Text("Registrazione bloccata: il prodotto non espone il campo giacenza richiesto dal trigger SQL.")
                            .foregroundStyle(.orange)
                    }
                }
                if let saveError {
                    Section("Errore") {
                        Text(saveError).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Registra danno")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { showingForm = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Salvataggio…" : "Registra") {
                        Task { await saveDamage() }
                    }
                    .disabled(!canSave)
                }
            }
        }
    }

    private var canSave: Bool {
        !isSaving &&
        !selectedTaskID.isEmpty &&
        !selectedProductID.isEmpty &&
        (numericQuantity ?? 0) > 0 &&
        !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (selectedProductStock ?? 0) >= Double(numericQuantity ?? Int.max)
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let loadedDamages = service.loadWarehouseRecords(from: "danni_lavorazione", orderBy: "data_danno")
            async let loadedTasks = service.loadWarehouseRecords(from: "tasks", orderBy: "created_at")
            async let loadedProducts = service.loadWarehouseRecords(from: "components", orderBy: "nome", ascending: true)
            damages = try await loadedDamages.map(WarehouseRecord.init)
            tasks = try await loadedTasks.map(WarehouseRecord.init).filter { $0.fields["stato"] != "annullato" }
            products = try await loadedProducts.map(WarehouseRecord.init)
            if selectedTaskID.isEmpty { selectedTaskID = tasks.first?.id ?? "" }
            if selectedProductID.isEmpty { selectedProductID = products.first?.id ?? "" }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveDamage() async {
        guard canSave, let product = selectedProduct, let quantity = numericQuantity else { return }
        isSaving = true
        saveError = nil
        defer { isSaving = false }

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd"

        do {
            try await service.insertWarehouseRecord(into: "danni_lavorazione", values: [
                "lavorazione_id": selectedTaskID,
                "prodotto_id": selectedProductID,
                "responsabile_id": NSNull(),
                "codice": product.value("codice") ?? NSNull(),
                "descrizione": description.trimmingCharacters(in: .whitespacesAndNewlines),
                "quantita": quantity,
                "causa": cause,
                "dinamica": dynamics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? NSNull() : dynamics.trimmingCharacters(in: .whitespacesAndNewlines),
                "data_danno": formatter.string(from: damageDate),
                "registrato_da": profile.id.uuidString
            ])
            showingForm = false
            savedMessage = "Il trigger ha registrato il danno e il movimento di magazzino."
            await load()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

struct WarehouseKioskView: View {
    let service: SupabaseService

    @State private var operators: [WarehouseRecord] = []
    @State private var products: [WarehouseRecord] = []
    @State private var movements: [WarehouseRecord] = []
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var saveError: String?
    @State private var successMessage: String?
    @State private var selectedOperatorID = ""
    @State private var selectedProductID = ""
    @State private var selectedPickupID = ""
    @State private var movementType = "prelievo"
    @State private var quantity = "1"
    @State private var note = ""
    @State private var searchText = ""

    private var selectedOperator: WarehouseRecord? {
        operators.first { $0.id == selectedOperatorID }
    }

    private var selectedProduct: WarehouseRecord? {
        products.first { $0.id == selectedProductID }
    }

    private var currentStock: Double? {
        selectedProduct?.value("giacenza", "quantita_disponibile").flatMap(Double.init)
    }

    private var numericQuantity: Double? {
        Double(quantity.replacingOccurrences(of: ",", with: "."))
    }

    private var pendingMovements: [WarehouseRecord] {
        movements.filter { movement in
            let belongsToOperator = movement.fields["operatore_id"] == selectedOperatorID
            let matchesSearch = searchText.isEmpty ||
                movement.fields.values.contains { $0.localizedCaseInsensitiveContains(searchText) }
            return belongsToOperator && matchesSearch
        }
    }

    private var openPickups: [(record: WarehouseRecord, remaining: Double)] {
        movements.compactMap { movement in
            guard movement.fields["operatore_id"] == selectedOperatorID,
                  movement.fields["tipo"] == "prelievo",
                  movement.fields["stato"] == "approvato",
                  let requested = movement.value("quantita_effettiva", "quantita_richiesta").flatMap(Double.init)
            else { return nil }

            let returned = movements.filter { $0.fields["prelievo_ref_id"] == movement.id }
                .filter { ["pending", "approvato"].contains($0.fields["stato"] ?? "") }
                .compactMap { $0.value("quantita_effettiva", "quantita_richiesta").flatMap(Double.init) }
                .reduce(0, +)
            let remaining = requested - returned
            return remaining > 0 ? (movement, remaining) : nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ASTSectionHeading(
                    title: "Kiosk Magazzino",
                    subtitle: "Richieste di prelievo e restituzione operatori."
                )

                WarehouseNotice(
                    text: "L’invio crea solo una richiesta pending. La tabella non aggiorna le giacenze: lo stock viene modificato dall’RPC di approvazione. Questa schermata non approva né rifiuta i movimenti."
                )

                if isLoading {
                    ProgressView("Caricamento operatori e prodotti…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("Kiosk non disponibile", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Riprova") { Task { await load() } }
                    }
                } else {
                    requestForm

                    HStack {
                        Text("Movimenti operatore")
                            .font(.headline)
                        Spacer()
                        Text("\(pendingMovements.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ASTTheme.muted)
                    }
                    TextField("Cerca nello storico", text: $searchText)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))

                    if pendingMovements.isEmpty {
                        ContentUnavailableView("Nessun movimento", systemImage: "tray")
                            .frame(minHeight: 120)
                    } else {
                        LazyVStack(spacing: 9) {
                            ForEach(pendingMovements) { movement in
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(movement.value("prodotto_nome", "prodotto_codice") ?? "Prodotto")
                                            .font(.headline)
                                        Spacer()
                                        Text(movement.fields["stato"]?.capitalized ?? "—")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(movement.fields["stato"] == "pending" ? .orange : ASTTheme.muted)
                                    }
                                    Text("\(movement.fields["tipo"] ?? "movimento") · \(movement.value("quantita_richiesta", "quantita_effettiva") ?? "—") · \(movement.value("created_at") ?? "—")")
                                        .font(.caption)
                                        .foregroundStyle(ASTTheme.muted)
                                }
                                .padding(13)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.white, in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Kiosk Magazzino")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("Richiesta inviata", isPresented: Binding(
            get: { successMessage != nil },
            set: { if !$0 { successMessage = nil } }
        )) {
            Button("OK") { successMessage = nil }
        } message: {
            Text(successMessage ?? "")
        }
    }

    private var requestForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Nuova richiesta")
                .font(.headline)
                .foregroundStyle(ASTTheme.ink)

            Picker("Operatore", selection: $selectedOperatorID) {
                Text("Seleziona operatore").tag("")
                ForEach(operators) { operatorRecord in
                    Text("\(operatorRecord.value("cognome") ?? "") \(operatorRecord.value("nome") ?? "")")
                        .tag(operatorRecord.id)
                }
            }
            .pickerStyle(.menu)

            Picker("Operazione", selection: $movementType) {
                Text("Prelievo").tag("prelievo")
                Text("Restituzione").tag("restituzione")
            }
            .pickerStyle(.segmented)

            if movementType == "prelievo" {
                Picker("Prodotto", selection: $selectedProductID) {
                    Text("Seleziona prodotto").tag("")
                    ForEach(products) { product in
                        Text("\(product.value("nome", "codice") ?? "Prodotto") · \(product.value("giacenza", "quantita_disponibile") ?? "—") \(product.value("unita_misura") ?? "pz")")
                            .tag(product.id)
                    }
                }
            } else {
                Picker("Prelievo da restituire", selection: $selectedPickupID) {
                    Text("Seleziona prelievo").tag("")
                    ForEach(openPickups, id: \.record.id) { pickup in
                        Text("\(pickup.record.value("prodotto_nome", "prodotto_codice") ?? "Prodotto") · residuo \(pickup.remaining.formatted())")
                            .tag(pickup.record.id)
                    }
                }
                if let pickup = openPickups.first(where: { $0.record.id == selectedPickupID }) {
                    LabeledContent("Prodotto", value: pickup.record.value("prodotto_nome", "prodotto_codice") ?? "—")
                    Text("Residuo massimo: \(pickup.remaining.formatted())")
                        .font(.caption)
                        .foregroundStyle(ASTTheme.muted)
                }
            }

            TextField("Quantità", text: $quantity)
                .keyboardType(.decimalPad)
            TextField("Nota (facoltativa)", text: $note, axis: .vertical)
                .lineLimit(2...4)

            if let saveError {
                Text(saveError)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            Button {
                Task { await submitMovement() }
            } label: {
                HStack {
                    if isSaving { ProgressView().tint(.white) }
                    Text(isSaving ? "Invio…" : "Invia richiesta")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSubmit)
        }
        .padding(18)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
    }

    private var canSubmit: Bool {
        guard !isSaving,
              selectedOperator != nil,
              let amount = numericQuantity,
              amount > 0 else { return false }

        if movementType == "prelievo" {
            return selectedProduct != nil && (currentStock ?? 0) >= amount
        }
        guard let pickup = openPickups.first(where: { $0.record.id == selectedPickupID }) else { return false }
        return amount <= pickup.remaining
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let operatorRows = service.loadWarehouseRecords(
                from: "users",
                filters: ["stato": "attivo"],
                orderBy: "cognome",
                ascending: true
            )
            async let productRows = service.loadWarehouseRecords(from: "components", orderBy: "nome", ascending: true)
            async let movementRows = service.loadWarehouseRecords(from: "movimenti_operatore", orderBy: "created_at")
            operators = try await operatorRows.map(WarehouseRecord.init)
            products = try await productRows.map(WarehouseRecord.init).filter { $0.fields["deleted"] != "true" }
            movements = try await movementRows.map(WarehouseRecord.init)
            if selectedOperatorID.isEmpty { selectedOperatorID = operators.first?.id ?? "" }
            if selectedProductID.isEmpty { selectedProductID = products.first?.id ?? "" }
            if selectedPickupID.isEmpty { selectedPickupID = openPickups.first?.record.id ?? "" }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func submitMovement() async {
        guard canSubmit, let operatorRecord = selectedOperator,
              let amount = numericQuantity else { return }
        let product: WarehouseRecord?
        let pickup: WarehouseRecord?
        if movementType == "prelievo" {
            product = selectedProduct
            pickup = nil
        } else {
            pickup = openPickups.first(where: { $0.record.id == selectedPickupID })?.record
            product = pickup.flatMap { prelievo in
                products.first { $0.id == prelievo.fields["prodotto_id"] }
            }
        }
        guard let product else {
            saveError = "Il prodotto associato al movimento non è disponibile."
            return
        }

        isSaving = true
        saveError = nil
        defer { isSaving = false }
        let operatorName = "\(operatorRecord.value("nome") ?? "") \(operatorRecord.value("cognome") ?? "")"
            .trimmingCharacters(in: .whitespaces)

        var values: [String: Any] = [
            "operatore_id": operatorRecord.id,
            "operatore_nome": operatorName,
            "prodotto_id": product.id,
            "prodotto_nome": product.value("nome") ?? "",
            "prodotto_codice": product.value("codice") ?? NSNull(),
            "tipo": movementType,
            "quantita_richiesta": amount,
            "stato": "pending",
            "note_operatore": note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? NSNull() : note.trimmingCharacters(in: .whitespacesAndNewlines),
            "giacenza_al_momento": product.value("giacenza", "quantita_disponibile") as Any? ?? NSNull()
        ]
        if let pickup {
            values["prelievo_ref_id"] = pickup.id
        }

        do {
            try await service.insertWarehouseRecord(into: "movimenti_operatore", values: values)
            successMessage = "Richiesta pending creata. La giacenza non è stata modificata; serve approvazione."
            quantity = "1"
            note = ""
            await load()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
