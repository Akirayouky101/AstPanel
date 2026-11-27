import Combine
import SwiftUI

@MainActor
private final class RequestStore: ObservableObject {
    @Published private(set) var requests: [AdminRequest] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    private let service: SupabaseService

    init(service: SupabaseService) {
        self.service = service
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            requests = try await service.loadRequests()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func respond(to request: AdminRequest, status: String, message: String) async -> Bool {
        errorMessage = nil
        do {
            try await service.respondToRequest(id: request.id, status: status, response: message)
            do {
                requests = try await service.loadRequests()
            } catch {
                errorMessage = "La decisione è stata registrata, ma l’elenco non si è aggiornato: \(error.localizedDescription)"
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

struct RequestManagementView: View {
    @StateObject private var store: RequestStore
    @State private var searchText = ""
    @State private var selectedStatus = "Tutte"
    @State private var selectedType = "Tutti"
    @State private var selectedPriority = "Tutte"
    @State private var selectedRequest: AdminRequest?

    private let statuses = ["Tutte", "In attesa", "In lavorazione", "Approvate", "Rifiutate", "Da verificare"]
    private let types = ["Tutti", "ferie", "permessi", "materiali", "veicoli", "straordinari"]
    private let priorities = ["Tutte", "bassa", "normale", "alta", "urgente"]
    private let metricColumns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    init(service: SupabaseService) {
        _store = StateObject(wrappedValue: RequestStore(service: service))
    }

    private var filteredRequests: [AdminRequest] {
        store.requests.filter { request in
            let statusMatches = selectedStatus == "Tutte"
                || statusCategory(request.stato) == selectedStatus
            let typeMatches = selectedType == "Tutti"
                || request.tipo.localizedCaseInsensitiveCompare(selectedType) == .orderedSame
            let priorityMatches = selectedPriority == "Tutte"
                || request.priorita?.localizedCaseInsensitiveCompare(selectedPriority) == .orderedSame
            let queryMatches = searchText.isEmpty
                || request.titolo.localizedCaseInsensitiveContains(searchText)
                || (request.descrizione ?? "").localizedCaseInsensitiveContains(searchText)
                || (request.user?.displayName ?? "").localizedCaseInsensitiveContains(searchText)
                || request.tipo.localizedCaseInsensitiveContains(searchText)
            return statusMatches && typeMatches && priorityMatches && queryMatches
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            LazyVGrid(columns: metricColumns, spacing: 12) {
                RequestMetricCard(title: "Totali", value: store.requests.count, symbol: "tray.full", tint: ASTTheme.blue)
                RequestMetricCard(title: "In attesa", value: count(for: "In attesa"), symbol: "clock", tint: ASTTheme.orange)
                RequestMetricCard(title: "Approvate", value: count(for: "Approvate"), symbol: "checkmark.circle", tint: ASTTheme.teal)
                RequestMetricCard(title: "Rifiutate", value: count(for: "Rifiutate"), symbol: "xmark.circle", tint: .red)
            }
            .padding(.horizontal, 26)

            RequestSearchField(text: $searchText)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(statuses, id: \.self) { status in
                        Button {
                            selectedStatus = status
                        } label: {
                            ASTPill(
                                title: status == "In attesa" ? "\(status) · \(pendingCount)" : status,
                                symbol: statusSymbol(status),
                                tint: status == selectedStatus ? ASTTheme.blue : ASTTheme.muted
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    Menu {
                        ForEach(types, id: \.self) { type in
                            Button(type.capitalized) { selectedType = type }
                        }
                    } label: {
                        Label(selectedType == "Tutti" ? "Tipo" : selectedType.capitalized, systemImage: "line.3.horizontal.decrease")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ASTTheme.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.white, in: Capsule())
                    }
                    Menu {
                        ForEach(priorities, id: \.self) { priority in
                            Button(priority.capitalized) { selectedPriority = priority }
                        }
                    } label: {
                        Label(selectedPriority == "Tutte" ? "Priorità" : selectedPriority.capitalized, systemImage: "flag")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ASTTheme.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.white, in: Capsule())
                    }
                }
                .padding(.horizontal, 26)
            }

            if let error = store.errorMessage, !store.requests.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 26)
            }

            if let error = store.errorMessage, store.requests.isEmpty {
                ContentUnavailableView {
                    Label("Richieste non disponibili", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Riprova") { Task { await store.load() } }
                }
            } else if store.isLoading && store.requests.isEmpty {
                ProgressView("Caricamento richieste…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredRequests.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "Nessuna richiesta" : "Nessun risultato",
                    systemImage: "tray",
                    description: Text("Le richieste dei dipendenti appariranno qui.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredRequests) { request in
                            Button { selectedRequest = request } label: {
                                RequestCardView(request: request)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.bottom, 24)
                }
                .refreshable { await store.load() }
            }
        }
        .padding(.top, 12)
        .background(ASTTheme.canvas)
        .navigationTitle("Richieste")
        .sheet(item: $selectedRequest) { request in
            RequestResponseView(request: request, store: store)
        }
        .task { await store.load() }
    }

    private var pendingCount: Int {
        store.requests.filter { statusCategory($0.stato) == "In attesa" }.count
    }

    private func count(for category: String) -> Int {
        store.requests.filter { statusCategory($0.stato) == category }.count
    }

    private func statusSymbol(_ status: String) -> String {
        switch status {
        case "In attesa": "clock"
        case "Approvate": "checkmark.circle"
        case "Rifiutate": "xmark.circle"
        case "In lavorazione": "clock.badge.checkmark"
        case "Da verificare": "questionmark.circle"
        default: "tray"
        }
    }
}

private struct RequestMetricCard: View {
    let title: String
    let value: Int
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(value.formatted())
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ASTTheme.ink)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(ASTTheme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(ASTTheme.border, lineWidth: 1)
        }
    }
}

private struct RequestSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(ASTTheme.muted)
            TextField("Cerca titolo, descrizione o dipendente", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(13)
        .background(.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(ASTTheme.border, lineWidth: 1)
        }
        .padding(.horizontal, 26)
    }
}

private struct RequestCardView: View {
    let request: AdminRequest

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: typeSymbol(request.tipo))
                .font(.title3.weight(.semibold))
                .foregroundStyle(ASTTheme.blue)
                .frame(width: 46, height: 46)
                .background(ASTTheme.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(request.titolo)
                        .font(.headline)
                        .foregroundStyle(ASTTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    ASTPill(
                        title: statusLabel(request.stato),
                        symbol: "circle.fill",
                        tint: statusTint(request.stato)
                    )
                }
                Text(request.user?.displayName ?? "Dipendente non disponibile")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ASTTheme.muted)
                HStack(spacing: 10) {
                    Text(request.tipo.replacingOccurrences(of: "_", with: " ").capitalized)
                    if let priority = request.priorita {
                        Text("·")
                        Text(priority.capitalized)
                    }
                    if let createdAt = request.createdAt {
                        Text("·")
                        Text(formattedDate(createdAt))
                    }
                }
                .font(.caption)
                .foregroundStyle(ASTTheme.muted)
                if let description = request.descrizione, !description.isEmpty {
                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(ASTTheme.ink.opacity(0.8))
                        .lineLimit(2)
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(ASTTheme.muted)
        }
        .astCard(padding: 16)
    }
}

