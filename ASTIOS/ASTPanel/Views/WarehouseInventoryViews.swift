import SwiftUI

struct WarehouseProductsView: View {
    let service: SupabaseService

    var body: some View {
        WarehouseRecordListScreen(
            title: "Prodotti",
            subtitle: "Catalogo componenti, codici e giacenze disponibili.",
            table: "components",
            service: service,
            blockedAction: "Modifica prodotto e rettifica della giacenza non sono disponibili: le fonti usano più schemi di stock (quantita_disponibile e giacenza) e non attestano un’unica procedura atomica per la rettifica.",
            filterField: "categoria",
            filterLabel: "Categoria"
        )
    }
}

struct WarehouseKitsView: View {
    let service: SupabaseService

    var body: some View {
        WarehouseRecordListScreen(
            title: "Kit",
            subtitle: "Kit, destinatario e stato di preparazione.",
            table: "kits",
            service: service,
            relatedTable: "kit_items",
            relatedForeignKey: "kit_id",
            blockedAction: "Creazione kit, modifica dei componenti e cambio stato sono disabilitati: il flusso web aggiorna kit, articoli, impegni e ordini con richieste distinte, senza una transazione unica verificabile."
        )
    }
}

struct WarehouseOperatorMovementsView: View {
    let service: SupabaseService

    var body: some View {
        WarehouseRecordListScreen(
            title: "Movimenti Operatori",
            subtitle: "Richieste, restituzioni e storico approvazioni.",
            table: "movimenti_operatore",
            service: service,
            blockedAction: "Approvazione/rifiuto è disabilitata: approva_movimento_operatore non blocca con FOR UPDATE la richiesta o la riga prodotto e non verifica la giacenza prima del prelievo; richieste concorrenti possono sovravendere stock."
        )
    }
}

struct WarehouseSupplierReturnsView: View {
    let service: SupabaseService

    var body: some View {
        WarehouseRecordListScreen(
            title: "Resi Fornitori",
            subtitle: "Resi, motivazioni, tracking e stato di gestione.",
            table: "resi_fornitori",
            service: service,
            blockedAction: "Creazione, modifica quantità e annullamento reso sono disabilitati: add-scarico-magazzino-resi e add-origine-manuale-resi installano versioni differenti dei trigger di scarico/reintegro, mentre allow-quantita-modifica-resi cambia ancora il trigger UPDATE. Non è verificabile quale versione sia installata."
        )
    }
}

struct WarehouseCommitmentsView: View {
    let service: SupabaseService

    var body: some View {
        WarehouseRecordListScreen(
            title: "Impegni",
            subtitle: "Prenotazioni attive e riferimenti a lavorazioni, kit e preventivi.",
            table: "impegni_magazzino",
            service: service,
            blockedAction: "Creazione, completamento e annullamento impegno sono disabilitati: gli impegni vengono sincronizzati dai componenti delle lavorazioni e il completamento di una lavorazione scarica stock tramite trigger."
        )
    }
}

struct WarehouseCounterSalesView: View {
    let service: SupabaseService

    var body: some View {
        WarehouseRecordListScreen(
            title: "Vendita al Banco",
            subtitle: "Vendite registrate e righe articolo.",
            table: "vendite_banco",
            service: service,
            relatedTable: "vendite_banco_items",
            relatedForeignKey: "vendita_id",
            blockedAction: "Conferma vendita e annullamento sono disabilitati: il flusso web salva testata e righe in richieste separate, poi aggiorna lo stock separatamente, senza transazione/rollback garantiti."
        )
    }
}

struct WarehouseRecordListScreen: View {
    let title: String
    let subtitle: String
    let blockedAction: String?
    let relatedTable: String?
    let relatedForeignKey: String?
    let filterField: String
    let filterLabel: String
    private let service: SupabaseService

    @StateObject private var model: WarehouseListModel
    @State private var searchText = ""
    @State private var statusFilter = "Tutti"
    @State private var selectedRecord: WarehouseRecord?

    init(
        title: String,
        subtitle: String,
        table: String,
        service: SupabaseService,
        relatedTable: String? = nil,
        relatedForeignKey: String? = nil,
        blockedAction: String? = nil,
        filters: [String: String] = [:],
        filterField: String = "stato",
        filterLabel: String = "Stato"
    ) {
        self.title = title
        self.subtitle = subtitle
        self.relatedTable = relatedTable
        self.relatedForeignKey = relatedForeignKey
        self.blockedAction = blockedAction
        self.filterField = filterField
        self.filterLabel = filterLabel
        self.service = service
        _model = StateObject(wrappedValue: WarehouseListModel(
            table: table,
            service: service,
            filters: filters
        ))
    }

    private var statusOptions: [String] {
        ["Tutti"] + Array(Set(model.rows.compactMap {
            filterField == "tipo" ? $0.value("tipo") : $0.value(filterField)
        })).sorted()
    }

