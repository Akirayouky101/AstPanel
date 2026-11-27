import SwiftUI

struct SiteSummaryView: View {
    let service: SupabaseService

    @State private var tasks: [AdminTask] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var activeTasks: [AdminTask] {
        tasks.filter { !["completato", "annullato"].contains($0.status) }
    }

    private var overdueTasks: [AdminTask] {
        let today = Self.dateFormatter.string(from: Date())
        return activeTasks.filter { ($0.scadenza ?? "") < today && !($0.scadenza ?? "").isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ASTSectionHeading(
                    title: "Riepilogo Cantieri",
                    subtitle: "Situazione delle lavorazioni attive e delle relative scadenze."
                )

                if isLoading {
                    ProgressView("Caricamento lavorazioni…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("Riepilogo non disponibile", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Riprova") { Task { await load() } }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 14)], spacing: 14) {
                        metric("Lavorazioni totali", value: "\(tasks.count)", tint: ASTTheme.blue)
                        metric("Cantieri attivi", value: "\(activeTasks.count)", tint: ASTTheme.teal)
                        metric("In ritardo", value: "\(overdueTasks.count)", tint: .orange)
                        metric("Completate", value: "\(tasks.filter { $0.status == "completato" }.count)", tint: .green)
                    }

                    if !overdueTasks.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Scadenze superate")
                                .font(.headline)
                                .foregroundStyle(ASTTheme.ink)
                            ForEach(overdueTasks.prefix(30)) { task in
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(task.title).font(.subheadline.weight(.semibold))
                                        Text(task.clientName ?? task.indirizzoLavoro ?? "Cliente non specificato")
                                            .font(.caption)
                                            .foregroundStyle(ASTTheme.muted)
                                    }
                                    Spacer()
                                    Text(task.scadenza ?? "")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.orange)
                                }
                                .padding(12)
                                .background(.white, in: RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1050, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Riepilogo Cantieri")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func metric(_ title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(value)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(ASTTheme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            tasks = try await service.loadTasks()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

struct AdminAnalyticsView: View {
    let service: SupabaseService

    @State private var metrics: [AdminMetric] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ASTSectionHeading(
                    title: "Analytics",
                    subtitle: "Indicatori correnti del gestionale."
                )
                WarehouseNotice(
                    text: "Questa schermata mostra conteggi live, non serie storiche o indicatori finanziari. I report temporali presenti sul web non sono sostituiti da stime locali."
                )
                if isLoading {
                    ProgressView("Caricamento indicatori…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("Indicatori non disponibili", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Riprova") { Task { await load() } }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                        ForEach(metrics) { metric in
                            analyticsMetricCard(metric)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1050, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Analytics")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            metrics = try await service.loadDashboard().metrics
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func analyticsMetricCard(_ metric: AdminMetric) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: metric.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(ASTTheme.blue)
                .frame(width: 42, height: 42)
                .background(ASTTheme.blueLight, in: RoundedRectangle(cornerRadius: 13))
            Text(metric.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ASTTheme.muted)
            Text(metric.value.formatted())
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(ASTTheme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.white, in: RoundedRectangle(cornerRadius: 17))
    }
}

struct AdminProfilePanelView: View {
    let profile: AdminProfile

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ASTSectionHeading(title: "Pannello Utente", subtitle: "Profilo amministrativo autenticato.")
                VStack(alignment: .leading, spacing: 16) {
                    Label(profile.displayName, systemImage: "person.crop.circle.fill")
                        .font(.title2.weight(.semibold))
                    LabeledContent("Ruolo", value: profile.ruolo.capitalized)
                    if let email = profile.email, !email.isEmpty {
                        LabeledContent("Email", value: email)
                    }
                    LabeledContent("ID profilo", value: profile.id.uuidString)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white, in: RoundedRectangle(cornerRadius: 18))
            }
            .padding(24)
            .frame(maxWidth: 800, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ASTTheme.canvas)
        .navigationTitle("Pannello Utente")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ModuleBoundaryView: View {
    let title: String
    let explanation: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "hand.raised")
        } description: {
            Text(explanation)
        }
        .padding(24)
        .background(ASTTheme.canvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
