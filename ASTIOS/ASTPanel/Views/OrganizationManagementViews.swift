import Combine
import SwiftUI
import UIKit

@MainActor
private final class OrganizationStore: ObservableObject {
    @Published private(set) var users: [AdminUser] = []
    @Published private(set) var teams: [AdminTeam] = []
    @Published private(set) var suppliers: [AdminSupplier] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published var temporaryPassword: String?

    private let service: SupabaseService

    init(service: SupabaseService) {
        self.service = service
    }

    func loadUsers() async {
        await load { users = try await service.loadUsers() }
    }

    func loadTeams() async {
        await load { teams = try await service.loadTeams() }
    }

    func loadSuppliers() async {
        await load { suppliers = try await service.loadSuppliers() }
    }

    func saveUser(id: UUID?, values: [String: Any]) async -> Bool {
        errorMessage = nil
        do {
            temporaryPassword = try await service.saveUser(id: id, values: values)
            users = try await service.loadUsers()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func deleteUser(_ user: AdminUser) async -> Bool {
        errorMessage = nil
        do {
            try await service.deleteUser(id: user.id)
            users = try await service.loadUsers()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func saveTeam(
        id: UUID?,
        name: String,
        description: String,
        color: String,
        memberIDs: [UUID]
    ) async -> Bool {
        errorMessage = nil
        do {
            try await service.saveTeam(
                id: id,
                name: name,
                description: description,
                color: color,
                memberIDs: memberIDs
            )
            teams = try await service.loadTeams()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func deleteTeam(_ team: AdminTeam) async -> Bool {
        errorMessage = nil
        do {
            try await service.deleteTeam(id: team.id)
            teams = try await service.loadTeams()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func saveSupplier(id: UUID?, values: [String: Any]) async -> Bool {
        errorMessage = nil
        do {
            try await service.saveSupplier(id: id, values: values)
            suppliers = try await service.loadSuppliers()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func load(_ operation: () async throws -> Void) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            try await operation()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct UserManagementView: View {
    @StateObject private var store: OrganizationStore
    @State private var searchText = ""
    @State private var selectedUser: AdminUser?
    @State private var isCreatingUser = false
    @State private var deleteCandidate: AdminUser?
    @State private var showingTemporaryPassword = false

    init(service: SupabaseService) {
        _store = StateObject(wrappedValue: OrganizationStore(service: service))
    }

    private var filteredUsers: [AdminUser] {
        guard !searchText.isEmpty else { return store.users }
        return store.users.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchText)
                || $0.email.localizedCaseInsensitiveContains(searchText)
                || $0.ruolo.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            directorySearch(text: $searchText, prompt: "Cerca nome, email o ruolo")
            HStack {
                ASTPill(title: "\(filteredUsers.count) utenti", symbol: "person.2")
                Spacer()
            }
            .padding(.horizontal, 26)

            if store.isLoading && store.users.isEmpty {
                ProgressView("Caricamento utenti…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = store.errorMessage, store.users.isEmpty {
                ContentUnavailableView {
                    Label("Utenti non disponibili", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Riprova") { Task { await store.loadUsers() } }
                }
            } else if filteredUsers.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "Nessun utente" : "Nessun risultato",
                    systemImage: searchText.isEmpty ? "person.2" : "magnifyingglass",
                    description: Text("Non ci sono account corrispondenti alla ricerca.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredUsers) { user in
                            HStack(spacing: 12) {
                                directoryAvatar(user.displayName, tint: ASTTheme.blue)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(user.displayName)
                                        .font(.headline)
                                        .foregroundStyle(ASTTheme.ink)
                                    Text(user.email)
                                        .font(.subheadline)
                                        .foregroundStyle(ASTTheme.muted)
                                        .lineLimit(1)
                                    HStack(spacing: 8) {
                                        ASTPill(title: user.ruolo.capitalized, symbol: "person.badge.key", tint: roleTint(user.ruolo))
                                        Text(user.stato?.capitalized ?? "Attivo")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(ASTTheme.muted)
                                    }
                                }
                                Spacer(minLength: 0)
                                Menu {
                                    Button {
                                        selectedUser = user
                                    } label: {
                                        Label("Modifica", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        deleteCandidate = user
                                    } label: {
                                        Label("Elimina", systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.title3)
                                        .foregroundStyle(ASTTheme.muted)
                                        .padding(8)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("Azioni per \(user.displayName)")
                            }
                            .astCard(padding: 15)
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.bottom, 24)
                }
                .refreshable { await store.loadUsers() }
            }
        }
        .padding(.top, 12)
        .background(ASTTheme.canvas)
        .navigationTitle("Utenti")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isCreatingUser = true } label: {
                    Label("Nuovo utente", systemImage: "plus")
                }
            }
        }
        .sheet(item: $selectedUser) { user in
            UserEditorView(user: user, store: store) {
                showingTemporaryPassword = store.temporaryPassword != nil
            }
        }
        .sheet(isPresented: $isCreatingUser) {
            UserEditorView(user: nil, store: store) {
                showingTemporaryPassword = store.temporaryPassword != nil
            }
        }
        .confirmationDialog(
            "Eliminare \(deleteCandidate?.displayName ?? "questo utente")?",
            isPresented: Binding(get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } }),
            titleVisibility: .visible
        ) {
            Button("Elimina utente e accesso", role: .destructive) {
                guard let deleteCandidate else { return }
                Task { await store.deleteUser(deleteCandidate) }
            }
            Button("Annulla", role: .cancel) { deleteCandidate = nil }
        } message: {
            Text("L’account Auth e il relativo profilo verranno eliminati.")
        }
        .alert("Utente creato", isPresented: $showingTemporaryPassword) {
            Button("OK", role: .cancel) {
                store.temporaryPassword = nil
            }
        } message: {
            Text("Password temporanea: \(store.temporaryPassword ?? "")\nComunicala all’utente in modo sicuro.")
        }
        .task { await store.loadUsers() }
    }

    private func roleTint(_ role: String) -> Color {
        ["titolare", "segreteria", "tecnico", "admin", "amministratore"].contains(role.lowercased())
            ? ASTTheme.blue
            : ASTTheme.teal
    }
}

private struct UserEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: OrganizationStore
    let user: AdminUser?
    let onCreated: () -> Void

    @State private var name: String
    @State private var surname: String
    @State private var email: String
    @State private var phone: String
    @State private var role: String
    @State private var status: String
    @State private var password = ""
    @State private var isSaving = false

    private let roles = ["titolare", "segreteria", "tecnico", "dipendente", "esterno"]

    init(user: AdminUser?, store: OrganizationStore, onCreated: @escaping () -> Void) {
        self.user = user
        self.store = store
        self.onCreated = onCreated
        _name = State(initialValue: user?.nome ?? "")
        _surname = State(initialValue: user?.cognome ?? "")
        _email = State(initialValue: user?.email ?? "")
        _phone = State(initialValue: user?.telefono ?? "")
        _role = State(initialValue: user?.ruolo ?? "dipendente")
        _status = State(initialValue: user?.stato ?? "attivo")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ASTModalHeader(
                    title: user == nil ? "Aggiungi Utente" : "Modifica Utente",
                    subtitle: "Dati, ruolo e stato dell’account",
                    symbol: "person.crop.circle.badge.plus",
                    onClose: { dismiss() }
                )

                ScrollView {
                    VStack(spacing: 12) {
                        ASTTintedSectionCard(
                            title: "Nome e cognome",
                            symbol: "person",
                            tint: Color(red: 0.20, green: 0.38, blue: 0.85),
                            background: Color(red: 0.91, green: 0.94, blue: 1)
                        ) {
                            HStack(spacing: 10) {
                                userTextField("Nome", text: $name)
                                userTextField("Cognome", text: $surname)
                            }
                        }

                        ASTTintedSectionCard(
                            title: "Email",
                            symbol: "envelope",
                            tint: Color(red: 0.10, green: 0.53, blue: 0.34),
                            background: Color(red: 0.90, green: 0.98, blue: 0.93)
                        ) {
                            userTextField("Indirizzo email", text: $email)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .disabled(user != nil)
                        }

                        HStack(alignment: .top, spacing: 10) {
                            ASTTintedSectionCard(
                                title: "Ruolo",
                                symbol: "person.badge.key",
                                tint: Color(red: 0.46, green: 0.25, blue: 0.73),
                                background: Color(red: 0.96, green: 0.93, blue: 1)
                            ) {
                                Picker("Ruolo", selection: $role) {
                                    ForEach(roles, id: \.self) { Text($0.capitalized).tag($0) }
                                }
                                .pickerStyle(.menu)
                                .tint(Color(red: 0.46, green: 0.25, blue: 0.73))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                            }

                            ASTTintedSectionCard(
                                title: "Stato",
                                symbol: "activity",
                                tint: Color(red: 0.78, green: 0.40, blue: 0.06),
                                background: Color(red: 1, green: 0.95, blue: 0.88)
                            ) {
                                Picker("Stato", selection: $status) {
                                    ForEach(["attivo", "inattivo", "sospeso"], id: \.self) { Text($0.capitalized).tag($0) }
                                }
                                .pickerStyle(.menu)
                                .tint(Color(red: 0.78, green: 0.40, blue: 0.06))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                            }
                        }

                        ASTTintedSectionCard(
                            title: "Telefono",
                            symbol: "phone",
                            tint: Color(red: 0.05, green: 0.52, blue: 0.67),
                            background: Color(red: 0.90, green: 0.97, blue: 1)
                        ) {
                            userTextField("Numero di telefono", text: $phone)
                                .keyboardType(.phonePad)
                        }

                        if user != nil {
                            ASTTintedSectionCard(
                                title: "Nuova password",
                                symbol: "key",
                                tint: Color(red: 0.78, green: 0.22, blue: 0.25),
                                background: Color(red: 1, green: 0.93, blue: 0.94)
                            ) {
                                SecureField("Lascia vuoto per non cambiare", text: $password)
                                    .textFieldStyle(.roundedBorder)
                                Text("Inserisci almeno 8 caratteri per sostituire la password attuale.")
                                    .font(.caption)
                                    .foregroundStyle(Color(red: 0.60, green: 0.35, blue: 0.38))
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
                    .frame(maxWidth: 650, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(red: 0.97, green: 0.97, blue: 0.98))

                HStack(spacing: 12) {
                    Button("Annulla") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.muted)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 16)
                    Spacer()
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            ProgressView().tint(.white)
                        } else {
                            Label("Salva", systemImage: "checkmark.circle")
                        }
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(
                        LinearGradient(colors: [Color(red: 0.40, green: 0.49, blue: 0.92), Color(red: 0.46, green: 0.29, blue: 0.64)], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 13)
                    )
                    .disabled(isSaving || !isValid)
                    .opacity(isSaving || !isValid ? 0.55 : 1)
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

    private func userTextField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .padding(11)
            .background(.white, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1.3))
    }

    private var isValid: Bool {
        !name.trimmed.isEmpty && !surname.trimmed.isEmpty && email.contains("@")
            && (password.isEmpty || password.count >= 8)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        var values: [String: Any] = [
            "nome": name.trimmed,
            "cognome": surname.trimmed,
            "email": email.trimmed.lowercased(),
            "telefono": phone.trimmed,
            "ruolo": role,
            "stato": status
        ]
        if !password.isEmpty {
            values["password"] = password
        }
        if await store.saveUser(id: user?.id, values: values) {
            onCreated()
            dismiss()
        }
    }
}

struct TeamManagementView: View {
    @StateObject private var store: OrganizationStore
    @State private var selectedTeam: AdminTeam?
    @State private var isCreatingTeam = false
    @State private var deleteCandidate: AdminTeam?

    init(service: SupabaseService) {
        _store = StateObject(wrappedValue: OrganizationStore(service: service))
    }

    var body: some View {
        Group {
            if store.isLoading && store.teams.isEmpty {
                ProgressView("Caricamento squadre…")
            } else if let error = store.errorMessage, store.teams.isEmpty {
                ContentUnavailableView {
                    Label("Squadre non disponibili", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Riprova") { Task { await store.loadTeams() } }
                }
            } else if store.teams.isEmpty {
                ContentUnavailableView("Nessuna squadra", systemImage: "person.3", description: Text("Crea una squadra e assegna i suoi membri."))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 280, maximum: 440), spacing: 16)], spacing: 16) {
                        ForEach(store.teams) { team in
                            Button { selectedTeam = team } label: {
                                TeamCard(team: team)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) { deleteCandidate = team } label: {
                                    Label("Elimina squadra", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(24)
                }
                .refreshable { await store.loadTeams() }
            }
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Squadre")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isCreatingTeam = true } label: {
                    Label("Nuova squadra", systemImage: "plus")
                }
            }
        }
        .sheet(item: $selectedTeam) { team in TeamEditorView(team: team, store: store) }
        .sheet(isPresented: $isCreatingTeam) { TeamEditorView(team: nil, store: store) }
        .confirmationDialog(
            "Eliminare la squadra \(deleteCandidate?.nome ?? "")?",
            isPresented: Binding(get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } }),
            titleVisibility: .visible
        ) {
            Button("Elimina squadra", role: .destructive) {
                guard let deleteCandidate else { return }
                Task { _ = await store.deleteTeam(deleteCandidate) }
            }
        }
        .task {
            async let teams: Void = store.loadTeams()
            async let users: Void = store.loadUsers()
            _ = await (teams, users)
        }
    }
}

private struct TeamCard: View {
    let team: AdminTeam

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "person.3.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(teamColor)
                    .frame(width: 48, height: 48)
                    .background(teamColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 4) {
                    Text(team.nome)
                        .font(.headline)
                        .foregroundStyle(ASTTheme.ink)
                    Text("\(team.members.count) membri")
                        .font(.caption)
                        .foregroundStyle(ASTTheme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ASTTheme.muted)
            }
            if let description = team.descrizione, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(ASTTheme.muted)
                    .lineLimit(2)
            }
            if !team.members.isEmpty {
                Text(team.members.compactMap(\.users?.displayName).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(ASTTheme.muted)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 105, alignment: .leading)
        .astCard(padding: 17)
    }

    private var teamColor: Color {
        guard let hex = team.colore, hex.hasPrefix("#"),
              let value = UInt64(hex.dropFirst(), radix: 16) else {
            return ASTTheme.blue
        }
        return Color(
            red: Double((value >> 16) & 0xff) / 255,
            green: Double((value >> 8) & 0xff) / 255,
            blue: Double(value & 0xff) / 255
        )
    }
}

private struct TeamEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: OrganizationStore
    let team: AdminTeam?

