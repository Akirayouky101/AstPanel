import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class CommunicationStore: ObservableObject {
    @Published private(set) var communications: [AdminCommunication] = []
    @Published private(set) var users: [AdminUser] = []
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
            async let communications = service.loadCommunications()
            async let users = service.loadUsers()
            self.communications = try await communications
            self.users = try await users
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func save(id: UUID?, values: [String: Any]) async -> Bool {
        errorMessage = nil
        do {
            try await service.saveCommunication(id: id, values: values)
            await load()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func delete(_ communication: AdminCommunication) async {
        errorMessage = nil
        do {
            try await service.deleteCommunication(id: communication.id)
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func send(_ communication: AdminCommunication) async {
        _ = await save(id: communication.id, values: [
            "stato": "inviata",
            "data_invio": ISO8601DateFormatter().string(from: Date())
        ])
    }

    func upload(_ file: CommunicationUpload) async throws -> CommunicationAttachment {
        try await service.uploadCommunicationAttachment(file)
    }
}

private struct CommunicationEditorRoute: Identifiable {
    let id = UUID()
    let communication: AdminCommunication?
    let presetType: String?
    let presetPriority: String?
    let presetTitle: String?
}

private enum CommunicationAction {
    case send(AdminCommunication)
    case delete(AdminCommunication)

    var title: String {
        switch self {
        case .send: "Inviare questa comunicazione?"
        case .delete: "Eliminare questa comunicazione?"
        }
    }
}

struct CommunicationManagementView: View {
    @StateObject private var store: CommunicationStore
    @State private var searchText = ""
    @State private var typeFilter = "Tutti"
    @State private var statusFilter = "Tutti"
    @State private var priorityFilter = "Tutte"
    @State private var selectedCommunication: AdminCommunication?
    @State private var editorRoute: CommunicationEditorRoute?
    @State private var pendingAction: CommunicationAction?

    private let types = ["Tutti", "annuncio", "newsletter", "evento", "formazione", "procedura", "sondaggio"]
    private let states = ["Tutti", "bozza", "programmata", "inviata"]
    private let priorities = ["Tutte", "alta", "media", "bassa"]

    init(service: SupabaseService) {
        _store = StateObject(wrappedValue: CommunicationStore(service: service))
    }

    private var filteredCommunications: [AdminCommunication] {
        store.communications.filter { communication in
            let matchesSearch = searchText.isEmpty
                || (communication.titolo ?? "").localizedCaseInsensitiveContains(searchText)
                || communication.bodyText.localizedCaseInsensitiveContains(searchText)
                || (communication.tipo ?? "").localizedCaseInsensitiveContains(searchText)
            let matchesType = typeFilter == "Tutti" || communication.tipo == typeFilter
            let matchesStatus = statusFilter == "Tutti" || communication.stato == statusFilter
            let matchesPriority = priorityFilter == "Tutte" || communication.priorita == priorityFilter
            return matchesSearch && matchesType && matchesStatus && matchesPriority
        }
    }

    private var sentTodayCount: Int {
        store.communications.filter { communication in
            guard communication.stato == "inviata",
                  let sentDate = communication.dataInvio.flatMap(parseDate) else { return false }
            return Calendar.current.isDateInToday(sentDate)
        }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ASTSectionHeading(
                    title: "Sistema Comunicazioni",
                    subtitle: "Gestisci annunci e comunicazioni aziendali",
                    trailing: AnyView(
                        Button {
                            presentComposer()
                        } label: {
                            Label("Nuova", systemImage: "plus")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .foregroundStyle(.white)
                                .background(
                                    LinearGradient(colors: [ASTTheme.blue, ASTTheme.purple], startPoint: .leading, endPoint: .trailing),
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                        }
                    )
                )

                statistics
                quickActions
                filters

                if let error = store.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                }

                if store.isLoading && store.communications.isEmpty {
                    ProgressView("Caricamento comunicazioni…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if filteredCommunications.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "Nessuna comunicazione" : "Nessun risultato",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("Crea una comunicazione o modifica i filtri di ricerca.")
                    )
                    .frame(minHeight: 220)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredCommunications) { communication in
                            CommunicationRow(
                                communication: communication,
                                onOpen: { selectedCommunication = communication },
                                onEdit: { presentComposer(communication) },
                                onSend: { pendingAction = .send(communication) },
                                onDelete: { pendingAction = .delete(communication) }
                            )
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(red: 0.97, green: 0.97, blue: 0.98))
        .navigationTitle("Comunicazioni")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await store.load() } } label: {
                    Label("Aggiorna", systemImage: "arrow.clockwise")
                }
                .disabled(store.isLoading)
            }
        }
        .refreshable { await store.load() }
        .sheet(item: $editorRoute) { route in
            CommunicationComposerView(
                communication: route.communication,
                presetType: route.presetType,
                presetPriority: route.presetPriority,
                presetTitle: route.presetTitle,
                store: store
            )
        }
        .sheet(item: $selectedCommunication) { communication in
            CommunicationDetailView(
                communication: communication,
                users: store.users,
                onEdit: { presentComposer(communication) }
            )
        }
        .confirmationDialog(
            pendingAction?.title ?? "",
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            switch pendingAction {
            case .send(let communication):
                Button("Invia ora", systemImage: "paperplane.fill") {
                    Task { await store.send(communication) }
                }
            case .delete(let communication):
                Button("Elimina", role: .destructive) {
                    Task { await store.delete(communication) }
                }
            case nil:
                EmptyView()
            }
            Button("Annulla", role: .cancel) { pendingAction = nil }
        } message: {
            if case .delete = pendingAction {
                Text("L’operazione non può essere annullata.")
            } else {
                Text("La comunicazione sarà inviata ai destinatari selezionati.")
            }
        }
        .task { await store.load() }
    }

    private var statistics: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            CommunicationMetric(title: "Totali", value: store.communications.count, symbol: "bubble.left.and.bubble.right", tint: ASTTheme.blue)
            CommunicationMetric(title: "Inviate oggi", value: sentTodayCount, symbol: "paperplane", tint: .green)
            CommunicationMetric(title: "Programmate", value: store.communications.filter { $0.stato == "programmata" }.count, symbol: "clock", tint: ASTTheme.orange)
            CommunicationMetric(title: "Bozze", value: store.communications.filter { $0.stato == "bozza" }.count, symbol: "doc.text", tint: ASTTheme.muted)
        }
    }

    private var quickActions: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
            QuickCommunicationAction(
                title: "Annuncio urgente",
                subtitle: "Comunicazione immediata",
                symbol: "megaphone.fill",
                colors: [ASTTheme.blue, ASTTheme.purple]
            ) {
                presentComposer(type: "annuncio", priority: "alta", title: "Annuncio Urgente")
            }
            QuickCommunicationAction(
                title: "Newsletter",
                subtitle: "Aggiornamenti aziendali",
                symbol: "newspaper.fill",
                colors: [.green, ASTTheme.teal]
            ) {
                presentComposer(type: "newsletter", priority: "media", title: "Newsletter")
            }
            QuickCommunicationAction(
                title: "Invito evento",
                subtitle: "Meeting e formazione",
                symbol: "calendar",
                colors: [.purple, ASTTheme.blue]
            ) {
                presentComposer(type: "evento", priority: "media", title: "Invito Evento")
            }
        }
    }

    private var filters: some View {
        VStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(ASTTheme.muted)
                TextField("Cerca comunicazioni…", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(ASTTheme.muted)
                    }
                }
            }
            .padding(12)
            .background(Color(red: 0.97, green: 0.97, blue: 0.98), in: RoundedRectangle(cornerRadius: 12))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { filterPickers }
                VStack(alignment: .leading, spacing: 8) { filterPickers }
            }
        }
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(ASTTheme.border, lineWidth: 1) }
    }

    @ViewBuilder
    private var filterPickers: some View {
        filterMenu("Tipo", value: $typeFilter, options: types, symbol: "tag")
        filterMenu("Stato", value: $statusFilter, options: states, symbol: "square.stack")
        filterMenu("Priorità", value: $priorityFilter, options: priorities, symbol: "flag")
    }

    private func filterMenu(_ title: String, value: Binding<String>, options: [String], symbol: String) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button(option.capitalized) { value.wrappedValue = option }
            }
        } label: {
            Label(value.wrappedValue == "Tutti" || value.wrappedValue == "Tutte" ? title : value.wrappedValue.capitalized, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ASTTheme.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(ASTTheme.canvas, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func presentComposer(
        _ communication: AdminCommunication? = nil,
        type: String? = nil,
        priority: String? = nil,
        title: String? = nil
    ) {
        selectedCommunication = nil
        editorRoute = CommunicationEditorRoute(
            communication: communication,
            presetType: type,
            presetPriority: priority,
            presetTitle: title
        )
    }
}

private struct CommunicationMetric: View {
    let title: String
    let value: Int
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 39, height: 39)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ASTTheme.muted)
                Text(value.formatted())
                    .font(.title3.weight(.bold))
                    .foregroundStyle(ASTTheme.ink)
            }
            Spacer(minLength: 0)
        }
        .astCard(padding: 13)
    }
}

