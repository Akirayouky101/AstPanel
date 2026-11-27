import SwiftUI

struct OfficeTimeClockView: View {
    let profile: AdminProfile
    let service: SupabaseService

    @State private var entries: [AdminTimeEntry] = []
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var openEntry: AdminTimeEntry? {
        entries.first { $0.oraIngresso != nil && $0.oraUscita == nil && $0.stato != "rejected" }
    }

    private var completedEntry: AdminTimeEntry? {
        entries.first { $0.oraUscita != nil }
    }

    private var isOnBreak: Bool {
        openEntry?.pausaInizio != nil && openEntry?.pausaFine == nil
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.12, green: 0.23, blue: 0.37), Color(red: 0.06, green: 0.15, blue: 0.29)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 23) {
                        clockHeader

                        employeeStatus
                        if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.white)
                                .padding(13)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.red.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                        }

                        HStack(spacing: 13) {
                            actionButton(
                                title: "TIMBRA\nINGRESSO",
                                symbol: "arrow.down.to.line",
                                colors: [Color(red: 0.09, green: 0.65, blue: 0.29), Color(red: 0.08, green: 0.48, blue: 0.24)],
                                isEnabled: openEntry == nil
                            ) {
                                await execute(action: "ingresso")
                            }
                            if let openEntry, openEntry.pausaFine == nil {
                                actionButton(
                                    title: isOnBreak ? "FINE\nPAUSA" : "INIZIO\nPAUSA",
                                    symbol: isOnBreak ? "play.fill" : "cup.and.saucer.fill",
                                    colors: [Color(red: 0.86, green: 0.50, blue: 0.05), Color(red: 0.70, green: 0.34, blue: 0.03)],
                                    isEnabled: openEntry != nil
                                ) {
                                    await execute(action: "pausa")
                                }
                            }
                            actionButton(
                                title: "TIMBRA\nUSCITA",
                                symbol: "arrow.up.from.line",
                                colors: [Color(red: 0.87, green: 0.18, blue: 0.18), Color(red: 0.69, green: 0.10, blue: 0.13)],
                                isEnabled: openEntry != nil && !isOnBreak
                            ) {
                                await execute(action: "uscita")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        Text("Timbra inizio e fine pausa quando la fai. Nessuna detrazione automatica.")
                            .font(.footnote).foregroundStyle(.white.opacity(0.75))

                        dailyLog
                    }
                    .frame(maxWidth: 820)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 22)
                    .padding(.top, max(20, geometry.safeAreaInsets.top + 8))
                    .padding(.bottom, 25)
                }
                .scrollIndicators(.hidden)
                .overlay {
                    if isLoading && entries.isEmpty {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.3)
                    }
                }
            }
        }
        .navigationTitle("Timbratura Ufficio")
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task { await load() }
        .refreshable { await load() }
    }

    private var clockHeader: some View {
        VStack(spacing: 5) {
            HStack(spacing: 9) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 15, weight: .bold))
                Text("ZG IMPIANTI SRL")
                    .font(.caption.weight(.bold))
                    .tracking(2)
            }
            .foregroundStyle(.white.opacity(0.62))

            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(context.date.formatted(date: .omitted, time: .standard))
                    .font(.system(size: 67, weight: .black, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.18), radius: 15, x: 0, y: 6)
            }

            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "it_IT"))))
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var employeeStatus: some View {
        HStack(spacing: 14) {
            Text(profile.displayName.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
                .font(.headline.weight(.black))
                .foregroundStyle(.white)
                .frame(width: 53, height: 53)
                .background(ASTTheme.blue, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(profile.displayName)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                Text(profile.ruolo.capitalized)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(statusTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusColor)
                if let openEntry {
                    Text(statusTime(for: openEntry))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                } else if let completedEntry {
                    Text("Uscita \(clockPart(completedEntry.oraUscita))")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .multilineTextAlignment(.trailing)
        }
        .padding(17)
        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.08), lineWidth: 1)
        }
    }

    private var dailyLog: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Timbrature di oggi", systemImage: "clock.arrow.circlepath")
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)

            if entries.isEmpty {
                Text("Nessuna timbratura oggi")
                    .font(.subheadline)
                    .italic()
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            } else {
                ForEach(entries) { entry in
                    HStack(spacing: 12) {
                        Image(systemName: "clock")
                            .foregroundStyle(ASTTheme.blueLight)
                        Text("\(entry.data) \(clockPart(entry.oraIngresso))")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                        Spacer()
                        if let start = entry.pausaInizio {
                            Label(clockPart(start), systemImage: "cup.and.saucer")
                                .foregroundStyle(Color(red: 1, green: 0.79, blue: 0.40))
                        }
                        Text(entry.oraUscita.map(clockPart) ?? "…")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .font(.caption)
                    .padding(12)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding(17)
        .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
    }

    private var statusTitle: String {
        if completedEntry != nil && openEntry == nil { return "Turno concluso: puoi rientrare" }
        if isOnBreak { return "In pausa" }
        if openEntry != nil { return "Al lavoro" }
        return "Pronto per timbrare"
    }

    private var statusColor: Color {
        if completedEntry != nil && openEntry == nil { return Color(red: 0.55, green: 0.77, blue: 1) }
        if isOnBreak { return Color(red: 1, green: 0.76, blue: 0.27) }
        if openEntry != nil { return Color(red: 0.36, green: 0.92, blue: 0.61) }
        return .white.opacity(0.62)
    }

    @ViewBuilder
    private func actionButton(
        title: String,
        symbol: String,
        colors: [Color],
        isEnabled: Bool,
        action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: 13) {
                Image(systemName: symbol)
                    .font(.system(size: 32, weight: .bold))
                Text(title)
                    .font(.system(size: 13, weight: .black))
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 132)
            .background(
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 19)
            )
            .shadow(color: colors[0].opacity(0.25), radius: 12, x: 0, y: 5)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isSaving || isLoading || errorMessage != nil)
        .opacity(isEnabled && !isSaving ? 1 : 0.40)
        .accessibilityLabel(title.replacingOccurrences(of: "\n", with: " "))
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            entries = try await service.loadOfficeTimeEntries(for: dateOnly(Date()))
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func execute(action: String) async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let now = Date()
            let time = timeOnly(now)
            switch action {
            case "ingresso":
                try await service.clockIn(date: dateOnly(now), time: time)
            case "pausa":
                guard let openEntry, openEntry.pausaFine == nil else {
                    errorMessage = "Pausa non disponibile per questo turno."
                    return
                }
                try await service.updateOfficeTimeEntry(
                    id: openEntry.id,
                    field: isOnBreak ? "pausa_fine" : "pausa_inizio",
                    time: time
                )
            case "uscita":
                guard let openEntry else { return }
                guard !isOnBreak else {
                    errorMessage = "Timbra prima la fine pausa."
                    return
                }
                try await service.updateOfficeTimeEntry(id: openEntry.id, field: "ora_uscita", time: time)
            default:
                return
            }
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func statusTime(for entry: AdminTimeEntry) -> String {
        isOnBreak ? "Pausa dalle \(clockPart(entry.pausaInizio))" : "Ingresso \(entry.data) \(clockPart(entry.oraIngresso))"
    }

    private func clockPart(_ value: String?) -> String {
        guard let value else { return "—:—" }
        return String(value.prefix(5))
    }
}

private func dateOnly(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Europe/Rome")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

private func timeOnly(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Europe/Rome")
    formatter.dateFormat = "HH:mm:ss"
    return formatter.string(from: date)
}