private struct RequestResponseView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: RequestStore
    let request: AdminRequest

    @State private var response: String
    @State private var isSaving = false
    @State private var pendingDecision: String?

    init(request: AdminRequest, store: RequestStore) {
        self.request = request
        self.store = store
        _response = State(initialValue: request.risposta ?? "")
    }

    private var isPending: Bool {
        statusCategory(request.stato) == "In attesa"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ASTModalHeader(
                    title: "Dettaglio richiesta",
                    subtitle: request.user?.displayName ?? "Richiesta dipendente",
                    symbol: "tray",
                    onClose: { dismiss() }
                )

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                requestBadge(request.tipo.replacingOccurrences(of: "_", with: " ").capitalized, tint: ASTTheme.blue)
                                requestBadge(statusLabel(request.stato), tint: requestStatusTint)
                                if let priority = request.priorita {
                                    requestBadge(priority.capitalized, tint: priorityTint(priority))
                                }
                            }

                            Text(request.titolo)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Color(red: 0.12, green: 0.16, blue: 0.23))

                            if let createdAt = request.createdAt {
                                Label(formattedDate(createdAt), systemImage: "calendar")
                                    .font(.caption)
                                    .foregroundStyle(ASTTheme.muted)
                            }

                            Divider()
                            requestInfoRow("Dipendente", value: request.user?.displayName ?? "Non disponibile", symbol: "person")
                            requestInfoRow("Tipo richiesta", value: request.tipo.replacingOccurrences(of: "_", with: " ").capitalized, symbol: "square.grid.2x2")
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white, in: RoundedRectangle(cornerRadius: 15))
                        .overlay(RoundedRectangle(cornerRadius: 15).stroke(ASTTheme.border, lineWidth: 1))

                        ASTTintedSectionCard(
                            title: "Descrizione",
                            symbol: "text.alignleft",
                            tint: Color(red: 0.22, green: 0.39, blue: 0.83),
                            background: Color(red: 0.92, green: 0.95, blue: 1)
                        ) {
                            Text(request.descrizione.flatMap { $0.isEmpty ? nil : $0 } ?? "Nessuna descrizione fornita.")
                                .font(.subheadline)
                                .foregroundStyle(Color(red: 0.25, green: 0.29, blue: 0.37))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }

                        ASTTintedSectionCard(
                            title: "Risposta",
                            symbol: "bubble.left",
                            tint: Color(red: 0.44, green: 0.27, blue: 0.72),
                            background: Color(red: 0.96, green: 0.93, blue: 1)
                        ) {
                            TextEditor(text: $response)
                                .frame(minHeight: 115)
                                .scrollContentBackground(.hidden)
                                .padding(8)
                                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(red: 0.81, green: 0.75, blue: 0.91), lineWidth: 1.2))
                                .disabled(!isPending || isSaving)
                            if !isPending, !response.isEmpty {
                                Text("Risposta già registrata")
                                    .font(.caption)
                                    .foregroundStyle(ASTTheme.muted)
                            }
                        }

                        if let error = store.errorMessage {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.red)
                                .padding(13)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 700, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(red: 0.97, green: 0.97, blue: 0.98))

                if isPending {
                    HStack(spacing: 10) {
                        Button {
                            pendingDecision = "rifiutata"
                        } label: {
                            Label("Rifiuta", systemImage: "xmark.circle")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color(red: 0.78, green: 0.20, blue: 0.24))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color(red: 1, green: 0.93, blue: 0.93), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(isSaving)
                        Button {
                            pendingDecision = "approvata"
                        } label: {
                            Label("Approva", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    LinearGradient(colors: [Color(red: 0.08, green: 0.62, blue: 0.40), Color(red: 0.04, green: 0.48, blue: 0.31)], startPoint: .leading, endPoint: .trailing),
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                        }
                        .disabled(isSaving)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.white)
                    .overlay(alignment: .top) { ASTTheme.border.frame(height: 1) }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .confirmationDialog(
                pendingDecision == "approvata" ? "Approvare la richiesta?" : "Rifiutare la richiesta?",
                isPresented: Binding(
                    get: { pendingDecision != nil },
                    set: { if !$0 { pendingDecision = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let pendingDecision {
                    Button(pendingDecision == "approvata" ? "Approva" : "Rifiuta", role: pendingDecision == "rifiutata" ? .destructive : nil) {
                        Task { await respond(status: pendingDecision) }
                    }
                }
                Button("Annulla", role: .cancel) { pendingDecision = nil }
            } message: {
                Text("La decisione verrà registrata nella richiesta e comunicata al dipendente.")
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(18)
    }

    private var requestStatusTint: Color {
        switch statusCategory(request.stato) {
        case "Approvate": ASTTheme.teal
        case "Rifiutate": .red
        case "In lavorazione": ASTTheme.blue
        default: ASTTheme.orange
        }
    }

    private func priorityTint(_ priority: String) -> Color {
        switch priority.lowercased() {
        case "urgente", "alta": .red
        case "normale", "media": ASTTheme.orange
        default: ASTTheme.teal
        }
    }

    private func requestBadge(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.10), in: Capsule())
    }

    private func requestInfoRow(_ title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(ASTTheme.muted)
                .frame(width: 18)
            Text(title)
                .font(.caption)
                .foregroundStyle(ASTTheme.muted)
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ASTTheme.ink)
        }
    }

    private func respond(status: String) async {
        isSaving = true
        defer { isSaving = false }
        if await store.respond(to: request, status: status, message: response) {
            dismiss()
        }
    }
}