    private var visibleRows: [WarehouseRecord] {
        model.rows.filter { record in
            let matchesStatus = statusFilter == "Tutti" || record.value(filterField) == statusFilter
            let matchesSearch = searchText.isEmpty ||
                record.fields.values.contains { $0.localizedCaseInsensitiveContains(searchText) }
            return matchesStatus && matchesSearch
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ASTSectionHeading(title: title, subtitle: subtitle)

                if let blockedAction {
                    WarehouseNotice(text: blockedAction, symbol: "hand.raised")
                }

                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(ASTTheme.muted)
                    TextField("Cerca", text: $searchText)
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

                if statusOptions.count > 1 {
                    Picker(filterLabel, selection: $statusFilter) {
                        ForEach(statusOptions, id: \.self) { status in
                            Text(status == "Tutti"
                                 ? (filterLabel == "Categoria" ? "Tutte le categorie" : "Tutti gli stati")
                                 : status.capitalized)
                                .tag(status)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if model.isLoading {
                    ProgressView("Caricamento…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let error = model.errorMessage {
                    ContentUnavailableView {
                        Label("Impossibile caricare i dati", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Riprova") {
                            Task { await model.load() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if visibleRows.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Nessun record" : "Nessun risultato",
                        systemImage: searchText.isEmpty ? "shippingbox" : "magnifyingglass",
                        description: Text(searchText.isEmpty ? "La tabella non contiene record visibili." : "Modifica i termini di ricerca o il filtro.")
                    )
                    .frame(minHeight: 160)
                } else {
                    HStack {
                        Text("\(visibleRows.count) record")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ASTTheme.muted)
                        Spacer()
                        Button("Aggiorna") {
                            Task { await model.load() }
                        }
                        .font(.caption.weight(.semibold))
                    }

                    LazyVStack(spacing: 10) {
                        ForEach(visibleRows) { record in
                            Button {
                                selectedRecord = record
                            } label: {
                                HStack(spacing: 13) {
                                    Image(systemName: "shippingbox")
                                        .foregroundStyle(ASTTheme.blue)
                                        .frame(width: 42, height: 42)
                                        .background(ASTTheme.blueLight, in: RoundedRectangle(cornerRadius: 12))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(record.title)
                                            .font(.headline)
                                            .foregroundStyle(ASTTheme.ink)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Text(record.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(ASTTheme.muted)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(ASTTheme.muted.opacity(0.7))
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.white, in: RoundedRectangle(cornerRadius: 16))
                                .contentShape(RoundedRectangle(cornerRadius: 16))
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .sheet(item: $selectedRecord) { record in
            WarehouseRecordDetailsSheet(
                record: record,
                service: service,
                relatedTable: relatedTable,
                relatedForeignKey: relatedForeignKey
            )
        }
    }
}

private struct WarehouseRecordDetailsSheet: View {
    let record: WarehouseRecord
    let service: SupabaseService
    let relatedTable: String?
    let relatedForeignKey: String?

    @Environment(\.dismiss) private var dismiss
    @State private var relatedItems: [WarehouseRecord] = []
    @State private var isLoadingRelated = false
    @State private var relatedError: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Dettaglio") {
                    ForEach(record.fields.keys.sorted(), id: \.self) { key in
                        if let value = record.fields[key] {
                            LabeledContent(key.warehouseLabel, value: value)
                        }
                    }
                }

                if relatedTable != nil {
                    Section("Righe") {
                        if isLoadingRelated {
                            ProgressView("Caricamento righe…")
                        } else if let relatedError {
                            Text(relatedError)
                                .foregroundStyle(.red)
                        } else if relatedItems.isEmpty {
                            ContentUnavailableView("Nessuna riga", systemImage: "tray")
                        } else {
                            ForEach(relatedItems) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).font(.headline)
                                    Text(item.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(ASTTheme.muted)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(record.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Chiudi") { dismiss() }
                }
            }
            .task { await loadRelatedIfNeeded() }
        }
    }

    private func loadRelatedIfNeeded() async {
        guard let relatedTable, let relatedForeignKey, let id = record.fields["id"] else { return }
        isLoadingRelated = true
        defer { isLoadingRelated = false }
        do {
            relatedItems = try await service.loadWarehouseRecords(
                from: relatedTable,
                filters: [relatedForeignKey: id],
                limit: 200
            ).map(WarehouseRecord.init)
        } catch {
            relatedError = error.localizedDescription
        }
    }
}

struct WarehouseNotice: View {
    let text: String
    var symbol = "info.circle"

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol)
                .foregroundStyle(Color.orange)
                .font(.headline)
            Text(text)
                .font(.callout)
                .foregroundStyle(ASTTheme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }
}

private extension String {
    var warehouseLabel: String {
        split(separator: "_")
            .map { $0.capitalized }
            .joined(separator: " ")
    }
}
