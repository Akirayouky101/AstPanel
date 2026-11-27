import Foundation

enum ProcurementKind: String, CaseIterable, Identifiable {
    case quotes = "Preventivi"
    case internalOrders = "Ordini interni"
    case supplierOrders = "Ordini Fornitori"
    case supplierQuotes = "Preventivi fornitori"

    var id: String { rawValue }

    var table: String {
        switch self {
        case .quotes: "preventivi"
        case .internalOrders: "ordini_interni"
        case .supplierOrders: "ordini_fornitore"
        case .supplierQuotes: "richieste_preventivo_fornitori"
        }
    }

    var itemsTable: String {
        switch self {
        case .quotes: "preventivi_items"
        case .internalOrders: "ordini_interni_items"
        case .supplierOrders: "ordini_fornitore_items"
        case .supplierQuotes: "richieste_preventivo_items"
        }
    }

    var foreignKey: String {
        switch self {
        case .quotes: "preventivo_id"
        case .internalOrders: "ordine_id"
        case .supplierOrders: "ordine_id"
        case .supplierQuotes: "richiesta_id"
        }
    }

    var orderColumn: String {
        switch self {
        case .quotes: "data_emissione"
        case .internalOrders, .supplierOrders: "data_ordine"
        case .supplierQuotes: "data_richiesta"
        }
    }

    var numberFunction: String? {
        switch self {
        case .quotes: "generate_preventivo_numero"
        case .internalOrders: "generate_ordine_interno_numero"
        case .supplierOrders: "generate_ordine_numero"
        case .supplierQuotes: "generate_richiesta_preventivo_numero"
        }
    }

    var statuses: [String] {
        switch self {
        case .quotes: ["bozza", "inviato", "accettato", "rifiutato", "scaduto"]
        case .internalOrders: ["bozza", "in_attesa", "approvato", "annullato", "da_evadere", "evaso", "chiuso"]
        case .supplierOrders: ["da_ordinare", "ordinato", "in_arrivo", "parzialmente_ricevuto", "ricevuto", "annullato", "chiuso"]
        case .supplierQuotes: ["da_inviare", "inviato", "risposto", "accettato", "rifiutato", "annullato"]
        }
    }

    var safeStatusActions: [String] {
        switch self {
        case .quotes: ["inviato", "rifiutato"]
        case .internalOrders: ["in_attesa", "approvato", "annullato", "evaso", "chiuso"]
        case .supplierOrders: ["ordinato", "annullato"]
        case .supplierQuotes: ["inviato", "risposto", "annullato"]
        }
    }

    func statusActions(from status: String?) -> [String] {
        switch (self, status ?? "") {
        case (.quotes, "bozza"): ["inviato", "rifiutato"]
        case (.quotes, "inviato"): ["rifiutato"]
        case (.internalOrders, "bozza"): ["in_attesa", "annullato"]
        case (.internalOrders, "in_attesa"): ["approvato", "annullato"]
        case (.internalOrders, "approvato"), (.internalOrders, "da_evadere"): ["evaso", "chiuso", "annullato"]
        case (.internalOrders, "evaso"): ["chiuso"]
        case (.supplierOrders, "da_ordinare"): ["ordinato", "annullato"]
        case (.supplierQuotes, "da_inviare"): ["inviato", "annullato"]
        case (.supplierQuotes, "inviato"): ["risposto", "annullato"]
        case (.supplierQuotes, "risposto"): ["annullato"]
        default: []
        }
    }

    var hasPrices: Bool {
        self == .quotes || self == .internalOrders || self == .supplierOrders
    }
}

struct ProcurementRecord: Decodable, Identifiable, Sendable {
    let id: UUID
    let numero: String?
    let stato: String?
    let tipo: String?
    let oggetto: String?
    let descrizione: String?
    let clienteId: UUID?
    let clienteNome: String?
    let clienteEmail: String?
    let clienteTelefono: String?
    let clienteIndirizzo: String?
    let fornitoreId: UUID?
    let fornitoreNome: String?
    let fornitoreEmail: String?
    let fornitoreRiferimento: String?
    let numeroOrdineFornitore: String?
    let dataEmissione: String?
    let dataOrdine: String?
    let dataRichiesta: String?
    let dataConsegnaPrevista: String?
    let dataValidita: String?
    let dataRispostaEntro: String?
    let subtotale: Double?
    let scontoPercentuale: Double?
    let scontoImporto: Double?
    let ivaPercentuale: Double?
    let totaleIva: Double?
    let totale: Double?
    let totaleOrdine: Double?
    let note: String?
    let noteInterne: String?
    let noteCliente: String?
    let condizioniPagamento: String?
    let createdAt: String?

    var displayTitle: String {
        let title = oggetto?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? "Senza oggetto" : title
    }

    var displayCounterparty: String? {
        let value = fornitoreNome ?? clienteNome
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    var displayTotal: Double? { totale ?? totaleOrdine }

    var displayDate: String? {
        dataEmissione ?? dataOrdine ?? dataRichiesta ?? createdAt
    }
}

struct ProcurementLine: Decodable, Identifiable, Sendable {
    let id: UUID
    let prodottoId: UUID?
    let codice: String?
    let descrizione: String?
    let um: String?
    let quantita: Double?
    let quantitaOrdinata: Double?
    let quantitaRicevuta: Double?
    let prezzoUnitario: Double?
    let prezzoAcquisto: Double?
    let scontoPercentuale: Double?
    let importo: Double?
    let stato: String?
    let note: String?

    var displayQuantity: Double? { quantita ?? quantitaOrdinata }
    var displayUnitPrice: Double? { prezzoUnitario ?? prezzoAcquisto }
}
