import Combine
import Foundation

struct WarehouseRecord: Identifiable {
    let fields: [String: String]

    var id: String { fields["id"] ?? UUID().uuidString }

    init(_ values: [String: Any]) {
        fields = values.reduce(into: [:]) { result, item in
            guard !(item.value is NSNull) else { return }
            result[item.key] = String(describing: item.value)
        }
    }

    func value(_ keys: String...) -> String? {
        for key in keys {
            if let value = fields[key], !value.isEmpty {
                return value
            }
        }
        return nil
    }

    var title: String {
        value("nome", "nome_kit", "titolo", "descrizione", "prodotto_nome", "numero", "codice", "id") ?? "Record"
    }

    var subtitle: String {
        let details = [
            value("codice", "codice_kit", "numero", "tipo", "categoria"),
            value("stato"),
            value("quantita_disponibile", "giacenza", "quantita_impegnata", "quantita_richiesta", "quantita"),
            value("unita_misura", "um")
        ].compactMap { $0 }
        return details.isEmpty ? "Dettaglio non disponibile" : details.joined(separator: " · ")
    }
}

@MainActor
final class WarehouseListModel: ObservableObject {
    @Published private(set) var rows: [WarehouseRecord] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let table: String
    private let service: SupabaseService
    private let filters: [String: String]
    private let orderBy: String?

    init(
        table: String,
        service: SupabaseService,
        filters: [String: String] = [:],
        orderBy: String? = "created_at"
    ) {
        self.table = table
        self.service = service
        self.filters = filters
        self.orderBy = orderBy
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let records = try await service.loadWarehouseRecords(
                from: table,
                filters: filters,
                orderBy: orderBy
            )
            rows = records.map(WarehouseRecord.init)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
