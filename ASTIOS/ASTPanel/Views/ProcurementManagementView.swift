import Combine
import SwiftUI

@MainActor
private final class ProcurementStore: ObservableObject {
    @Published private(set) var records: [ProcurementRecord] = []
    @Published private(set) var lines: [UUID: [ProcurementLine]] = [:]
    @Published private(set) var suppliers: [AdminSupplier] = []
    @Published private(set) var clients: [AdminClient] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published var errorMessage: String?
    @Published var notice: String?

    let kind: ProcurementKind
    private let service: SupabaseService

    init(service: SupabaseService, kind: ProcurementKind) {
        self.service = service
        self.kind = kind
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let loaded = try await service.loadProcurementRecords(for: kind)
            records = loaded
            var loadedLines: [UUID: [ProcurementLine]] = [:]
            for record in loaded {
                loadedLines[record.id] = try await service.loadProcurementLines(for: record.id, kind: kind)
            }
            lines = loadedLines
            if kind == .supplierQuotes || kind == .supplierOrders || kind == .internalOrders {
                suppliers = try await service.loadSuppliers()
            }
            if kind == .quotes {
                clients = try await service.loadClients()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func save(id: UUID?, values: [String: Any], lineValues: [[String: Any]]) async -> Bool {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await service.saveProcurement(id: id, kind: kind, values: values, lines: lineValues)
            notice = id == nil ? "Elemento creato." : "Modifiche salvate."
            await refresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func delete(_ record: ProcurementRecord) async {
        errorMessage = nil
        do {
            try await service.deleteProcurement(id: record.id, kind: kind)
            notice = "Elemento eliminato."
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateStatus(_ record: ProcurementRecord, to status: String, profile: AdminProfile?) async {
        errorMessage = nil
        do {
            try await service.updateProcurementStatus(id: record.id, kind: kind, status: status, profile: profile)
            notice = "Stato aggiornato."
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct ProcurementSheetRoute: Identifiable {
    let id = UUID()
    let record: ProcurementRecord?
    let isDetail: Bool
}

struct ProcurementManagementView: View {
    let kind: ProcurementKind
    let profile: AdminProfile?
    @StateObject private var store: ProcurementStore
    @State private var searchText = ""
    @State private var selectedStatus = "Tutti"
    @State private var sheetRoute: ProcurementSheetRoute?
    @State private var pendingDelete: ProcurementRecord?

    init(kind: ProcurementKind, service: SupabaseService, profile: AdminProfile? = nil) {
        self.kind = kind
        self.profile = profile
        _store = StateObject(wrappedValue: ProcurementStore(service: service, kind: kind))
    }

    private var filteredRecords: [ProcurementRecord] {
        store.records.filter { record in
            let matchesStatus = selectedStatus == "Tutti" || record.stato == selectedStatus
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesSearch = query.isEmpty ||
                [record.numero, record.displayTitle, record.displayCounterparty, record.stato]
                    .compactMap { $0 }
                    .contains { $0.localizedCaseInsensitiveContains(query) }
            return matchesStatus && matchesSearch
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ASTSectionHeading(
                    title: kind.rawValue,
                    subtitle: subtitle
                )

                HStack(spacing: 12) {
                    TextField("Cerca numero, oggetto o nominativo", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        sheetRoute = ProcurementSheetRoute(record: nil, isDetail: false)
                    } label: {
                        Label("Nuovo", systemImage: "plus")
                            .font(.headline)
                    }
                    .buttonStyle(.borderedProminent)
                }

                Picker("Stato", selection: $selectedStatus) {
                    Text("Tutti").tag("Tutti")
                    ForEach(kind.statuses, id: \.self) { status in
                        Text(status.label).tag(status)
                    }
                }
                .pickerStyle(.menu)

                if let error = store.errorMessage {
                    ProcurementMessageCard(
                        title: "Operazione non riuscita",
                        message: error,
                        symbol: "exclamationmark.triangle"
                    ) {
                        Task { await store.refresh() }
                    }
                }
                if let notice = store.notice {
                    Label(notice, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }

                if store.isLoading && store.records.isEmpty {
                    ProgressView("Caricamento…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if store.errorMessage == nil && filteredRecords.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Nessun elemento" : "Nessun risultato",
                        systemImage: "doc.text",
                        description: Text(searchText.isEmpty ? "Non sono ancora presenti elementi in questo modulo." : "Prova a cambiare i termini di ricerca o il filtro.")
                    )
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredRecords) { record in
                            ProcurementRecordCard(
                                record: record,
                                kind: kind,
                                lineCount: store.lines[record.id]?.count ?? 0,
                                onOpen: { sheetRoute = ProcurementSheetRoute(record: record, isDetail: true) },
                                onEdit: { sheetRoute = ProcurementSheetRoute(record: record, isDetail: false) },
                                onDelete: { pendingDelete = record },
                                onStatus: { status in
                                    Task { await store.updateStatus(record, to: status, profile: profile) }
                                }
                            )
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle(kind.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Aggiorna")
            }
        }
        .task { await store.refresh() }
        .refreshable { await store.refresh() }
        .sheet(item: $sheetRoute) { route in
            if route.isDetail, let record = route.record {
                ProcurementDetailSheet(
                    record: record,
                    kind: kind,
                    lines: store.lines[record.id] ?? [],
                    statusActions: kind.statusActions(from: record.stato),
                    errorMessage: store.errorMessage,
                    onStatus: { status in
                        await store.updateStatus(record, to: status, profile: profile)
                    }
                )
            } else {
                ProcurementEditorSheet(
                    kind: kind,
                    record: route.record,
                    lines: route.record.flatMap { store.lines[$0.id] } ?? [],
                    suppliers: store.suppliers,
                    clients: store.clients,
                    isSaving: store.isSaving,
                    onSave: { values, lineValues in
                        var submittedValues = values
                        if route.record == nil, let profile {
                            submittedValues["created_by"] = profile.id.uuidString
                        }
                        return await store.save(
                            id: route.record?.id,
                            values: submittedValues,
                            lineValues: lineValues
                        )
                    }
                )
            }
        }
        .confirmationDialog(
            "Eliminare \(pendingDelete?.numero ?? "l’elemento")?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Elimina", role: .destructive) {
                guard let record = pendingDelete else { return }
                Task { await store.delete(record) }
                pendingDelete = nil
            }
            Button("Annulla", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Le righe collegate saranno eliminate insieme al record, secondo le relazioni del database.")
        }
    }

    private var subtitle: String {
        switch kind {
        case .quotes: "Preventivi commerciali e relative voci, collegati alle tabelle preventivi."
        case .internalOrders: "Ordini da approvare o ratificare, con tracciamento degli stati."
        case .supplierOrders: "Ordini ai fornitori. La ricezione merce resta nel flusso web perché aggiorna anche le giacenze."
        case .supplierQuotes: "Richieste di offerta ai fornitori e relativi articoli."
        }
    }
}

private struct ProcurementRecordCard: View {
    let record: ProcurementRecord
    let kind: ProcurementKind
    let lineCount: Int
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onStatus: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(record.numero ?? "—")
                            .font(.headline)
                            .foregroundStyle(ASTTheme.ink)
                        Text((record.stato ?? "sconosciuto").label)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(ASTTheme.blue.opacity(0.1), in: Capsule())
                            .foregroundStyle(ASTTheme.blue)
                    }
                    Text(record.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.ink)
                    HStack(spacing: 12) {
                        if let party = record.displayCounterparty {
                            Label(party, systemImage: kind == .quotes ? "person" : "building")
                        }
                        if lineCount > 0 {
                            Label("\(lineCount) voci", systemImage: "list.bullet")
                        }
                        if let total = record.displayTotal {
                            Text(total, format: .currency(code: "EUR"))
                                .fontWeight(.semibold)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(ASTTheme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button("Apri dettagli", systemImage: "info.circle", action: onOpen)
                if canEdit {
                    Button("Modifica", systemImage: "pencil", action: onEdit)
                }
                if canDelete {
                    Button("Elimina", systemImage: "trash", role: .destructive, action: onDelete)
                }
                if !kind.safeStatusActions.isEmpty {
                    Menu("Cambia stato") {
                        ForEach(availableActions, id: \.self) { status in
                            Button(status.label) { onStatus(status) }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(ASTTheme.muted)
                    .padding(6)
            }
            .accessibilityLabel("Azioni \(record.numero ?? "")")
        }
        .astCard(padding: 15)
    }

    private var availableActions: [String] {
        kind.statusActions(from: record.stato)
    }

    private var canEdit: Bool {
        if kind == .supplierOrders { return record.stato == "da_ordinare" }
        return !["chiuso", "accettato", "annullato", "ricevuto"].contains(record.stato ?? "")
    }

    private var canDelete: Bool {
        if kind == .supplierOrders { return record.stato == "da_ordinare" || record.stato == "annullato" }
        return !["accettato", "evaso", "chiuso"].contains(record.stato ?? "")
    }
}

private struct ProcurementDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let record: ProcurementRecord
    let kind: ProcurementKind
    let lines: [ProcurementLine]
    let statusActions: [String]
    let errorMessage: String?
    let onStatus: (String) async -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Dettagli") {
                    LabeledContent("Numero", value: record.numero ?? "—")
                    LabeledContent("Stato", value: (record.stato ?? "—").label)
                    LabeledContent("Oggetto", value: record.displayTitle)
                    if let party = record.displayCounterparty {
                        LabeledContent(kind == .quotes ? "Cliente" : "Fornitore", value: party)
                    }
                    if let date = record.displayDate {
                        LabeledContent("Data", value: String(date.prefix(10)))
                    }
                    if let total = record.displayTotal {
                        LabeledContent("Totale", value: total.formatted(.currency(code: "EUR")))
                    }
                    if let phone = record.clienteTelefono, !phone.isEmpty {
                        LabeledContent("Telefono", value: phone)
                    }
                    if let address = record.clienteIndirizzo, !address.isEmpty {
                        LabeledContent("Indirizzo cliente", value: address)
                    }
                    if let terms = record.condizioniPagamento, !terms.isEmpty {
                        LabeledContent("Condizioni pagamento", value: terms)
                    }
                    if let reference = record.fornitoreRiferimento, !reference.isEmpty {
                        LabeledContent("Riferimento fornitore", value: reference)
                    }
                    if let description = record.descrizione, !description.isEmpty {
                        Text(description)
                    }
                    if let notes = record.noteInterne ?? record.note, !notes.isEmpty {
                        LabeledContent("Note", value: notes)
                    }
                }

                Section("Articoli (\(lines.count))") {
                    if lines.isEmpty {
                        ContentUnavailableView("Nessun articolo", systemImage: "list.bullet")
                    } else {
                        ForEach(lines) { line in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(line.descrizione ?? "Articolo")
                                    .font(.headline)
                                HStack {
                                    Text([line.codice, line.displayQuantity.map { $0.formatted() }, line.um]
                                        .compactMap { $0 }
                                        .joined(separator: " · "))
                                    Spacer()
                                    if let amount = line.importo {
                                        Text(amount, format: .currency(code: "EUR"))
                                    } else if let price = line.displayUnitPrice {
                                        Text(price, format: .currency(code: "EUR"))
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(ASTTheme.muted)
                            }
                        }
                    }
                }

                if !statusActions.isEmpty {
                    Section("Azioni") {
                        ForEach(statusActions.filter { $0 != record.stato }, id: \.self) { status in
                            Button(status.actionLabel) {
                                Task { await onStatus(status) }
                            }
                        }
                    }
                }

                if kind == .supplierOrders {
                    Section {
                        Text("La ricezione aggiorna anche quantità ricevute e giacenze di magazzino. Per evitare aggiornamenti parziali, completa questa azione dal flusso web.")
                            .font(.footnote)
                            .foregroundStyle(ASTTheme.muted)
                    } header: {
                        Label("Ricezione merce", systemImage: "shippingbox")
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(record.numero ?? kind.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: shareText) {
                        Label("Condividi riepilogo", systemImage: "square.and.arrow.up")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                }
            }
        }
    }

    private var shareText: String {
        var summary = [
            "\(kind.rawValue) \(record.numero ?? "")",
            "Stato: \(record.stato ?? "—")",
            "Oggetto: \(record.displayTitle)"
        ]
        if let counterparty = record.displayCounterparty {
            summary.append("\(kind == .quotes ? "Cliente" : "Fornitore"): \(counterparty)")
        }
        if let date = record.displayDate {
            summary.append("Data: \(String(date.prefix(10)))")
        }
        summary.append("")
        summary.append("Voci:")
        summary.append(contentsOf: lines.map { line in
            let quantity = line.displayQuantity.map { $0.formatted() } ?? "—"
            let unit = line.um.map { " \($0)" } ?? ""
            let amount = line.importo.map { " — \($0.formatted(.currency(code: "EUR")))" } ?? ""
            return "• \(quantity)\(unit) \(line.descrizione ?? "Voce")\(amount)"
        })
        if let total = record.displayTotal {
            summary.append("")
            summary.append("Totale: \(total.formatted(.currency(code: "EUR")))")
        }
        if kind == .quotes, let notes = record.noteCliente, !notes.isEmpty {
            summary.append("")
            summary.append("Note: \(notes)")
        }
        return summary.joined(separator: "\n")
    }
}

private struct ProcurementLineDraft: Identifiable {
    let id = UUID()
    var code = ""
    var description = ""
    var unit = "pz"
    var quantity = "1"
    var unitPrice = "0"
    var discountPercent = "0"
}

private struct ProcurementEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let kind: ProcurementKind
    let record: ProcurementRecord?
    let suppliers: [AdminSupplier]
    let clients: [AdminClient]
    let isSaving: Bool
    let onSave: ([String: Any], [[String: Any]]) async -> Bool

    @State private var title: String
    @State private var description: String
    @State private var partyName: String
    @State private var email: String
    @State private var phone: String
    @State private var address: String
    @State private var customerNotes: String
    @State private var paymentTerms: String
    @State private var supplierContact: String
    @State private var supplierOrderNumber: String
    @State private var supplierID: UUID?
    @State private var clientID: UUID?
    @State private var orderType: String
    @State private var issueDate: String
    @State private var dueDate: String
    @State private var internalNotes: String
    @State private var discountPercent: String
    @State private var taxPercent: String
    @State private var lineDrafts: [ProcurementLineDraft]
    @State private var validationError: String?

    init(
        kind: ProcurementKind,
        record: ProcurementRecord?,
        lines: [ProcurementLine],
        suppliers: [AdminSupplier],
        clients: [AdminClient],
        isSaving: Bool,
        onSave: @escaping ([String: Any], [[String: Any]]) async -> Bool
    ) {
        self.kind = kind
        self.record = record
        self.suppliers = suppliers
        self.clients = clients
        self.isSaving = isSaving
        self.onSave = onSave
        _title = State(initialValue: record?.oggetto ?? "")
        _description = State(initialValue: record?.descrizione ?? "")
        _partyName = State(initialValue: record?.fornitoreNome ?? record?.clienteNome ?? "")
        _email = State(initialValue: record?.fornitoreEmail ?? record?.clienteEmail ?? "")
        _phone = State(initialValue: record?.clienteTelefono ?? "")
        _address = State(initialValue: record?.clienteIndirizzo ?? "")
        _customerNotes = State(initialValue: record?.noteCliente ?? "")
        _paymentTerms = State(initialValue: record?.condizioniPagamento ?? "")
        _supplierContact = State(initialValue: record?.fornitoreRiferimento ?? "")
        _supplierOrderNumber = State(initialValue: record?.numeroOrdineFornitore ?? "")
        _supplierID = State(initialValue: record?.fornitoreId)
        _clientID = State(initialValue: record?.clienteId)
        _orderType = State(initialValue: record?.tipo ?? "da_approvare")
        _issueDate = State(initialValue: record?.dataEmissione ?? record?.dataOrdine ?? record?.dataRichiesta ?? Self.today)
        _dueDate = State(initialValue: record?.dataValidita ?? record?.dataConsegnaPrevista ?? record?.dataRispostaEntro ?? "")
        _internalNotes = State(initialValue: record?.noteInterne ?? record?.note ?? "")
        _discountPercent = State(initialValue: record?.scontoPercentuale.map { String($0) } ?? "0")
        _taxPercent = State(initialValue: record?.ivaPercentuale.map { String($0) } ?? "22")
        _lineDrafts = State(initialValue: lines.map {
            ProcurementLineDraft(
                code: $0.codice ?? "",
                description: $0.descrizione ?? "",
                unit: $0.um ?? "pz",
                quantity: ($0.displayQuantity ?? 1).formatted(),
                unitPrice: ($0.displayUnitPrice ?? 0).formatted(),
                discountPercent: ($0.scontoPercentuale ?? 0).formatted()
            )
        })
    }

    private static var today: String {
        ISO8601DateFormatter.dateFormatterWithoutTime.string(from: Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Dati principali") {
                    TextField("Oggetto", text: $title)
                    TextField("Descrizione", text: $description, axis: .vertical)
                        .lineLimit(2...5)

                    if kind == .quotes {
                        Picker("Cliente", selection: $clientID) {
                            Text("Nessun cliente collegato").tag(Optional<UUID>.none)
                            ForEach(clients) { client in
                                Text(client.ragioneSociale).tag(Optional(client.id))
                            }
                        }
                        TextField("Nome cliente", text: $partyName)
                        TextField("Email cliente", text: $email)
                            .keyboardType(.emailAddress)
                        TextField("Telefono cliente", text: $phone)
                            .keyboardType(.phonePad)
                        TextField("Indirizzo cliente", text: $address)
                        TextField("Note visibili al cliente", text: $customerNotes, axis: .vertical)
                            .lineLimit(2...4)
                        TextField("Condizioni di pagamento", text: $paymentTerms)
                    } else if kind == .supplierOrders || kind == .supplierQuotes {
                        Picker("Fornitore", selection: $supplierID) {
                            Text("Seleziona fornitore").tag(Optional<UUID>.none)
                            ForEach(suppliers) { supplier in
                                Text(supplier.ragioneSociale).tag(Optional(supplier.id))
                            }
                        }
                        TextField("Nome fornitore", text: $partyName)
                        if kind == .supplierOrders {
                            TextField("Email fornitore", text: $email)
                                .keyboardType(.emailAddress)
                        }
                    } else {
                        Picker("Fornitore", selection: $supplierID) {
                            Text("Fornitore non collegato").tag(Optional<UUID>.none)
                            ForEach(suppliers) { supplier in
                                Text(supplier.ragioneSociale).tag(Optional(supplier.id))
                            }
                        }
                        TextField("Fornitore (facoltativo)", text: $partyName)
                        TextField("Riferimento fornitore", text: $supplierContact)
                        TextField("Numero ordine fornitore", text: $supplierOrderNumber)
                        Picker("Tipologia", selection: $orderType) {
                            Text("Da approvare").tag("da_approvare")
                            Text("Da ratificare").tag("da_ratificare")
                        }
                    }

                    TextField(dateLabel, text: $issueDate)
                        .textInputAutocapitalization(.never)
                    TextField(dueDateLabel, text: $dueDate)
                        .textInputAutocapitalization(.never)
                    if kind == .quotes || kind == .internalOrders {
                        TextField("Sconto %", text: $discountPercent)
                            .keyboardType(.decimalPad)
                        TextField("IVA %", text: $taxPercent)
                            .keyboardType(.decimalPad)
                    }
                    TextField("Note interne", text: $internalNotes, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section("Voci") {
                    ForEach($lineDrafts) { $line in
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Descrizione articolo/servizio", text: $line.description)
                            HStack {
                                TextField("Codice", text: $line.code)
                                TextField("Unità", text: $line.unit)
                                TextField("Qtà", text: $line.quantity)
                                    .keyboardType(.decimalPad)
                            }
                            if kind.hasPrices {
                                TextField(kind == .supplierOrders ? "Prezzo acquisto" : "Prezzo unitario", text: $line.unitPrice)
                                    .keyboardType(.decimalPad)
                                if kind == .quotes || kind == .internalOrders {
                                    TextField("Sconto voce %", text: $line.discountPercent)
                                        .keyboardType(.decimalPad)
                                }
                            }
                            Button("Rimuovi voce", systemImage: "minus.circle", role: .destructive) {
                                lineDrafts.removeAll { $0.id == line.id }
                            }
                            .font(.caption)
                        }
                        .padding(.vertical, 4)
                    }
                    Button("Aggiungi voce", systemImage: "plus") {
                        lineDrafts.append(ProcurementLineDraft())
                    }
                }

                if let validationError {
                    Section {
                        Text(validationError)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(record == nil ? "Nuovo \(kind.rawValue.lowercased())" : "Modifica \(kind.rawValue.lowercased())")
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
        .frame(minWidth: 560, minHeight: 620)
    }

    private var dateLabel: String {
        switch kind {
        case .quotes: "Data emissione (AAAA-MM-GG)"
        case .internalOrders, .supplierOrders: "Data ordine (AAAA-MM-GG)"
        case .supplierQuotes: "Data richiesta (AAAA-MM-GG)"
        }
    }

    private var dueDateLabel: String {
        switch kind {
        case .quotes: "Validità fino al (AAAA-MM-GG)"
        case .internalOrders, .supplierOrders: "Consegna prevista (AAAA-MM-GG)"
        case .supplierQuotes: "Risposta entro (AAAA-MM-GG)"
        }
    }

    private func save() async {
        validationError = nil
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            validationError = "Inserisci l’oggetto."
            return
        }
        guard !lineDrafts.isEmpty, lineDrafts.allSatisfy({ !$0.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            validationError = "Aggiungi almeno una voce e inserisci la descrizione di ogni articolo."
            return
        }
        if kind == .quotes && partyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            validationError = "Inserisci il nome del cliente."
            return
        }
        if (kind == .supplierOrders || kind == .supplierQuotes) && supplierID == nil {
            validationError = "Seleziona un fornitore esistente."
            return
        }
        guard validDate(issueDate), dueDate.isEmpty || validDate(dueDate) else {
            validationError = "Le date devono usare il formato AAAA-MM-GG."
            return
        }
        guard dueDate.isEmpty || dueDate >= issueDate else {
            validationError = "La data di scadenza/consegna non può precedere la data del documento."
            return
        }

        let baseLines = lineDrafts.compactMap { draft -> (ProcurementLineDraft, Double, Double, Double, Double)? in
            guard let quantity = Self.number(draft.quantity) else { return nil }
            let price: Double
            if kind.hasPrices {
                guard let parsedPrice = Self.number(draft.unitPrice) else { return nil }
                price = parsedPrice
            } else {
                price = 0
            }
            let lineDiscount: Double
            if kind.hasPrices {
                guard let parsedDiscount = Self.number(draft.discountPercent) else { return nil }
                lineDiscount = parsedDiscount
            } else {
                lineDiscount = 0
            }
            let amount = kind.hasPrices ? quantity * price * (1 - lineDiscount / 100) : 0
            return (draft, quantity, price, lineDiscount, amount)
        }
        guard baseLines.count == lineDrafts.count,
              baseLines.allSatisfy({
                  $0.1.isFinite && $0.2.isFinite && $0.3.isFinite && $0.4.isFinite
                      && $0.1 > 0 && $0.2 >= 0 && $0.3 >= 0 && $0.3 <= 100
              }) else {
            validationError = "Quantità e prezzi devono essere numeri validi; la quantità deve essere maggiore di zero."
            return
        }

        let subTotal = baseLines.reduce(0) { $0 + $1.4 }
        guard subTotal.isFinite else {
            validationError = "Il totale delle voci supera l’intervallo numerico consentito."
            return
        }
        let hasHeaderTotals = kind == .quotes || kind == .internalOrders
        guard !hasHeaderTotals || (Self.number(discountPercent) != nil && Self.number(taxPercent) != nil) else {
            validationError = "Inserisci valori numerici validi per sconto e IVA."
            return
        }
        let discount = Self.number(discountPercent) ?? 0
        let tax = Self.number(taxPercent) ?? 22
        guard discount >= 0, discount <= 100, tax >= 0, tax <= 100 else {
            validationError = "Sconto e IVA devono essere percentuali comprese tra 0 e 100."
            return
        }
        let discountAmount = subTotal * discount / 100
        let taxable = subTotal - discountAmount
        let taxAmount = taxable * tax / 100
        let total = taxable + taxAmount
        guard discountAmount.isFinite, taxable.isFinite, taxAmount.isFinite, total.isFinite else {
            validationError = "Il totale calcolato supera l’intervallo numerico consentito."
            return
        }
        var values: [String: Any] = [
            "oggetto": cleanTitle,
            "descrizione": description.nullable,
            "stato": record?.stato ?? initialStatus,
            "note_interne": internalNotes.nullable
        ]
        let lineValues = baseLines.enumerated().map { index, item -> [String: Any] in
            var line: [String: Any] = [
                "codice": item.0.code.nullable,
                "descrizione": item.0.description.trimmingCharacters(in: .whitespacesAndNewlines),
                "um": item.0.unit.nullable
            ]
            switch kind {
            case .quotes:
                line["prodotto_id"] = NSNull()
                line["posizione"] = index
                line["quantita"] = item.1
                line["prezzo_unitario"] = item.2
                line["sconto_percentuale"] = item.3
                line["importo"] = item.4
            case .internalOrders:
                line["prodotto_id"] = NSNull()
                line["posizione"] = index
                line["quantita"] = item.1
                line["prezzo_unitario"] = item.2
                line["sconto_percentuale"] = item.3
                line["importo"] = item.4
                line["note"] = NSNull()
            case .supplierQuotes:
                line["prodotto_id"] = NSNull()
                line["quantita"] = item.1
            case .supplierOrders:
                line["prodotto_id"] = NSNull()
                line["quantita_ordinata"] = item.1
                line["quantita_ricevuta"] = 0
                line["prezzo_acquisto"] = item.2
                line["importo"] = item.4
                line["stato"] = "da_ricevere"
            }
            return line
        }

        switch kind {
        case .quotes:
            values["cliente_id"] = clientID?.uuidString as Any? ?? NSNull()
            values["cliente_nome"] = partyName.nullable
            values["cliente_email"] = email.nullable
            values["cliente_telefono"] = phone.nullable
            values["cliente_indirizzo"] = address.nullable
            values["note_cliente"] = customerNotes.nullable
            values["condizioni_pagamento"] = paymentTerms.nullable
            values["data_emissione"] = issueDate
            values["data_validita"] = dueDate.nullable
            values["subtotale"] = subTotal
            values["sconto_percentuale"] = discount
            values["sconto_importo"] = discountAmount
            values["iva_percentuale"] = tax
            values["totale_iva"] = taxAmount
            values["totale"] = total
        case .internalOrders:
            let supplier = suppliers.first { $0.id == supplierID }
            values["tipo"] = orderType
            values["fornitore_id"] = supplierID?.uuidString as Any? ?? NSNull()
            values["fornitore_nome"] = supplier?.ragioneSociale ?? partyName
            values["fornitore_email"] = supplier?.email ?? NSNull() as Any
            values["fornitore_telefono"] = supplier?.telefono ?? NSNull() as Any
            values["fornitore_riferimento"] = supplierContact.nullable
            values["numero_ordine_fornitore"] = supplierOrderNumber.nullable
            values["data_ordine"] = issueDate
            values["data_consegna_prevista"] = dueDate.nullable
            values["subtotale"] = subTotal
            values["sconto_percentuale"] = discount
            values["sconto_importo"] = discountAmount
            values["iva_percentuale"] = tax
            values["totale_iva"] = taxAmount
            values["totale"] = total
            values["note"] = internalNotes.nullable
        case .supplierQuotes:
            let supplier = suppliers.first { $0.id == supplierID }
            values["fornitore_id"] = supplierID?.uuidString as Any? ?? NSNull()
            values["fornitore_nome"] = supplier?.ragioneSociale ?? partyName
            values["data_richiesta"] = issueDate
            values["data_risposta_entro"] = dueDate.nullable
        case .supplierOrders:
            let supplier = suppliers.first { $0.id == supplierID }
            values["fornitore_id"] = supplierID?.uuidString as Any? ?? NSNull()
            values["fornitore_nome"] = supplier?.ragioneSociale ?? partyName
            values["fornitore_email"] = supplier?.email ?? email
            values["data_ordine"] = issueDate
            values["data_consegna_prevista"] = dueDate.nullable
            values["totale_ordine"] = subTotal
        }

        if await onSave(values, lineValues) {
            dismiss()
        }
    }

    private var initialStatus: String {
        switch kind {
        case .quotes: "bozza"
        case .internalOrders: "bozza"
        case .supplierOrders: "da_ordinare"
        case .supplierQuotes: "da_inviare"
        }
    }

    private func validDate(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.date(from: value) != nil
    }

    private static func number(_ value: String) -> Double? {
        Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
    }
}

struct SupplierQuoteComparisonView: View {
    @StateObject private var store: ProcurementStore
    @State private var selectedIDs: Set<UUID> = []

    init(service: SupabaseService) {
        _store = StateObject(wrappedValue: ProcurementStore(service: service, kind: .supplierQuotes))
    }

    private var selectedRecords: [ProcurementRecord] {
        store.records.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ASTSectionHeading(
                    title: "Confronto preventivi",
                    subtitle: "Confronta le richieste inviate ai fornitori e gli articoli richiesti."
                )

                ProcurementMessageCard(
                    title: "Confronto economico non disponibile",
                    message: "Lo schema attuale registra richieste e articoli, ma non espone importi o condizioni delle offerte ricevute. Questa schermata confronta quindi fornitori, stati e voci richieste senza inventare prezzi.",
                    symbol: "info.circle"
                )

                if let error = store.errorMessage {
                    ProcurementMessageCard(title: "Errore di caricamento", message: error, symbol: "exclamationmark.triangle") {
                        Task { await store.refresh() }
                    }
                }

                Text("Seleziona almeno due richieste")
                    .font(.headline)
                    .foregroundStyle(ASTTheme.ink)

                if store.isLoading && store.records.isEmpty {
                    ProgressView("Caricamento…")
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else if store.errorMessage == nil && store.records.isEmpty {
                    ContentUnavailableView("Nessuna richiesta di preventivo", systemImage: "doc.text")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(store.records) { record in
                            Button {
                                if !selectedIDs.insert(record.id).inserted {
                                    selectedIDs.remove(record.id)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selectedIDs.contains(record.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedIDs.contains(record.id) ? ASTTheme.blue : ASTTheme.muted)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("\(record.numero ?? "—") · \(record.displayTitle)")
                                            .font(.headline)
                                            .foregroundStyle(ASTTheme.ink)
                                        Text("\(record.fornitoreNome ?? "Fornitore non specificato") · \((record.stato ?? "—").label)")
                                            .font(.caption)
                                            .foregroundStyle(ASTTheme.muted)
                                    }
                                    Spacer()
                                    Text("\(store.lines[record.id]?.count ?? 0) voci")
                                        .font(.caption)
                                        .foregroundStyle(ASTTheme.muted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .astCard(padding: 14)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if selectedRecords.count >= 2 {
                    Text("Riepilogo selezionato")
                        .font(.title3.weight(.bold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                        ForEach(selectedRecords) { record in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(record.fornitoreNome ?? "Fornitore non specificato")
                                    .font(.headline)
                                Text(record.numero ?? "—")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ASTTheme.blue)
                                Text(record.displayTitle)
                                Label((record.stato ?? "—").label, systemImage: "circle.lefthalf.filled")
                                    .font(.caption)
                                Divider()
                                ForEach(store.lines[record.id] ?? []) { line in
                                    Text("\(line.codice.map { "\($0) · " } ?? "")\(line.descrizione ?? "Voce") — \(line.displayQuantity?.formatted() ?? "—") \(line.um ?? "")")
                                        .font(.caption)
                                }
                            }
                            .foregroundStyle(ASTTheme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .astCard(padding: 16)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Confronto preventivi")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refresh() }
        .refreshable { await store.refresh() }
    }
}

private struct ProcurementMessageCard: View {
    let title: String
    let message: String
    let symbol: String
    var retry: (() -> Void)?

    init(title: String, message: String, symbol: String, retry: (() -> Void)? = nil) {
        self.title = title
        self.message = message
        self.symbol = symbol
        self.retry = retry
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(symbol == "exclamationmark.triangle" ? .orange : ASTTheme.blue)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(ASTTheme.muted)
                if let retry {
                    Button("Riprova", action: retry)
                        .font(.subheadline.weight(.semibold))
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .astCard(padding: 15)
    }
}

private extension String {
    var label: String {
        replacingOccurrences(of: "_", with: " ")
            .capitalized
    }

    var actionLabel: String {
        switch self {
        case "inviato": "Segna come inviato"
        case "risposto": "Segna come ricevuto"
        case "in_attesa": "Invia per approvazione"
        case "approvato": "Approva / ratifica"
        case "ordinato": "Segna come ordinato"
        case "evaso": "Segna merce in attesa"
        case "chiuso": "Chiudi ordine"
        case "annullato": "Annulla"
        case "rifiutato": "Segna come rifiutato"
        case "scaduto": "Segna come scaduto"
        default: "Imposta: \(label)"
        }
    }

    var nullable: Any {
        let clean = trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? NSNull() : clean
    }
}

private extension ISO8601DateFormatter {
    static let dateFormatterWithoutTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