    @State private var name: String
    @State private var description: String
    @State private var color: String
    @State private var selectedMembers: Set<UUID>
    @State private var isSaving = false

    init(team: AdminTeam?, store: OrganizationStore) {
        self.team = team
        self.store = store
        _name = State(initialValue: team?.nome ?? "")
        _description = State(initialValue: team?.descrizione ?? "")
        _color = State(initialValue: team?.colore ?? "#3b82f6")
        _selectedMembers = State(initialValue: Set(team?.members.map(\.userId) ?? []))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ASTModalHeader(
                    title: team == nil ? "Nuova Squadra" : "Modifica Squadra",
                    subtitle: "Componi il gruppo e scegli i membri",
                    symbol: "person.3",
                    onClose: { dismiss() }
                )
                ScrollView {
                    VStack(spacing: 12) {
                        ASTTintedSectionCard(
                            title: "Informazioni",
                            symbol: "person.3",
                            tint: Color(red: 0.21, green: 0.39, blue: 0.85),
                            background: Color(red: 0.92, green: 0.95, blue: 1)
                        ) {
                            teamField("Nome squadra", text: $name)
                            TextField("Descrizione", text: $description, axis: .vertical)
                                .lineLimit(2...4)
                                .textFieldStyle(.plain)
                                .padding(11)
                                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
                            HStack {
                                Text("Colore identificativo")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(ASTTheme.ink)
                                Spacer()
                                ColorPicker("", selection: colorBinding, supportsOpacity: false)
                                    .labelsHidden()
                                Text(color.uppercased())
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundStyle(ASTTheme.muted)
                            }
                            .padding(10)
                            .background(.white, in: RoundedRectangle(cornerRadius: 9))
                        }

                        ASTTintedSectionCard(
                            title: "Membri",
                            symbol: "person.2",
                            tint: Color(red: 0.46, green: 0.25, blue: 0.73),
                            background: Color(red: 0.96, green: 0.93, blue: 1)
                        ) {
                            HStack {
                                Text("Seleziona i componenti della squadra")
                                    .font(.caption)
                                    .foregroundStyle(ASTTheme.muted)
                                Spacer()
                                Text("\(selectedMembers.count) selezionati")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color(red: 0.46, green: 0.25, blue: 0.73))
                            }
                            if store.users.filter({ $0.stato == nil || $0.stato == "attivo" }).isEmpty {
                                Text("Nessun utente attivo disponibile")
                                    .font(.subheadline)
                                    .foregroundStyle(ASTTheme.muted)
                            } else {
                                VStack(spacing: 0) {
                                    ForEach(store.users.filter { $0.stato == nil || $0.stato == "attivo" }) { user in
                                        Button {
                                            if selectedMembers.contains(user.id) {
                                                selectedMembers.remove(user.id)
                                            } else {
                                                selectedMembers.insert(user.id)
                                            }
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: selectedMembers.contains(user.id) ? "checkmark.square.fill" : "square")
                                                    .font(.system(size: 18))
                                                    .foregroundStyle(selectedMembers.contains(user.id) ? ASTTheme.teal : ASTTheme.muted)
                                                VStack(alignment: .leading, spacing: 3) {
                                                    Text(user.displayName)
                                                        .font(.subheadline.weight(.semibold))
                                                        .foregroundStyle(ASTTheme.ink)
                                                    Text(user.ruolo.capitalized)
                                                        .font(.caption)
                                                        .foregroundStyle(ASTTheme.muted)
                                                }
                                                Spacer()
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 9)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        if user.id != store.users.filter({ $0.stato == nil || $0.stato == "attivo" }).last?.id {
                                            Divider().padding(.leading, 38)
                                        }
                                    }
                                }
                                .frame(maxHeight: 240)
                                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                .clipShape(RoundedRectangle(cornerRadius: 9))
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
                    .frame(maxWidth: 650, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(red: 0.97, green: 0.97, blue: 0.98))

                HStack {
                    Button("Annulla") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ASTTheme.muted)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 16)
                        .disabled(isSaving)
                    Spacer()
                    Button {
                        Task {
                            isSaving = true
                            defer { isSaving = false }
                            if await store.saveTeam(
                                id: team?.id,
                                name: name.trimmed,
                                description: description,
                                color: color,
                                memberIDs: Array(selectedMembers)
                            ) { dismiss() }
                        }
                    } label: {
                        if isSaving { ProgressView().tint(.white) }
                        else { Label("Salva squadra", systemImage: "checkmark.circle") }
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(LinearGradient(colors: [ASTTheme.blue, ASTTheme.purple], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 13))
                    .disabled(name.trimmed.isEmpty || isSaving)
                    .opacity(name.trimmed.isEmpty || isSaving ? 0.55 : 1)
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

    private func teamField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .padding(11)
            .background(.white, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: {
                guard color.hasPrefix("#"), let value = UInt64(color.dropFirst(), radix: 16) else {
                    return ASTTheme.blue
                }
                return Color(
                    red: Double((value >> 16) & 0xff) / 255,
                    green: Double((value >> 8) & 0xff) / 255,
                    blue: Double(value & 0xff) / 255
                )
            },
            set: { newValue in
                #if canImport(UIKit)
                let uiColor = UIColor(newValue)
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                uiColor.getRed(&red, green: &green, blue: &blue, alpha: nil)
                color = String(format: "#%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
                #endif
            }
        )
    }
}

struct SupplierManagementView: View {
    @StateObject private var store: OrganizationStore
    @State private var searchText = ""
    @State private var selectedSupplier: AdminSupplier?
    @State private var isCreatingSupplier = false

    init(service: SupabaseService) {
        _store = StateObject(wrappedValue: OrganizationStore(service: service))
    }

    private var filteredSuppliers: [AdminSupplier] {
        guard !searchText.isEmpty else { return store.suppliers }
        return store.suppliers.filter {
            $0.ragioneSociale.localizedCaseInsensitiveContains(searchText)
                || ($0.email ?? "").localizedCaseInsensitiveContains(searchText)
                || ($0.categoria ?? "").localizedCaseInsensitiveContains(searchText)
                || ($0.citta ?? "").localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            directorySearch(text: $searchText, prompt: "Cerca fornitore, categoria o città")
            HStack {
                ASTPill(title: "\(filteredSuppliers.count) fornitori", symbol: "truck.box")
                Spacer()
            }
            .padding(.horizontal, 26)
            if store.isLoading && store.suppliers.isEmpty {
                ProgressView("Caricamento fornitori…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = store.errorMessage, store.suppliers.isEmpty {
                ContentUnavailableView {
                    Label("Fornitori non disponibili", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Riprova") { Task { await store.loadSuppliers() } }
                }
            } else if filteredSuppliers.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "Nessun fornitore" : "Nessun risultato",
                    systemImage: searchText.isEmpty ? "truck.box" : "magnifyingglass",
                    description: Text("Aggiungi i fornitori per gestire contatti e condizioni di consegna.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredSuppliers) { supplier in
                            Button { selectedSupplier = supplier } label: {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        directoryAvatar(supplier.ragioneSociale, tint: ASTTheme.orange)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(supplier.ragioneSociale)
                                                .font(.headline)
                                                .foregroundStyle(ASTTheme.ink)
                                            Text(supplier.categoria ?? "Fornitore")
                                                .font(.caption)
                                                .foregroundStyle(ASTTheme.muted)
                                        }
                                        Spacer()
                                        Text(supplier.attivo == false ? "Inattivo" : "Attivo")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(supplier.attivo == false ? ASTTheme.muted : ASTTheme.teal)
                                    }
                                    HStack(spacing: 14) {
                                        if let city = supplier.citta, !city.isEmpty {
                                            Label(city, systemImage: "mappin")
                                        }
                                        if let email = supplier.email, !email.isEmpty {
                                            Label(email, systemImage: "envelope").lineLimit(1)
                                        }
                                        if let phone = supplier.telefono, !phone.isEmpty {
                                            Label(phone, systemImage: "phone")
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(ASTTheme.muted)
                                }
                                .astCard(padding: 15)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.bottom, 24)
                }
                .refreshable { await store.loadSuppliers() }
            }
        }
        .padding(.top, 12)
        .background(ASTTheme.canvas)
        .navigationTitle("Fornitori")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isCreatingSupplier = true } label: {
                    Label("Nuovo fornitore", systemImage: "plus")
                }
            }
        }
        .sheet(item: $selectedSupplier) { supplier in SupplierEditorView(supplier: supplier, store: store) }
        .sheet(isPresented: $isCreatingSupplier) { SupplierEditorView(supplier: nil, store: store) }
        .task { await store.loadSuppliers() }
    }
}

