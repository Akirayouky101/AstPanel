import Foundation
import SwiftUI

struct AdminProfile: Decodable, Identifiable, Sendable {
    let id: UUID
    let nome: String
    let cognome: String
    let ruolo: String
    let email: String?

    var displayName: String {
        "\(nome) \(cognome)"
    }

    var firstName: String {
        nome
    }
}

struct AdminMetric: Identifiable, Sendable {
    let title: String
    let value: Int
    let symbol: String
    let tint: String

    var id: String { title }
}

struct MaintenanceActivities: Codable, Sendable {
    var inLoco = false
    var inLocoOrdinaria = false
    var inLocoStraordinaria = false
    var remota = false
    var remotaOrdinaria = false
    var remotaStraordinaria = false
    var garanzia = false

    enum CodingKeys: String, CodingKey {
        case inLoco = "in_loco"
        case inLocoOrdinaria = "in_loco_ordinaria"
        case inLocoStraordinaria = "in_loco_straordinaria"
        case remota
        case remotaOrdinaria = "remota_ordinaria"
        case remotaStraordinaria = "remota_straordinaria"
        case garanzia
    }

    init(
        inLoco: Bool = false,
        inLocoOrdinaria: Bool = false,
        inLocoStraordinaria: Bool = false,
        remota: Bool = false,
        remotaOrdinaria: Bool = false,
        remotaStraordinaria: Bool = false,
        garanzia: Bool = false
    ) {
        self.inLoco = inLoco
        self.inLocoOrdinaria = inLocoOrdinaria
        self.inLocoStraordinaria = inLocoStraordinaria
        self.remota = remota
        self.remotaOrdinaria = remotaOrdinaria
        self.remotaStraordinaria = remotaStraordinaria
        self.garanzia = garanzia
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        inLoco = try values.decodeIfPresent(Bool.self, forKey: .inLoco) ?? false
        inLocoOrdinaria = try values.decodeIfPresent(Bool.self, forKey: .inLocoOrdinaria) ?? false
        inLocoStraordinaria = try values.decodeIfPresent(Bool.self, forKey: .inLocoStraordinaria) ?? false
        remota = try values.decodeIfPresent(Bool.self, forKey: .remota) ?? false
        remotaOrdinaria = try values.decodeIfPresent(Bool.self, forKey: .remotaOrdinaria) ?? false
        remotaStraordinaria = try values.decodeIfPresent(Bool.self, forKey: .remotaStraordinaria) ?? false
        garanzia = try values.decodeIfPresent(Bool.self, forKey: .garanzia) ?? false
    }
}

struct MaintenanceCustomCheck: Codable, Identifiable, Sendable {
    let index: Int
    var label: String

    var id: Int { index }
}

struct MaintenanceMeasure: Codable, Sendable {
    var name: String
    var supply: String
    var battery: String
    var disconnected: String
}

