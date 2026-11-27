import Combine
import SwiftUI
import UIKit

@MainActor
private final class ClientStore: ObservableObject {
    @Published private(set) var clients: [AdminClient] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    private let service: SupabaseService

    init(service: SupabaseService) {
        self.service = service
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            clients = try await service.loadClients()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func save(id: UUID?, values: [String: Any]) async -> Bool {
        errorMessage = nil
        do {
            try await service.saveClient(id: id, values: values)
            await refresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

private enum ClientFilter: String, CaseIterable, Identifiable {
    case all = "Tutti"
    case active = "Attivi"
    case potential = "Potenziali"
    case inactive = "Inattivi"

    var id: String { rawValue }

    var status: String? {
        switch self {
        case .all: nil
        case .active: "attivo"
        case .potential: "potenziale"
        case .inactive: "inattivo"
        }
    }
}

struct ClientManagementView: View {
    @StateObject private var store: ClientStore
    @State private var searchText = ""
    @State private var selectedFilter: ClientFilter = .all
    @State private var selectedClient: AdminClient?
    @State private var isCreatingClient = false

    init(service: SupabaseService) {
        _store = StateObject(wrappedValue: ClientStore(service: service))
    }

    private let columns = [
        GridItem(.adaptive(minimum: 280, maximum: 440), spacing: 16)
    ]

    private var filteredClients: [AdminClient] {
        store.clients.filter { client in
            guard selectedFilter.status.map({ client.stato == $0 }) ?? true else {
                return false
            }
            guard !searchText.isEmpty else { return true }
            return client.ragioneSociale.localizedCaseInsensitiveContains(searchText)
                || (client.email ?? "").localizedCaseInsensitiveContains(searchText)
                || (client.telefono ?? "").localizedCaseInsensitiveContains(searchText)
                || (client.citta ?? "").localizedCaseInsensitiveContains(searchText)
                || (client.partitaIva ?? "").localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ASTPill(title: "\(filteredClients.count) clienti", symbol: "person.crop.rectangle")
                Spacer()
                Menu {
                    ForEach(ClientFilter.allCases) { filter in
                        Button {
                            selectedFilter = filter
                        } label: {
                            if selectedFilter == filter {
                                Label(filter.rawValue, systemImage: "checkmark")
                            } else {
                                Text(filter.rawValue)
                            }
                        }
                    }
                } label: {
                    Label(selectedFilter.rawValue, systemImage: "line.3.horizontal.decrease.circle")
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 12)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(ASTTheme.muted)
                TextField("Cerca nome, città, telefono o partita IVA", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(ASTTheme.muted)
                    }
                    .accessibilityLabel("Cancella ricerca")
                }
            }
            .padding(13)
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(ASTTheme.border, lineWidth: 1)
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 18)

            if let error = store.errorMessage, store.clients.isEmpty {
                ContentUnavailableView {
                    Label("Clienti non disponibili", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Riprova") { Task { await store.refresh() } }
                }
            } else if store.isLoading && store.clients.isEmpty {
                ProgressView("Caricamento clienti…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredClients.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "Nessun cliente" : "Nessun risultato",
                    systemImage: searchText.isEmpty ? "person.crop.rectangle" : "magnifyingglass",
                    description: Text(searchText.isEmpty ? "Crea la prima scheda cliente." : "Prova a cambiare i termini di ricerca o il filtro.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(Array(filteredClients.enumerated()), id: \.element.id) { index, client in
                            Button {
                                selectedClient = client
                            } label: {
                                ClientCard(client: client, tintIndex: index)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.bottom, 26)
                }
                .refreshable { await store.refresh() }
            }
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Clienti")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isCreatingClient = true
                } label: {
                    Label("Nuovo cliente", systemImage: "plus")
                }
                .tint(ASTTheme.blue)
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Label("Aggiorna elenco", systemImage: "arrow.clockwise")
                }
                .disabled(store.isLoading)
            }
        }
        .sheet(item: $selectedClient) { client in
            ClientEditorView(client: client, store: store)
        }
        .sheet(isPresented: $isCreatingClient) {
            ClientEditorView(client: nil, store: store)
        }
        .task { await store.refresh() }
    }
}