private struct QuickCommunicationAction: View {
    let title: String
    let subtitle: String
    let symbol: String
    let colors: [Color]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .frame(width: 42, height: 42)
                    .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.bold))
                    Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.82))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(15)
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

private struct CommunicationRow: View {
    let communication: AdminCommunication
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onSend: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: 13) {
                    Image(systemName: communicationSymbol(communication.tipo))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(ASTTheme.blue)
                        .frame(width: 42, height: 42)
                        .background(ASTTheme.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(communication.titolo ?? "Senza titolo")
                                .font(.headline)
                                .foregroundStyle(ASTTheme.ink)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            CommunicationStatusBadge(status: communication.stato)
                        }
                        Text(communication.bodyText)
                            .font(.subheadline)
                            .foregroundStyle(ASTTheme.muted)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 8) {
                            Text(communication.publisher?.email ?? "Sistema")
                            Text("·")
                            Text(formatCommunicationDate(communication.createdAt))
                            Text("·")
                            Text((communication.tipo ?? "generale").capitalized)
                            Text("·")
                            Text(communication.destinatari ?? "tutti")
                            if !(communication.allegati?.files ?? []).isEmpty {
                                Image(systemName: "paperclip")
                                Text("\(communication.allegati?.files.count ?? 0)")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(ASTTheme.muted)
                        HStack(spacing: 8) {
                            CommunicationStatusBadge(status: communication.priorita, isPriority: true)
                            if communication.stato == "inviata" {
                                Label("\(communication.lettaDa?.count ?? 0) lette", systemImage: "eye")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(ASTTheme.teal)
                                Label("\(communication.archiviataDa?.count ?? 0) archiviate", systemImage: "archivebox")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(ASTTheme.blue)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button("Apri dettaglio", systemImage: "eye", action: onOpen)
                Button("Modifica", systemImage: "pencil", action: onEdit)
                if communication.stato != "inviata" {
                    Button("Invia ora", systemImage: "paperplane", action: onSend)
                }
                Divider()
                Button("Elimina", systemImage: "trash", role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .foregroundStyle(ASTTheme.muted)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Azioni comunicazione")
        }
        .astCard(padding: 15)
    }
}

private struct CommunicationStatusBadge: View {
    let status: String?
    var isPriority = false

    var body: some View {
        let tint: Color = {
            if isPriority {
                switch status {
                case "alta": .red
                case "bassa": .green
                default: ASTTheme.orange
                }
            } else {
                switch status {
                case "inviata": .green
                case "programmata": ASTTheme.orange
                default: ASTTheme.muted
                }
            }
        }()
        Label((status ?? "bozza").capitalized, systemImage: isPriority ? "flag.fill" : "circle.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(tint.opacity(0.10), in: Capsule())
    }
}

private struct CommunicationComposerView: View {
    @Environment(\.dismiss) private var dismiss

    let communication: AdminCommunication?
    let presetType: String?
    let presetPriority: String?
    let presetTitle: String?
    @ObservedObject var store: CommunicationStore

    @State private var title = ""
    @State private var type = "annuncio"
    @State private var priority = "media"
    @State private var recipientType = "tutti"
    @State private var selectedUsers: Set<UUID> = []
    @State private var content = ""
    @State private var attachments: [CommunicationAttachment] = []
    @State private var hasSchedule = false
    @State private var scheduledDate = Date()
    @State private var surveyQuestion = ""
    @State private var surveyOptions = ["", ""]
    @State private var allowsMultipleAnswers = false
    @State private var showingFileImporter = false
    @State private var showingPreview = false
    @State private var isSaving = false

    private let types = ["annuncio", "newsletter", "evento", "formazione", "procedura", "sondaggio"]
    private let priorities = ["bassa", "media", "alta"]

    init(
        communication: AdminCommunication?,
        presetType: String?,
        presetPriority: String?,
        presetTitle: String?,
        store: CommunicationStore
    ) {
        self.communication = communication
        self.presetType = presetType
        self.presetPriority = presetPriority
        self.presetTitle = presetTitle
        self.store = store
        _title = State(initialValue: communication?.titolo ?? presetTitle ?? "")
        _type = State(initialValue: communication?.tipo ?? presetType ?? "annuncio")
        _priority = State(initialValue: communication?.priorita ?? presetPriority ?? "media")
        _recipientType = State(initialValue: communication?.destinatari ?? "tutti")
        _selectedUsers = State(initialValue: Set(communication?.specificRecipientIDs ?? []))
        _content = State(initialValue: communication?.bodyText ?? "")
        _attachments = State(initialValue: communication?.allegati?.files ?? [])
        if let scheduled = communication?.dataProgrammata.flatMap(parseDate) {
            _hasSchedule = State(initialValue: true)
            _scheduledDate = State(initialValue: scheduled)
        }
        if let survey = communication?.opzioniSondaggio {
            _surveyQuestion = State(initialValue: survey.domanda ?? "")
            _surveyOptions = State(initialValue: survey.opzioni.isEmpty ? ["", ""] : survey.opzioni)
            _allowsMultipleAnswers = State(initialValue: survey.multipla ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ASTModalHeader(
                    title: communication == nil ? "Nuova Comunicazione" : "Modifica Comunicazione",
                    subtitle: "Destinatari, contenuto e invio",
                    symbol: "bubble.left.and.bubble.right",
                    onClose: { dismiss() }
                )

                ScrollView {
                    VStack(spacing: 12) {
                        ASTTintedSectionCard(
                            title: "Contenuto",
                            symbol: "text.alignleft",
                            tint: Color(red: 0.20, green: 0.40, blue: 0.84),
                            background: Color(red: 0.92, green: 0.95, blue: 1)
                        ) {
                            communicationField("Titolo", text: $title)
                            HStack(spacing: 10) {
                                communicationMenu(title: "Tipo", selection: $type, options: types)
                                communicationMenu(title: "Priorità", selection: $priority, options: priorities)
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Messaggio")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ASTTheme.muted)
                                TextEditor(text: $content)
                                    .frame(minHeight: 155)
                                    .scrollContentBackground(.hidden)
                                    .padding(8)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(red: 0.78, green: 0.82, blue: 0.91), lineWidth: 1.2))
                            }
                        }

                        ASTTintedSectionCard(
                            title: "Destinatari",
                            symbol: "person.2",
                            tint: Color(red: 0.45, green: 0.27, blue: 0.72),
                            background: Color(red: 0.96, green: 0.93, blue: 1)
                        ) {
                            VStack(spacing: 8) {
                                ForEach([
                                    ("tutti", "Tutti i dipendenti", "person.3"),
                                    ("admin", "Solo manager", "person.badge.key"),
                                    ("specifici", "Utenti specifici", "person.crop.circle.badge.checkmark")
                                ], id: \.0) { value, label, symbol in
                                    Button {
                                        recipientType = value
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: recipientType == value ? "largecircle.fill.circle" : "circle")
                                                .foregroundStyle(recipientType == value ? ASTTheme.purple : ASTTheme.muted)
                                            Image(systemName: symbol)
                                                .foregroundStyle(ASTTheme.muted)
                                            Text(label)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(ASTTheme.ink)
                                            Spacer()
                                        }
                                        .padding(10)
                                        .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            if recipientType == "specifici" {
                                HStack {
                                    Text("\(selectedUsers.count) selezionati")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(ASTTheme.purple)
                                    Spacer()
                                    Button("Tutti") { selectedUsers = Set(store.users.map(\.id)) }
                                        .font(.caption.weight(.semibold))
                                    Button("Nessuno") { selectedUsers.removeAll() }
                                        .font(.caption.weight(.semibold))
                                }
                                ScrollView {
                                    VStack(spacing: 0) {
                                        ForEach(store.users) { user in
                                            Button {
                                                if selectedUsers.contains(user.id) {
                                                    selectedUsers.remove(user.id)
                                                } else {
                                                    selectedUsers.insert(user.id)
                                                }
                                            } label: {
                                                HStack {
                                                    VStack(alignment: .leading, spacing: 3) {
                                                        Text(user.displayName).foregroundStyle(ASTTheme.ink)
                                                        Text(user.email).font(.caption).foregroundStyle(ASTTheme.muted)
                                                    }
                                                    Spacer()
                                                    Image(systemName: selectedUsers.contains(user.id) ? "checkmark.circle.fill" : "circle")
                                                        .foregroundStyle(selectedUsers.contains(user.id) ? ASTTheme.blue : ASTTheme.muted)
                                                }
                                                .padding(10)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            if user.id != store.users.last?.id {
                                                Divider()
                                            }
                                        }
                                    }
                                }
                                .frame(height: min(CGFloat(store.users.count) * 52, 200))
                                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            }
                        }

                        if type == "sondaggio" {
                            ASTTintedSectionCard(
                                title: "Sondaggio",
                                symbol: "chart.bar",
                                tint: Color(red: 0.08, green: 0.50, blue: 0.49),
                                background: Color(red: 0.91, green: 0.97, blue: 0.96)
                            ) {
                                communicationField("Domanda", text: $surveyQuestion)
                                Toggle("Consenti risposte multiple", isOn: $allowsMultipleAnswers)
                                    .tint(ASTTheme.teal)
                                ForEach(surveyOptions.indices, id: \.self) { index in
                                    HStack {
                                        communicationField("Opzione \(index + 1)", text: $surveyOptions[index])
                                        if surveyOptions.count > 2 {
                                            Button(role: .destructive) { surveyOptions.remove(at: index) } label: {
                                                Image(systemName: "minus.circle.fill")
                                            }
                                        }
                                    }
                                }
                                Button {
                                    surveyOptions.append("")
                                } label: {
                                    Label("Aggiungi opzione", systemImage: "plus.circle.fill")
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                        }

                        ASTTintedSectionCard(
                            title: "Programmazione e allegati",
                            symbol: "paperclip",
                            tint: Color(red: 0.78, green: 0.40, blue: 0.07),
                            background: Color(red: 1, green: 0.95, blue: 0.89)
                        ) {
                            Toggle("Programma invio", isOn: $hasSchedule)
                                .tint(ASTTheme.orange)
                            if hasSchedule {
                                DatePicker("Data e ora", selection: $scheduledDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                                    .datePickerStyle(.compact)
                            }
                            Button {
                                showingFileImporter = true
                            } label: {
                                Label("Aggiungi allegati", systemImage: "paperclip")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(11)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 9))
                            }
                            ForEach(attachments) { attachment in
                                HStack(spacing: 8) {
                                    Image(systemName: "doc")
                                        .foregroundStyle(ASTTheme.blue)
                                    Text(attachment.name).lineLimit(1)
                                    Spacer()
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(attachment.size ?? 0), countStyle: .file))
                                        .font(.caption)
                                        .foregroundStyle(ASTTheme.muted)
                                    Button(role: .destructive) {
                                        attachments.removeAll { $0.id == attachment.id }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                    }
                                }
                                .font(.caption)
                                .padding(9)
                                .background(.white, in: RoundedRectangle(cornerRadius: 8))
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
                    .padding(14)
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(red: 0.97, green: 0.97, blue: 0.98))

                HStack(spacing: 10) {
                    Button("Annulla") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.muted)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 12)
                        .disabled(isSaving)
                    Button {
                        showingPreview = true
                    } label: {
                        Label("Anteprima", systemImage: "eye")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ASTTheme.blue)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 13)
                            .background(ASTTheme.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                    }
                    .disabled(title.trimmed.isEmpty || content.trimmed.isEmpty)
                    Spacer(minLength: 0)
                    Menu {
                        Button("Salva bozza", systemImage: "doc.text") {
                            Task { await save(status: "bozza") }
                        }
                        Button("Programma", systemImage: "clock") {
                            Task { await save(status: "programmata") }
                        }
                        Button("Invia ora", systemImage: "paperplane.fill") {
                            Task { await save(status: "inviata") }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            if isSaving { ProgressView().tint(.white) }
                            else { Label("Salva / invia", systemImage: "paperplane.fill") }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(LinearGradient(colors: [ASTTheme.blue, ASTTheme.purple], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(isSaving || title.trimmed.isEmpty || content.trimmed.isEmpty)
                    .opacity(isSaving || title.trimmed.isEmpty || content.trimmed.isEmpty ? 0.55 : 1)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(.white)
                .overlay(alignment: .top) { ASTTheme.border.frame(height: 1) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.data],
                allowsMultipleSelection: true,
                onCompletion: handleImportedFiles
            )
            .sheet(isPresented: $showingPreview) {
                CommunicationPreviewView(
                    title: title,
                    type: type,
                    priority: priority,
                    recipients: recipientType,
                    content: content,
                    attachments: attachments
                )
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(18)
    }

    private func communicationField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .padding(11)
            .background(.white, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
    }

    private func communicationMenu(
        title: String,
        selection: Binding<String>,
        options: [String]
    ) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button(option.capitalized) { selection.wrappedValue = option }
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.caption).foregroundStyle(ASTTheme.muted)
                HStack {
                    Text(selection.wrappedValue.capitalized)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.ink)
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(ASTTheme.muted)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
        }
    }

    private func handleImportedFiles(_ result: Result<[URL], Error>) {
        Task {
            do {
                let urls = try result.get()
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    let upload = CommunicationUpload(
                        name: url.lastPathComponent,
                        mimeType: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream",
                        data: data
                    )
                    attachments.append(try await store.upload(upload))
                }
            } catch {
                store.errorMessage = error.localizedDescription
            }
        }
    }

    private func save(status: String) async {
        guard !isSaving else { return }
        guard recipientType != "specifici" || !selectedUsers.isEmpty else {
            store.errorMessage = "Seleziona almeno un destinatario."
            return
        }
        guard status != "programmata" || hasSchedule else {
            store.errorMessage = "Imposta data e ora per programmare l’invio."
            return
        }
        guard type != "sondaggio" || surveyOptions.filter({ !$0.trimmed.isEmpty }).count >= 2 else {
            store.errorMessage = "Un sondaggio deve contenere almeno due opzioni."
            return
        }

        isSaving = true
        defer { isSaving = false }
        var values: [String: Any] = [
            "titolo": title.trimmed,
            "tipo": type,
            "priorita": priority,
            "contenuto": content,
            "destinatari": recipientType,
            "destinatari_specifici": recipientType == "specifici" ? selectedUsers.map(\.uuidString) : [],
            "allegati": attachments.map { attachment in
                [
                    "path": attachment.path ?? "",
                    "url": attachment.url ?? "",
                    "name": attachment.name,
                    "size": attachment.size ?? 0,
                    "type": attachment.type ?? "application/octet-stream"
                ]
            },
            "stato": status,
            "data_programmata": hasSchedule ? ISO8601DateFormatter().string(from: scheduledDate) : NSNull(),
            "data_invio": status == "inviata" ? ISO8601DateFormatter().string(from: Date()) : NSNull()
        ]
        if type == "sondaggio" {
            values["opzioni_sondaggio"] = [
                "domanda": surveyQuestion.trimmed.isEmpty ? "Fai la tua scelta:" : surveyQuestion.trimmed,
                "opzioni": surveyOptions.map(\.trimmed).filter { !$0.isEmpty },
                "multipla": allowsMultipleAnswers
            ]
            if communication == nil {
                values["risposte_sondaggio"] = []
            }
        }

        if await store.save(id: communication?.id, values: values) {
            dismiss()
        }
    }
}

private struct CommunicationPreviewView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let type: String
    let priority: String
    let recipients: String
    let content: String
    let attachments: [CommunicationAttachment]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(ASTTheme.ink)
                    HStack(spacing: 8) {
                        ASTPill(title: type.capitalized, symbol: communicationSymbol(type))
                        ASTPill(title: priority.capitalized, symbol: "flag", tint: ASTTheme.orange)
                        ASTPill(title: recipients.capitalized, symbol: "person.2")
                    }
                    Divider()
                    Text(content)
                        .font(.body)
                        .foregroundStyle(ASTTheme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !attachments.isEmpty {
                        Divider()
                        ForEach(attachments) { attachment in
                            Label(attachment.name, systemImage: "paperclip")
                                .font(.subheadline)
                        }
                    }
                }
                .padding(24)
            }
            .navigationTitle("Anteprima")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Chiudi") { dismiss() }
                }
            }
        }
    }
}