struct AdminMaintenanceSheet: Decodable, Identifiable, Sendable {
    let id: UUID
    let cliente: String
    let indirizzo: String?
    let idCentrale: String?
    let attivita: MaintenanceActivities
    let controlli: [Bool]
    let controlliTesto: [MaintenanceCustomCheck]
    let misure: [MaintenanceMeasure]
    let note: String?
    let livelloGsm: String?
    let operatore: String?
    let versioneFirmware: String?
    let luogoData: String?
    let clienteFirma: String?
    let dataVerifica: String
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, cliente, attivita, controlli, misure, note, operatore
        case indirizzo
        case idCentrale = "id_centrale"
        case controlliTesto = "controlli_testo"
        case livelloGsm = "livello_gsm"
        case versioneFirmware = "versione_firmware"
        case luogoData = "luogo_data"
        case clienteFirma = "cliente_firma"
        case dataVerifica = "data_verifica"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        cliente = try values.decode(String.self, forKey: .cliente)
        indirizzo = try values.decodeIfPresent(String.self, forKey: .indirizzo)
        idCentrale = try values.decodeIfPresent(String.self, forKey: .idCentrale)
        attivita = try values.decodeIfPresent(MaintenanceActivities.self, forKey: .attivita) ?? MaintenanceActivities()
        controlli = try values.decodeIfPresent([Bool].self, forKey: .controlli) ?? []
        controlliTesto = try values.decodeIfPresent([MaintenanceCustomCheck].self, forKey: .controlliTesto) ?? []
        misure = try values.decodeIfPresent([MaintenanceMeasure].self, forKey: .misure) ?? []
        note = try values.decodeIfPresent(String.self, forKey: .note)
        livelloGsm = try values.decodeIfPresent(String.self, forKey: .livelloGsm)
        operatore = try values.decodeIfPresent(String.self, forKey: .operatore)
        versioneFirmware = try values.decodeIfPresent(String.self, forKey: .versioneFirmware)
        luogoData = try values.decodeIfPresent(String.self, forKey: .luogoData)
        clienteFirma = try values.decodeIfPresent(String.self, forKey: .clienteFirma)
        dataVerifica = try values.decode(String.self, forKey: .dataVerifica)
        updatedAt = try values.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

struct AdminMaintenanceSheetPayload: Encodable, Sendable {
    let cliente: String
    let indirizzo: String
    let idCentrale: String
    let attivita: MaintenanceActivities
    let controlli: [Bool]
    let controlliTesto: [MaintenanceCustomCheck]
    let misure: [MaintenanceMeasure]
    let note: String
    let livelloGsm: String
    let operatore: String
    let versioneFirmware: String
    let luogoData: String
    let clienteFirma: String
    let dataVerifica: String
    let createdBy: UUID

    enum CodingKeys: String, CodingKey {
        case cliente, attivita, controlli, misure, note, operatore
        case indirizzo
        case idCentrale = "id_centrale"
        case controlliTesto = "controlli_testo"
        case livelloGsm = "livello_gsm"
        case versioneFirmware = "versione_firmware"
        case luogoData = "luogo_data"
        case clienteFirma = "cliente_firma"
        case dataVerifica = "data_verifica"
        case createdBy = "created_by"
    }
}

struct AdminVerification: Decodable, Identifiable, Sendable {
    let id: UUID
    let tipoVerifica: String
    let settore: String
    let clienteID: UUID?
    let luogoNome: String?
    let dataVerifica: String?
    let piano: String?
    let ubicazione: String?
    let marcaNPoli: String?
    let codice: String?
    let esito: String
    let dataProssima: String?
    let note: String?

    enum CodingKeys: String, CodingKey {
        case id, settore, piano, ubicazione, codice, esito, note
        case tipoVerifica = "tipo_verifica"
        case clienteID = "cliente_id"
        case luogoNome = "luogo_nome"
        case dataVerifica = "data_verifica"
        case marcaNPoli = "marca_n_poli"
        case dataProssima = "data_prossima"
    }
}

struct AdminVehicle: Decodable, Identifiable, Sendable {
    let id: UUID
    let nome: String
    let targa: String
    let tipo: String
    let marca: String?
    let modello: String?
    let proprieta: String
    let dataInizioNoleggio: String?
    let dataFineNoleggio: String?
    let aziendaNoleggio: String?
    let costoGiornaliero: Double?
    let noteNoleggio: String?
    let stato: String

    enum CodingKeys: String, CodingKey {
        case id, nome, targa, tipo, marca, modello, proprieta, stato
        case dataInizioNoleggio = "data_inizio_noleggio"
        case dataFineNoleggio = "data_fine_noleggio"
        case aziendaNoleggio = "azienda_noleggio"
        case costoGiornaliero = "costo_giornaliero"
        case noteNoleggio = "note_noleggio"
    }
}

struct AdminTechnicalReport: Decodable, Identifiable, Sendable {
    let id: UUID
    let numero: Int?
    let clienteID: UUID?
    let tipoDocumento: String
    let dataIntervento: String
    let luogoIntervento: String?
    let oggetto: String
    let descrizione: String?
    let interventoEseguito: String?
    let esito: String?
    let note: String?
    let tecnico: String?
    let clienteNome: String
    let clienteIndirizzo: String?
    let clienteCitta: String?
    let clienteCap: String?
    let clienteProvincia: String?
    let clienteTelefono: String?
    let clienteEmail: String?
    let clientePartitaIva: String?
    let clienteCodiceFiscale: String?

