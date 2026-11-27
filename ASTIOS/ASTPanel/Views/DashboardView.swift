import SwiftUI

@MainActor
private final class DashboardStore: ObservableObject {
    @Published private(set) var users: [AdminUser] = []
    @Published private(set) var tasks: [AdminTask] = []
    @Published private(set) var requests: [AdminRequest] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    let service: SupabaseService

    init(service: SupabaseService) {
        self.service = service
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let loadedUsers = service.loadUsers()
            async let loadedTasks = service.loadTasks()
            async let loadedRequests = service.loadRequests()
            let (users, tasks, requests) = try await (loadedUsers, loadedTasks, loadedRequests)
            self.users = users.filter { $0.stato != "inattivo" }
            self.tasks = tasks
            self.requests = requests
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct DashboardShortcut: Identifiable {
    let title: String
    let subtitle: String
    let symbol: String
    let area: AdminArea
    let module: AdminModule
    let colors: [Color]

    var id: String { title }
}

struct DashboardView: View {
    @StateObject private var store: DashboardStore
    @State private var selectedEmployee: AdminUser?

    let profile: AdminProfile

    init(profile: AdminProfile, service: SupabaseService) {
        self.profile = profile
        _store = StateObject(wrappedValue: DashboardStore(service: service))
    }

    private let metricColumns = [GridItem(.adaptive(minimum: 190, maximum: 320), spacing: 16)]
    private let employeeColumns = [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 16)]
    private let shortcutColumns = [GridItem(.adaptive(minimum: 190, maximum: 1_000), spacing: 16)]

    private var shortcuts: [DashboardShortcut] {
        [
            DashboardShortcut(title: "Lavorazioni", subtitle: "Gestisci task", symbol: "list.bullet.clipboard", area: .operations, module: AdminModule(name: "Lavorazioni", symbol: "wrench.and.screwdriver"), colors: [Color(hex: 0x3B82F6), Color(hex: 0x1D4ED8)]),
            DashboardShortcut(title: "Calendario", subtitle: "Vista sett.", symbol: "calendar", area: .operations, module: AdminModule(name: "Calendario", symbol: "calendar"), colors: [Color(hex: 0x8B5CF6), Color(hex: 0x6D28D9)]),
            DashboardShortcut(title: "Richieste", subtitle: "Approva", symbol: "envelope", area: .operations, module: AdminModule(name: "Richieste", symbol: "tray"), colors: [Color(hex: 0xF59E0B), Color(hex: 0xD97706)]),
            DashboardShortcut(title: "Comunicazioni", subtitle: "Annunci", symbol: "bubble.left.and.bubble.right", area: .operations, module: AdminModule(name: "Comunicazioni", symbol: "message"), colors: [Color(hex: 0x10B981), Color(hex: 0x059669)]),
            DashboardShortcut(title: "Prodotti", subtitle: "Magazzino", symbol: "barcode.viewfinder", area: .warehouse, module: AdminModule(name: "Prodotti", symbol: "shippingbox"), colors: [Color(hex: 0x7C3AED), Color(hex: 0x5B21B6)]),
            DashboardShortcut(title: "Ord. Interni", subtitle: "Ordini", symbol: "shippingbox", area: .commercial, module: AdminModule(name: "Ordini interni", symbol: "list.bullet.rectangle"), colors: [Color(hex: 0xEA580C), Color(hex: 0xC2410C)]),
            DashboardShortcut(title: "Ord. Fornitori", subtitle: "Acquisti", symbol: "cart", area: .warehouse, module: AdminModule(name: "Ordini Fornitori", symbol: "cart"), colors: [Color(hex: 0x0891B2), Color(hex: 0x0E7490)])
        ]
    }

    private var pendingRequests: [AdminRequest] {
        store.requests.filter {
            ["pending", "pendente", "in_attesa"].contains(($0.stato ?? "").lowercased())
        }
    }

    private var metrics: [DashboardMetric] {
        let activeStatuses = ["in_corso", "da_fare", "revisione"]
        let today = Self.isoDate(Date())
        let nextWeek = Self.isoDate(Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date())
        return [
            DashboardMetric(title: "Dipendenti", value: store.users.count, detail: "\(store.users.filter { $0.stato == "attivo" }.count) attivi", symbol: "person.2.fill", tint: Color(hex: 0x6366F1)),
            DashboardMetric(title: "In corso", value: store.tasks.filter { activeStatuses.contains($0.status.lowercased()) }.count, detail: "attive", symbol: "list.bullet.clipboard", tint: Color(hex: 0x10B981)),
            DashboardMetric(title: "In scadenza", value: store.tasks.filter { task in
                guard let due = task.scadenza?.prefix(10), task.status.lowercased() != "completato" else { return false }
                return String(due) >= today && String(due) <= nextWeek
            }.count, detail: "entro 7 giorni", symbol: "clock", tint: Color(hex: 0xF59E0B)),
            DashboardMetric(title: "Completate", value: store.tasks.filter { $0.status.lowercased() == "completato" }.count, detail: "totali", symbol: "checkmark.circle.fill", tint: Color(hex: 0x22C55E)),
            DashboardMetric(title: "Standby", value: store.tasks.filter { $0.visibile == false }.count, detail: "nascoste ai dipendenti", symbol: "lock.fill", tint: Color(hex: 0x64748B))
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let error = store.errorMessage {
                    ContentUnavailableView {
                        Label("Dati non disponibili", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Riprova") {
                            Task { await store.refresh() }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                } else if store.isLoading && store.users.isEmpty && store.tasks.isEmpty {
                    ProgressView("Caricamento dashboard…")
                        .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    LazyVGrid(columns: metricColumns, spacing: 16) {
                        ForEach(metrics) { metric in
                            DashboardMetricCard(metric: metric)
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(
                                    LinearGradient(colors: [Color(hex: 0xEA580C), Color(hex: 0xC2410C)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 13)
                                )
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Scanner Universale")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(Color(hex: 0x9A3412))
                                Text("Dipendente · nota · ordine")
                                    .font(.caption)
                                    .foregroundStyle(Color(hex: 0xC2410C))
                            }
                            Spacer()
                            Image(systemName: "info.circle")
                                .foregroundStyle(Color(hex: 0xC2410C))
                                .accessibilityLabel("Usa la funzione di scansione dalla relativa schermata")
                        }
                        Text("La scansione universale è disponibile nelle schermate operative compatibili.")
                            .font(.footnote)
                            .foregroundStyle(Color(hex: 0x9A3412))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LinearGradient(colors: [Color(hex: 0xFFF7ED), Color(hex: 0xFEF3C7)], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 16)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 16).stroke(Color(hex: 0xFED7AA), lineWidth: 1.5)
                    }

                    employeeSection
                    shortcutsSection
                    requestsSection
                    recentTasksSection
                }
            }
            .padding(24)
            .frame(maxWidth: 1_400, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(hex: 0xF9FAFB))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refresh() }
        .task { await store.refresh() }
        .sheet(item: $selectedEmployee) { employee in
            EmployeeDashboardSheet(employee: employee, tasks: tasks(for: employee))
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var employeeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Dipendenti")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color(hex: 0x1F2937))
                Spacer()
                NavigationLink {
                    AdminModuleDestinationView(
                        module: AdminModule(name: "Utenti", symbol: "person.crop.circle.badge.gearshape"),
                        service: store.service,
                        profile: profile
                    )
                } label: {
                    Text("Gestisci utenti →")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: 0x4F46E5))
                }
            }
            LazyVGrid(columns: employeeColumns, spacing: 16) {
                ForEach(store.users) { employee in
                    Button {
                        selectedEmployee = employee
                    } label: {
                        employeeCard(employee)
                    }
                    .buttonStyle(.plain)
                }
                if store.users.isEmpty {
                    Text("Nessun dipendente")
                        .font(.subheadline)
                        .foregroundStyle(ASTTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
            }
        }
    }