private struct CommunicationDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let communication: AdminCommunication
    let users: [AdminUser]
    let onEdit: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            CommunicationStatusBadge(status: communication.stato)
                            CommunicationStatusBadge(status: communication.priorita, isPriority: true)
                            Spacer()
                            Text((communication.tipo ?? "generale").capitalized)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(ASTTheme.muted)
                        }
                        Text(communication.titolo ?? "Senza titolo")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(ASTTheme.ink)
                        HStack(spacing: 6) {
                            Text(communication.publisher?.email ?? "Sistema")
                            Text("·")
                            Text(formatCommunicationDate(communication.createdAt))
                        }
                        .font(.caption)
                        .foregroundStyle(ASTTheme.muted)
                    }
                    .astCard()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Messaggio").font(.headline)
                        Text(communication.bodyText)
                            .font(.body)
                            .foregroundStyle(ASTTheme.ink.opacity(0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .astCard()

                    VStack(alignment: .leading, spacing: 12) {
                        Label("Destinatari: \((communication.destinatari ?? "tutti").capitalized)", systemImage: "person.2")
                            .font(.headline)
                        if communication.destinatari == "specifici" {
                            ForEach(communication.specificRecipientIDs, id: \.self) { id in
                                Text(users.first(where: { $0.id == id })?.displayName ?? "Utente")
                                    .font(.subheadline)
                                    .foregroundStyle(ASTTheme.muted)
                            }
                        }
                    }
                    .astCard()

                    if !communication.isNilOrEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Allegati").font(.headline)
                            ForEach(communication.allegati?.files ?? []) { attachment in
                                if let url = attachment.url.flatMap(URL.init(string:)) {
                                    Link(destination: url) {
                                        Label(attachment.name, systemImage: "paperclip")
                                    }
                                } else {
                                    Label(attachment.name, systemImage: "doc")
                                        .foregroundStyle(ASTTheme.muted)
                                }
                            }
                        }
                        .astCard()
                    }

                    if communication.stato == "inviata" {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Letture · \(communication.lettaDa?.count ?? 0)", systemImage: "eye")
                                .font(.headline)
                            ForEach(communication.lettaDa ?? [], id: \.self) { id in
                                Text(users.first(where: { $0.id == id })?.displayName ?? "Utente")
                                    .font(.subheadline)
                                    .foregroundStyle(ASTTheme.muted)
                            }
                            Label("Archiviate · \(communication.archiviataDa?.count ?? 0)", systemImage: "archivebox")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ASTTheme.blue)
                        }
                        .astCard()
                    }
                }
                .padding(22)
            }
            .background(ASTTheme.canvas)
            .navigationTitle("Dettaglio comunicazione")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Modifica", systemImage: "pencil", action: onEdit)
                }
            }
        }
    }
}

private extension AdminCommunication {
    var isNilOrEmpty: Bool { (allegati?.files ?? []).isEmpty }
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private func communicationSymbol(_ type: String?) -> String {
    switch type?.lowercased() {
    case "newsletter": "newspaper"
    case "evento": "calendar"
    case "formazione": "graduationcap"
    case "procedura": "list.clipboard"
    case "sondaggio": "chart.bar"
    default: "megaphone"
    }
}

private func formatCommunicationDate(_ value: String?) -> String {
    guard let value, let date = parseDate(value) else { return "Data non disponibile" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "it_IT")
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter.string(from: date)
}

private func parseDate(_ value: String) -> Date? {
    ISO8601DateFormatter().date(from: value)
        ?? ISO8601DateFormatter.withFractionalSeconds.date(from: value)
}

private extension ISO8601DateFormatter {
    static var withFractionalSeconds: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}