private struct ClientCard: View {
    let client: AdminClient
    let tintIndex: Int

    private var tint: Color {
        [ASTTheme.blue, ASTTheme.teal, ASTTheme.orange, .purple, .indigo][tintIndex % 5]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 46, height: 46)
                    .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))

                VStack(alignment: .leading, spacing: 5) {
                    Text(client.ragioneSociale)
                        .font(.headline)
                        .foregroundStyle(ASTTheme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(clientType)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ASTTheme.muted)
                }
                Spacer(minLength: 0)
                clientStatus
            }

            if !client.displayAddress.isEmpty {
                Label(client.displayAddress, systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(ASTTheme.muted)
                    .lineLimit(1)
            }

            HStack(spacing: 14) {
                if let phone = client.telefono, !phone.isEmpty {
                    Label(phone, systemImage: "phone")
                        .lineLimit(1)
                }
                if let email = client.email, !email.isEmpty {
                    Label(email, systemImage: "envelope")
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(ASTTheme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .leading)
        .astCard(padding: 18)
        .contentShape(RoundedRectangle(cornerRadius: ASTTheme.cardRadius))
    }

    private var icon: String {
        switch client.tipoCliente {
        case "privato": "person"
        case "condominio": "building.2"
        case "comune": "building.columns"
        case "scuola": "graduationcap"
        default: "building.2.crop.circle"
        }
    }

    private var clientType: String {
        (client.tipoCliente ?? "cliente")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }

    private var clientStatus: some View {
        let (title, color): (String, Color) = switch client.stato {
        case "potenziale": ("Potenziale", ASTTheme.orange)
        case "inattivo": ("Inattivo", ASTTheme.muted)
        default: ("Attivo", ASTTheme.teal)
        }
        return Text(title)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(color.opacity(0.10), in: Capsule())
    }
}

private struct ClientEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: ClientStore
    let client: AdminClient?

    @State private var name: String
    @State private var type: String
    @State private var address: String
    @State private var city: String
    @State private var province: String
    @State private var postalCode: String
    @State private var phone: String
    @State private var email: String
    @State private var pec: String
    @State private var vat: String
    @State private var taxCode: String
    @State private var notes: String
    @State private var status: String
    @State private var isSaving = false

    private let clientTypes: [(value: String, title: String)] = [
        ("azienda", "Azienda"),
        ("privato", "Privato"),
        ("condominio", "Condominio"),
        ("associazione", "Associazione"),
        ("comune", "Comune"),
        ("scuola", "Scuola"),
        ("struttura", "Struttura")
    ]

    init(client: AdminClient?, store: ClientStore) {
        self.client = client
        self.store = store
        _name = State(initialValue: client?.ragioneSociale ?? "")
        _type = State(initialValue: client?.tipoCliente ?? "azienda")
        _address = State(initialValue: client?.indirizzo ?? "")
        _city = State(initialValue: client?.citta ?? "")
        _province = State(initialValue: client?.provincia ?? "")
        _postalCode = State(initialValue: client?.cap ?? "")
        _phone = State(initialValue: client?.telefono ?? "")
        _email = State(initialValue: client?.email ?? "")
        _pec = State(initialValue: client?.pec ?? "")
        _vat = State(initialValue: client?.partitaIva ?? "")
        _taxCode = State(initialValue: client?.codiceFiscale ?? "")
        _notes = State(initialValue: client?.note ?? "")
        _status = State(initialValue: client?.stato ?? "attivo")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ASTModalHeader(
                    title: client == nil ? "Nuovo Cliente" : "Modifica Cliente",
                    subtitle: "Dati anagrafici, contatti e informazioni fiscali",
                    symbol: "building.2",
                    onClose: { dismiss() }
                )

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        editorSection("Informazioni principali", symbol: "building.2") {
                            field("Nome o ragione sociale", text: $name, required: true)
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Tipologia cliente")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ASTTheme.muted)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                                    ForEach(clientTypes, id: \.value) { item in
                                        Button {
                                            type = item.value
                                        } label: {
                                            Text(item.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(type == item.value ? .white : ASTTheme.ink)
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 9)
                                                .background(type == item.value ? ASTTheme.blue : ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 9))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            HStack(spacing: 8) {
                                ForEach([("attivo", "Attivo"), ("potenziale", "Potenziale"), ("inattivo", "Inattivo")], id: \.0) { value, label in
                                    Button {
                                        status = value
                                    } label: {
                                        Text(label)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(status == value ? .white : ASTTheme.blue)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                            .background(status == value ? ASTTheme.blue : ASTTheme.blue.opacity(0.08), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        editorSection("Contatti e sede", symbol: "mappin.and.ellipse") {
                            field("Indirizzo", text: $address)
                            HStack(spacing: 12) {
                                field("CAP", text: $postalCode)
                                    .frame(maxWidth: 130)
                                field("Città", text: $city)
                            }
                            HStack(spacing: 12) {
                                field("Provincia", text: $province)
                                    .frame(maxWidth: 150)
                                field("Telefono", text: $phone, keyboard: .phonePad)
                            }
                            field("Email", text: $email, keyboard: .emailAddress)
                            field("PEC", text: $pec, keyboard: .emailAddress)
                        }

                        editorSection("Dati fiscali e note", symbol: "doc.text") {
                            field("Partita IVA", text: $vat)
                            field("Codice fiscale", text: $taxCode)
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Note")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ASTTheme.muted)
                                TextEditor(text: $notes)
                                    .frame(minHeight: 100)
                                    .scrollContentBackground(.hidden)
                                    .padding(8)
                                    .background(ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(ASTTheme.border, lineWidth: 1)
                                    }
                            }
                        }

                        if let error = store.errorMessage {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .background(Color(red: 0.97, green: 0.97, blue: 0.98))

                HStack(spacing: 12) {
                    Button("Annulla") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.muted)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 16)
                        .disabled(isSaving)
                    Spacer()
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView().tint(.white) }
                        else { Label("Salva Cliente", systemImage: "checkmark.circle") }
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(
                        LinearGradient(colors: [ASTTheme.blue, ASTTheme.purple], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 13)
                    )
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.white)
                .overlay(alignment: .top) { ASTTheme.border.frame(height: 1) }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(18)
    }

    private func editorSection<Content: View>(
        _ title: String,
        symbol: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(ASTTheme.ink)
            content()
        }
        .astCard()
    }

    private func field(
        _ title: String,
        text: Binding<String>,
        required: Bool = false,
        keyboard: UIKeyboardType = .default
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ASTTheme.muted)
                if required {
                    Text("*")
                        .foregroundStyle(ASTTheme.orange)
                }
            }
            TextField(title, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(keyboard == .emailAddress ? .never : .words)
                .autocorrectionDisabled(keyboard == .emailAddress)
                .padding(.horizontal, 13)
                .padding(.vertical, 12)
                .background(ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(ASTTheme.border, lineWidth: 1)
                }
        }
    }

    private func save() async {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        if !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !email.contains("@") {
            store.errorMessage = "Inserisci un indirizzo email valido."
            return
        }

        isSaving = true
        defer { isSaving = false }

        let values: [String: Any] = [
            "ragione_sociale": cleanName,
            "tipo_cliente": type,
            "indirizzo": address.nilIfBlank,
            "citta": city.nilIfBlank,
            "provincia": province.nilIfBlank,
            "cap": postalCode.nilIfBlank,
            "telefono": phone.nilIfBlank,
            "email": email.nilIfBlank,
            "pec": pec.nilIfBlank,
            "partita_iva": vat.nilIfBlank,
            "codice_fiscale": taxCode.nilIfBlank,
            "note": notes.nilIfBlank,
            "stato": status
        ]
        if await store.save(id: client?.id, values: values) {
            dismiss()
        }
    }
}

private extension String {
    var nilIfBlank: Any {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? NSNull() : trimmed
    }
}