    private func employeeCard(_ employee: AdminUser) -> some View {
        let assigned = tasks(for: employee)
        let active = assigned.filter { $0.status.lowercased() != "completato" }.count
        let completed = assigned.count - active
        let percentage = assigned.isEmpty ? 0 : Int((Double(completed) / Double(assigned.count) * 100).rounded())

        return VStack(spacing: 12) {
            Text(initials(for: employee))
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 62, height: 62)
                .background(
                    LinearGradient(colors: [ASTTheme.blue, ASTTheme.purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: Circle()
                )
                .shadow(color: ASTTheme.blue.opacity(0.20), radius: 7, y: 3)
            VStack(spacing: 3) {
                Text(employee.displayName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(hex: 0x1F2937))
                    .lineLimit(1)
                Text(employee.ruolo.isEmpty ? "Tecnico" : employee.ruolo)
                    .font(.caption)
                    .foregroundStyle(Color(hex: 0x9CA3AF))
                    .lineLimit(1)
            }
            HStack {
                Text("\(active) attive")
                    .foregroundStyle(Color(hex: 0x059669))
                Spacer()
                Text("\(assigned.count) tot.")
                    .foregroundStyle(Color(hex: 0x4B5563))
            }
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(hex: 0xF9FAFB), in: RoundedRectangle(cornerRadius: 10))
            VStack(spacing: 5) {
                HStack {
                    Text("Completate")
                    Spacer()
                    Text("\(percentage)%")
                }
                .font(.caption2)
                .foregroundStyle(Color(hex: 0x9CA3AF))
                ProgressView(value: Double(percentage), total: 100)
                    .tint(Color(hex: 0x6366F1))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
        .overlay {
            RoundedRectangle(cornerRadius: 16).stroke(Color(hex: 0xE5E7EB), lineWidth: 1)
        }
    }

    private var shortcutsSection: some View {
        LazyVGrid(columns: shortcutColumns, spacing: 16) {
            ForEach(shortcuts) { shortcut in
                NavigationLink {
                    AdminModuleDestinationView(module: shortcut.module, service: store.service, profile: profile)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: shortcut.symbol)
                            .font(.title3.weight(.semibold))
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(shortcut.title).font(.subheadline.weight(.bold))
                            Text(shortcut.subtitle).font(.caption).opacity(0.78)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.white)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LinearGradient(colors: shortcut.colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 15)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var requestsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Richieste da approvare")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(hex: 0x1F2937))
                Spacer()
                if !pendingRequests.isEmpty {
                    Text("\(pendingRequests.count)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(hex: 0xC2410C))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color(hex: 0xFFEDD5), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            if pendingRequests.isEmpty {
                Text(store.isLoading ? "Caricamento…" : "Nessuna richiesta in attesa")
                    .font(.footnote)
                    .foregroundStyle(Color(hex: 0x9CA3AF))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            } else {
                ForEach(pendingRequests.prefix(4)) { request in
                    HStack(spacing: 12) {
                        Image(systemName: "envelope.badge")
                            .foregroundStyle(Color(hex: 0xD97706))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(request.titolo)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color(hex: 0x374151))
                                .lineLimit(1)
                            Text(request.user?.displayName ?? request.tipo)
                                .font(.caption)
                                .foregroundStyle(Color(hex: 0x9CA3AF))
                        }
                        Spacer()
                        Text(request.tipo.capitalized)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color(hex: 0x6B7280))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .overlay(alignment: .bottom) { Color(hex: 0xF3F4F6).frame(height: 1) }
                }
            }

            NavigationLink {
                AdminModuleDestinationView(module: AdminModule(name: "Richieste", symbol: "tray"), service: store.service, profile: profile)
            } label: {
                Text("Vai a tutte le richieste →")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(hex: 0x4F46E5))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(hex: 0xF9FAFB))
            }
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.04), radius: 5, y: 2)
    }

    private var recentTasksSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Attività recenti")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color(hex: 0x1F2937))
                .padding(16)
            if store.tasks.isEmpty {
                Text("Nessuna attività recente")
                    .font(.footnote)
                    .foregroundStyle(Color(hex: 0x9CA3AF))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            } else {
                ForEach(store.tasks.prefix(5)) { task in
                    HStack(spacing: 12) {
                        Image(systemName: task.status.lowercased() == "completato" ? "checkmark.circle.fill" : "wrench.and.screwdriver")
                            .foregroundStyle(task.status.lowercased() == "completato" ? Color(hex: 0x16A34A) : ASTTheme.blue)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(task.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color(hex: 0x374151))
                                .lineLimit(1)
                            Text(task.clientName ?? task.assigneeNames.first ?? "Lavorazione")
                                .font(.caption)
                                .foregroundStyle(Color(hex: 0x9CA3AF))
                        }
                        Spacer()
                        Text(task.status.replacingOccurrences(of: "_", with: " ").capitalized)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color(hex: 0x4B5563))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .overlay(alignment: .bottom) { Color(hex: 0xF3F4F6).frame(height: 1) }
                }
            }
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.04), radius: 5, y: 2)
    }

    private func tasks(for employee: AdminUser) -> [AdminTask] {
        store.tasks.filter { task in
            task.assignedUser?.id == employee.id
                || (task.taskAssignments ?? []).contains { $0.userId == employee.id }
        }
    }

    private func initials(for employee: AdminUser) -> String {
        let first = employee.nome.first.map(String.init) ?? ""
        let last = employee.cognome.first.map(String.init) ?? ""
        return (first + last).uppercased()
    }

    private static func isoDate(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }
}