private func statusCategory(_ status: String?) -> String {
    switch status?.lowercased() {
    case nil, "pending", "in_attesa", "pendente": "In attesa"
    case "in_lavorazione": "In lavorazione"
    case "approved", "approvata": "Approvate"
    case "rejected", "rifiutata": "Rifiutate"
    default: "Da verificare"
    }
}

private func statusLabel(_ status: String?) -> String {
    switch statusCategory(status) {
    case "Approvate": "Approvata"
    case "Rifiutate": "Rifiutata"
    case "In lavorazione": "In lavorazione"
    case "Da verificare": "Da verificare"
    default: "In attesa"
    }
}

private func statusTint(_ status: String?) -> Color {
    switch statusCategory(status) {
    case "Approvate": ASTTheme.teal
    case "Rifiutate": ASTTheme.orange
    case "In lavorazione": ASTTheme.orange
    case "Da verificare": ASTTheme.muted
    default: ASTTheme.blue
    }
}

private func typeSymbol(_ type: String) -> String {
    switch type.lowercased() {
    case "ferie": "sun.max"
    case "permessi": "calendar"
    case "materiali": "shippingbox"
    case "veicoli": "car"
    case "straordinari": "clock.arrow.circlepath"
    default: "doc.text"
    }
}

private func formattedDate(_ value: String) -> String {
    let formatter = ISO8601DateFormatter()
    guard let date = formatter.date(from: value) else { return value }
    let output = DateFormatter()
    output.locale = Locale(identifier: "it_IT")
    output.dateStyle = .medium
    output.timeStyle = .short
    return output.string(from: date)
}