    enum CodingKeys: String, CodingKey {
        case id, numero, esito, note, tecnico, descrizione
        case clienteID = "cliente_id"
        case tipoDocumento = "tipo_documento"
        case dataIntervento = "data_intervento"
        case luogoIntervento = "luogo_intervento"
        case oggetto
        case interventoEseguito = "intervento_eseguito"
        case clienteNome = "cliente_nome"
        case clienteIndirizzo = "cliente_indirizzo"
        case clienteCitta = "cliente_citta"
        case clienteCap = "cliente_cap"
        case clienteProvincia = "cliente_provincia"
        case clienteTelefono = "cliente_telefono"
        case clienteEmail = "cliente_email"
        case clientePartitaIva = "cliente_partita_iva"
        case clienteCodiceFiscale = "cliente_codice_fiscale"
    }
}

struct AdminClient: Decodable, Identifiable, Sendable {
    let id: UUID
    let ragioneSociale: String
    let tipoCliente: String?
    let indirizzo: String?
    let citta: String?
    let provincia: String?
    let cap: String?
    let telefono: String?
    let email: String?
    let pec: String?
    let partitaIva: String?
    let codiceFiscale: String?
    let note: String?
    let stato: String?

    var displayAddress: String {
        [indirizzo, [cap, citta].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " "), provincia]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

struct AdminUser: Decodable, Identifiable, Sendable {
    let id: UUID
    let nome: String
    let cognome: String
    let email: String
    let ruolo: String
    let telefono: String?
    let stato: String?
    let firstLogin: Bool?

    var displayName: String {
        "\(nome) \(cognome)"
    }
}

struct AdminTeam: Decodable, Identifiable, Sendable {
    let id: UUID
    let nome: String
    let descrizione: String?
    let colore: String?
    let teamMembers: [AdminTeamMember]?

    var members: [AdminTeamMember] {
        teamMembers ?? []
    }
}

struct AdminTeamMember: Decodable, Identifiable, Sendable {
    let userId: UUID
    let ruoloSquadra: String?
    let users: AdminUserSummary?

    var id: UUID { userId }
}

struct AdminUserSummary: Decodable, Sendable {
    let id: UUID
    let nome: String
    let cognome: String
    let ruolo: String

    var displayName: String { "\(nome) \(cognome)" }
}

struct AdminSupplier: Decodable, Identifiable, Sendable {
    let id: UUID
    let ragioneSociale: String
    let partitaIva: String?
    let codiceFornitore: String?
    let categoria: String?
    let email: String?
    let telefono: String?
    let cellulare: String?
    let pec: String?
    let indirizzo: String?
    let citta: String?
    let cap: String?
    let provincia: String?
    let nazione: String?
    let giorniConsegna: Int?
    let iban: String?
    let note: String?
    let attivo: Bool?
}

struct AdminRequest: Decodable, Identifiable, Sendable {
    let id: UUID
    let userId: UUID?
    let tipo: String
    let titolo: String
    let descrizione: String?
    let stato: String?
    let priorita: String?
    let risposta: String?
    let rispostoIl: String?
    let createdAt: String?
    let user: RequestUserSummary?
}

struct RequestUserSummary: Decodable, Sendable {
    let id: UUID
    let nome: String
    let cognome: String
    let email: String?

    var displayName: String { "\(nome) \(cognome)" }
}

struct AdminCommunication: Decodable, Identifiable, Sendable {
    let id: UUID
    let titolo: String?
    let tipo: String?
    let priorita: String?
    let contenuto: String?
    let messaggio: String?
    let destinatari: String?
    let destinatariSpecifici: [UUID]?
    let utentiSpecifici: [UUID]?
    let allegati: CommunicationAttachmentList?
    let stato: String?
    let dataProgrammata: String?
    let dataInvio: String?
    let lettaDa: [UUID]?
    let archiviataDa: [UUID]?
    let eliminataDa: [UUID]?
    let opzioniSondaggio: CommunicationSurvey?
    let createdAt: String?
    let publisher: CommunicationPublisher?

    var bodyText: String { contenuto ?? messaggio ?? "" }