private struct SupplierEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: OrganizationStore
    let supplier: AdminSupplier?

    @State private var name: String
    @State private var vat: String
    @State private var code: String
    @State private var category: String
    @State private var email: String
    @State private var phone: String
    @State private var pec: String
    @State private var address: String
    @State private var city: String
    @State private var postalCode: String
    @State private var province: String
    @State private var deliveryDays: String
    @State private var notes: String
    @State private var isActive: Bool
    @State private var isSaving = false

    init(supplier: AdminSupplier?, store: OrganizationStore) {
        self.supplier = supplier
        self.store = store
        _name = State(initialValue: supplier?.ragioneSociale ?? "")
        _vat = State(initialValue: supplier?.partitaIva ?? "")
        _code = State(initialValue: supplier?.codiceFornitore ?? "")
        _category = State(initialValue: supplier?.categoria ?? "")
        _email = State(initialValue: supplier?.email ?? "")
        _phone = State(initialValue: supplier?.telefono ?? "")
        _pec = State(initialValue: supplier?.pec ?? "")
        _address = State(initialValue: supplier?.indirizzo ?? "")
        _city = State(initialValue: supplier?.citta ?? "")
        _postalCode = State(initialValue: supplier?.cap ?? "")
        _province = State(initialValue: supplier?.provincia ?? "")
        _deliveryDays = State(initialValue: supplier?.giorniConsegna.map(String.init) ?? "7")
        _notes = State(initialValue: supplier?.note ?? "")
        _isActive = State(initialValue: supplier?.attivo ?? true)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ASTModalHeader(
                    title: supplier == nil ? "Nuovo Fornitore" : "Modifica Fornitore",
                    subtitle: "Inserisci i dati del fornitore",
                    symbol: "building.2",
                    onClose: { dismiss() }
                )
                ScrollView {
                    VStack(spacing: 12) {
                        ASTTintedSectionCard(
                            title: "Anagrafica",
                            symbol: "building.2",
                            tint: Color(red: 0.31, green: 0.34, blue: 0.75),
                            background: Color(red: 0.94, green: 0.94, blue: 1)
                        ) {
                            supplierField("Ragione sociale *", text: $name)
                            HStack(spacing: 10) {
                                supplierField("Codice fornitore", text: $code)
                                supplierField("Categoria", text: $category)
                            }
                            supplierField("Partita IVA", text: $vat)
                        }

                        ASTTintedSectionCard(
                            title: "Contatti",
                            symbol: "phone",
                            tint: Color(red: 0.10, green: 0.46, blue: 0.73),
                            background: Color(red: 0.91, green: 0.96, blue: 1)
                        ) {
                            HStack(spacing: 10) {
                                supplierField("Email", text: $email)
                                    .keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                supplierField("PEC", text: $pec)
                                    .keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                            supplierField("Telefono", text: $phone)
                                .keyboardType(.phonePad)
                        }

                        ASTTintedSectionCard(
                            title: "Indirizzo e condizioni",
                            symbol: "mappin.and.ellipse",
                            tint: Color(red: 0.08, green: 0.53, blue: 0.42),
                            background: Color(red: 0.91, green: 0.98, blue: 0.95)
                        ) {
                            supplierField("Indirizzo", text: $address)
                            supplierField("Città", text: $city)
                            HStack(spacing: 10) {
                                supplierField("CAP", text: $postalCode)
                                    .keyboardType(.numberPad)
                                supplierField("Provincia", text: $province)
                            }
                            HStack(spacing: 10) {
                                supplierField("Giorni consegna medi", text: $deliveryDays)
                                    .keyboardType(.numberPad)
                                Toggle("Fornitore attivo", isOn: $isActive)
                                    .tint(ASTTheme.teal)
                                    .font(.caption.weight(.semibold))
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }

                        ASTTintedSectionCard(
                            title: "Note",
                            symbol: "text.alignleft",
                            tint: Color(red: 0.39, green: 0.42, blue: 0.48),
                            background: Color(red: 0.96, green: 0.97, blue: 0.98)
                        ) {
                            TextEditor(text: $notes)
                                .frame(minHeight: 90)
                                .scrollContentBackground(.hidden)
                                .padding(8)
                                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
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
                    .frame(maxWidth: 700, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(red: 0.97, green: 0.97, blue: 0.98))

                HStack {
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
                        else { Label("Salva fornitore", systemImage: "checkmark.circle") }
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(LinearGradient(colors: [Color(red: 0.31, green: 0.34, blue: 0.75), ASTTheme.blue], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 13))
                    .disabled(name.trimmed.isEmpty || isSaving)
                    .opacity(name.trimmed.isEmpty || isSaving ? 0.55 : 1)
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

    private func supplierField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .padding(11)
            .background(.white, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(ASTTheme.border, lineWidth: 1))
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        var values: [String: Any] = [
            "ragione_sociale": name.trimmed,
            "partita_iva": vat.nullable,
            "codice_fornitore": code.nullable,
            "categoria": category.nullable,
            "email": email.nullable,
            "telefono": phone.nullable,
            "pec": pec.nullable,
            "indirizzo": address.nullable,
            "citta": city.nullable,
            "cap": postalCode.nullable,
            "provincia": province.nullable,
            "giorni_consegna": Int(deliveryDays) ?? 7,
            "note": notes.nullable,
            "attivo": isActive
        ]
        if supplier == nil {
            values["nazione"] = "Italia"
        }
        if await store.saveSupplier(id: supplier?.id, values: values) {
            dismiss()
        }
    }
}

private struct SearchFieldView: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(ASTTheme.muted)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }

        .padding(13)
        .background(.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).stroke(ASTTheme.border, lineWidth: 1)
        }
        .padding(.horizontal, 26)
    }
}

private func directorySearch(text: Binding<String>, prompt: String) -> some View {
    SearchFieldView(prompt: prompt, text: text)
}

@ViewBuilder
private func directoryAvatar(_ name: String, tint: Color) -> some View {
    Text(name.prefix(1).uppercased())
        .font(.headline.weight(.bold))
        .foregroundStyle(tint)
        .frame(width: 44, height: 44)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var nullable: Any {
        trimmed.isEmpty ? NSNull() : trimmed
    }
}

private extension View {
    func content<Content: View, EmptyTitle: StringProtocol, EmptyDescription: StringProtocol>(
        @ViewBuilder content: () -> Content,
        emptyTitle: () -> EmptyTitle,
        emptyDescription: () -> EmptyDescription
    ) -> some View {
        self.overlay {
            content()
        }
    }
}