private struct DashboardMetric: Identifiable {
    let title: String
    let value: Int
    let detail: String
    let symbol: String
    let tint: Color

    var id: String { title }
}

private struct DashboardMetricCard: View {
    let metric: DashboardMetric

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: metric.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(metric.tint)
                    .frame(width: 36, height: 36)
                    .background(metric.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                Text(metric.title.uppercased())
                    .font(.caption2.weight(.semibold))
                    .tracking(0.5)
                    .foregroundStyle(Color(hex: 0x9CA3AF))
                    .lineLimit(1)
            }
            Text(metric.value.formatted())
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Color(hex: 0x111827))
            Text(metric.detail)
                .font(.caption)
                .foregroundStyle(Color(hex: 0x9CA3AF))
        }
        .frame(maxWidth: .infinity, minHeight: 115, alignment: .leading)
        .padding(16)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.06), radius: 4, y: 1)
    }
}

private struct EmployeeDashboardSheet: View {
    let employee: AdminUser
    let tasks: [AdminTask]

    var body: some View {
        NavigationStack {
            List {
                Section("Profilo") {
                    LabeledContent("Nome", value: employee.displayName)
                    LabeledContent("Ruolo", value: employee.ruolo)
                    LabeledContent("Attive", value: "\(tasks.filter { $0.status.lowercased() != "completato" }.count)")
                    LabeledContent("Totali", value: "\(tasks.count)")
                }
                Section("Lavorazioni") {
                    if tasks.isEmpty {
                        ContentUnavailableView("Nessuna lavorazione assegnata", systemImage: "checkmark.circle")
                    } else {
                        ForEach(tasks) { task in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(task.title).font(.subheadline.weight(.semibold))
                                Text(task.status.replacingOccurrences(of: "_", with: " ").capitalized)
                                    .font(.caption)
                                    .foregroundStyle(ASTTheme.muted)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
            .navigationTitle(employee.displayName)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