    var specificRecipientIDs: [UUID] {
        destinatariSpecifici ?? utentiSpecifici ?? []
    }
}

struct CommunicationSurvey: Decodable, Sendable {
    let domanda: String?
    let opzioni: [String]
    let multipla: Bool?
}

struct CommunicationAttachmentList: Decodable, Sendable {
    let files: [CommunicationAttachment]

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let files = try? container.decode([CommunicationAttachment].self) {
            self.files = files
            return
        }
        if let serialized = try? container.decode(String.self),
           let data = serialized.data(using: .utf8) {
            self.files = try JSONDecoder().decode([CommunicationAttachment].self, from: data)
            return
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Il campo allegati non contiene un elenco valido."
        )
    }
}

struct CommunicationAttachment: Decodable, Identifiable, Sendable {
    let path: String?
    let url: String?
    let name: String
    let size: Int?
    let type: String?

    var id: String { path ?? url ?? name }
}

struct CommunicationPublisher: Decodable, Sendable {
    let email: String?
}

struct AdminTimeEntry: Decodable, Identifiable, Sendable {
    let id: UUID
    let userId: UUID
    let data: String
    let oraIngresso: String?
    let oraUscita: String?
    let pausaInizio: String?
    let pausaFine: String?
    let pausaMinuti: Int?
    let pausaInizioAt: String?
    let pausaFineAt: String?
    let oreLavorate: Double?
    let tipo: String
    let note: String?
    let stato: String?
    let rejectionReason: String?
    let approvedAt: String?
    let createdAt: String?
    let user: RequestUserSummary?
    let ingressoAt: String?
    let uscitaAt: String?
    let dataUscita: String?
    let calcoloVersione: Int?
    let giorno: String?
    let oreGiornaliere: Double?

    var reportDay: String { giorno ?? data }
    var reportHours: Double? { giorno == nil ? oreLavorate : oreGiornaliere }
    var reportID: String { "\(id.uuidString)-\(reportDay)" }
    var workInterval: AttendanceWorkInterval {
        AttendanceWorkInterval(
            userID: userId.uuidString,
            day: reportDay,
            shiftDay: data,
            entry: oraIngresso,
            exit: oraUscita,
            exitDay: dataUscita,
            startedAt: ingressoAt,
            endedAt: uscitaAt,
            breakStart: pausaInizio,
            breakEnd: pausaFine,
            breakMinutes: pausaMinuti,
            breakStartedAt: pausaInizioAt,
            breakEndedAt: pausaFineAt,
            calculationVersion: calcoloVersione,
            hours: reportHours
        )
    }
    static func clockLabel(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "—" }
        return String(value.prefix(5))
    }
    var entryLabel: String { Self.clockLabel(oraIngresso) }
    var exitLabel: String {
        guard let oraUscita else { return "—" }
        let time = Self.clockLabel(oraUscita)
        return dataUscita.map { $0 == data ? time : "\(time) (\($0))" } ?? time
    }
}

struct CommunicationUpload: Sendable {
    let name: String
    let mimeType: String
    let data: Data
}

