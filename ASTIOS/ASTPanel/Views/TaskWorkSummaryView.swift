import SwiftUI

struct TaskWorkSummaryView: View {
    @Environment(\.dismiss) private var dismiss
    let taskID: UUID
    let load: (UUID) async throws -> TaskWorkSummary
    let onContinue: () -> Void

    @State private var summary: TaskWorkSummary?
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("Attendibilità non verificata: le policy potrebbero non mostrare tutti i rientri o tutte le sessioni. I totali riguardano solo i dati visibili.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    if loading {
                        ProgressView("Caricamento ore effettive…")
                    } else if let error {
                        Label("Riepilogo ore effettive non disponibile: \(error)", systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                        Button("Riprova") { Task { await refresh() } }
                    } else if let summary {
                        Text("Europe/Rome. I totali parziali includono solo intervalli delimitati da orari registrati; nessuna fine viene inventata.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if summary.sessions.isEmpty {
                            Text("Nessuna sessione visibile.")
                        }
                        let people = summary.people()
                        ForEach(people.filter { !$0.openSessions.isEmpty }, id: \.id) { person in
                            ForEach(person.openSessions) { session in
                                Label("\(person.name): \(session.pauses.contains { $0.endedAt == nil } ? "sessione in pausa" : "sessione aperta") · \(session.taskTitle ?? session.taskId.uuidString) · dal \(dateTime(session.startedAt))",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.subheadline)
                            }
                        }
                        ForEach(summary.groupedByClassification(), id: \.0) { group in
                          Text(group.0).font(.headline)
                          ForEach(group.1, id: \.id) { person in
                            DisclosureGroup {
                                ForEach(person.days, id: \.date) { day in
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(dayTitle(day.date)).font(.subheadline.bold())
                                        Text("Totale netto giornata: \(duration(day.seconds))\(person.partial ? " (parziale)" : "")")
                                            .font(.subheadline.weight(.semibold))
                                        ForEach(day.sessions, id: \.session.id) { item in
                                            sessionView(item, root: summary.rootTaskId)
                                        }
                                    }
                                    .padding(.top, 8)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(person.name).font(.headline)
                                    Text("Totale \(person.partial ? "parziale" : "visibile"): \(duration(person.seconds))")
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                          }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("Ore effettive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(error == nil ? "Continua" : "Continua senza riepilogo") {
                        dismiss()
                        onContinue()
                    }
                    .disabled(loading)
                }
            }
            .task { await refresh() }
        }
        .interactiveDismissDisabled()
    }

    private func sessionView(_ item: TaskWorkSummary.DaySession, root: UUID) -> some View {
        let session = item.session
        let paused = session.pauses.contains { $0.endedAt == nil }
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(session.taskId == root ? "Intervento iniziale" : session.visitKind == "return" ? "Rientro" : session.visitKind == "maintenance" ? "Manutenzione" : "Intervento storico") · \(session.taskTitle ?? session.taskId.uuidString)")
                .font(.subheadline.weight(.medium))
            if session.endedAt == nil || paused {
                Text(paused ? "Sessione in pausa (pausa aperta)" : "Sessione aperta")
                    .foregroundStyle(.orange)
            }
            ForEach(Array(item.work.enumerated()), id: \.offset) { _, interval in
                Text("Lavoro: \(intervalText(interval))\(interval.end == nil ? " (aperto, non conteggiato)" : "")")
            }
            ForEach(Array(item.pauses.enumerated()), id: \.offset) { _, interval in
                Text("Pausa: \(intervalText(interval))")
            }
            Text("In questa giornata: \(duration(item.seconds))\(session.endedAt == nil || paused ? " (parziale)" : "")")
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func intervalText(_ interval: TaskWorkSummary.Interval) -> String {
        let start = dateTime(interval.start) + (interval.startsAtDayBoundary ? " (inizio giornata)" : "")
        let end = interval.end.map { dateTime($0) + (interval.endsAtDayBoundary ? " (fine giornata)" : "") } ?? "aperta"
        return "\(start) – \(end)"
    }

    private func refresh() async {
        loading = true
        summary = nil
        error = nil
        defer { loading = false }
        do {
            let result = try await load(taskID)
            summary = result
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")!
        formatter.dateFormat = "dd/MM/yyyy HH:mm"
        return formatter.string(from: date)
    }

    private func dayTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")!
        formatter.dateFormat = "EEEE d MMMM yyyy"
        return formatter.string(from: date).capitalized
    }

    private func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        return "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m"
    }
}