enum AdminArea: String, CaseIterable, Identifiable {
    case overview = "Panoramica"
    case directory = "Anagrafica"
    case operations = "Operativo"
    case commercial = "Commerciale"
    case warehouse = "Magazzino"
    case compliance = "Verifiche"
    case owner = "Titolare"
    case system = "Sistema"
    case account = "Account"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .directory: "person.2"
        case .operations: "hammer"
        case .commercial: "eurosign"
        case .warehouse: "shippingbox"
        case .compliance: "checkmark.shield"
        case .owner: "calendar.badge.clock"
        case .system: "gearshape"
        case .account: "person.crop.circle"
        }
    }

    var tint: Color {
        switch self {
        case .overview: ASTTheme.blue
        case .directory: Color(red: 0.15, green: 0.39, blue: 0.92)
        case .operations: Color(red: 0.39, green: 0.40, blue: 0.95)
        case .commercial: Color(red: 0.85, green: 0.52, blue: 0.08)
        case .warehouse: Color(red: 0.06, green: 0.58, blue: 0.38)
        case .compliance: Color(red: 0.05, green: 0.56, blue: 0.50)
        case .owner: Color(red: 0.49, green: 0.23, blue: 0.93)
        case .system: Color(red: 0.28, green: 0.33, blue: 0.40)
        case .account: Color(red: 0.86, green: 0.20, blue: 0.25)
        }
    }

    var modules: [AdminModule] {
        switch self {
        case .overview:
            []
        case .directory:
            [
                AdminModule(name: "Utenti", symbol: "person.crop.circle.badge.gearshape"),
                AdminModule(name: "Clienti", symbol: "building.2"),
                AdminModule(name: "Fornitori", symbol: "building"),
                AdminModule(name: "Squadre", symbol: "person.3")
            ]
        case .operations:
            [
                AdminModule(name: "Lavorazioni", symbol: "wrench.and.screwdriver"),
                AdminModule(name: "Relazioni Tecniche", symbol: "doc.text"),
                AdminModule(name: "Riepilogo Cantieri", symbol: "square.grid.2x2"),
                AdminModule(name: "Calendario", symbol: "calendar"),
                AdminModule(name: "Orari", symbol: "clock"),
                AdminModule(name: "Timbratura ufficio", symbol: "person.badge.clock"),
                AdminModule(name: "Mezzi", symbol: "truck.box"),
                AdminModule(name: "Vestiario", symbol: "tshirt"),
                AdminModule(name: "Richieste", symbol: "tray"),
                AdminModule(name: "Comunicazioni", symbol: "message")
            ]
        case .commercial:
            [
                AdminModule(name: "Preventivi", symbol: "doc.text.magnifyingglass"),
                AdminModule(name: "Vendita al Banco", symbol: "basket"),
                AdminModule(name: "Ordini interni", symbol: "list.bullet.rectangle"),
                AdminModule(name: "Preventivi fornitori", symbol: "doc.text"),
                AdminModule(name: "Confronto preventivi", symbol: "arrow.left.arrow.right"),
                AdminModule(name: "Aziende", symbol: "building.2"),
                AdminModule(name: "Contabilità", symbol: "wallet.bifold"),
                AdminModule(name: "Progetti", symbol: "folder")
            ]
        case .warehouse:
            [
                AdminModule(name: "Prodotti", symbol: "shippingbox"),
                AdminModule(name: "Ordini Fornitori", symbol: "cart"),
                AdminModule(name: "Resi Fornitori", symbol: "arrow.uturn.backward"),
                AdminModule(name: "Danni Lavorazione", symbol: "exclamationmark.triangle"),
                AdminModule(name: "Impegni", symbol: "lock"),
                AdminModule(name: "Kit", symbol: "square.stack.3d.up"),
                AdminModule(name: "Movimenti Operatori", symbol: "arrow.left.arrow.right"),
                AdminModule(name: "Kiosk Magazzino", symbol: "ipad")
            ]
        case .compliance:
            [
                AdminModule(name: "Comune", symbol: "building.columns"),
                AdminModule(name: "Manutenzione Tecnoalarm", symbol: "wrench.and.screwdriver"),
                AdminModule(name: "Verifica Rapida", symbol: "bolt.circle"),
                AdminModule(name: "Azienda", symbol: "building.2"),
                AdminModule(name: "Privato", symbol: "person")
            ]
        case .owner:
            [AdminModule(name: "Richieste Google Cal", symbol: "calendar")]
        case .system:
            [
                AdminModule(name: "Analytics", symbol: "chart.bar.xaxis"),
                AdminModule(name: "Storico audit", symbol: "clock.arrow.circlepath"),
                AdminModule(name: "Pannello Utente", symbol: "person.crop.circle"),
                AdminModule(name: "SuperUser", symbol: "lock.shield"),
                AdminModule(name: "Impostazioni", symbol: "gearshape"),
            ]
        case .account:
            [
                AdminModule(name: "Pannello Utente", symbol: "person.crop.circle"),
                AdminModule(name: "Logout", symbol: "rectangle.portrait.and.arrow.right")
            ]
        }
    }
}

struct AdminModule: Identifiable, Hashable {
    let name: String
    let symbol: String

    var id: String { name }
}
