import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

test('iOS changes query filters the employee, unread status and both month bounds', () => {
    const service = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeSupabaseService.swift', import.meta.url), 'utf8');
    const load = service.slice(service.indexOf('    func loadAttendanceChanges('), service.indexOf('    func acceptAttendanceChange('));
    const formatter = service.slice(service.indexOf('private extension DateFormatter {'), service.indexOf('    static let isoDay:'));
    const source = `
import Foundation
struct EmployeeSession {}
struct EmployeeAttendanceChange: Decodable {}
final class Probe {
    var captured: [URLQueryItem] = []
${load}
    private func get<T: Decodable>(_ table: String, query: [URLQueryItem], session active: EmployeeSession) async throws -> T {
        precondition(table == "attendance_proposals")
        captured = query
        return try JSONDecoder().decode(T.self, from: Data("[]".utf8))
    }
}
${formatter}
}
let probe = Probe()
_ = try await probe.loadAttendanceChanges(employeeID: "employee-1", month: nil, session: EmployeeSession())
precondition(probe.captured.first { $0.name == "employee_id" }?.value == "eq.employee-1")
precondition(probe.captured.first { $0.name == "status" }?.value == "in.(requested,pending,revision_requested)")
let month = DateFormatter.attendanceDay.date(from: "2028-02-01")!
_ = try await probe.loadAttendanceChanges(employeeID: "employee-1", month: month, session: EmployeeSession())
precondition(probe.captured.filter { $0.name == "day" }.map { $0.value } == ["gte.2028-02-01", "lt.2028-03-01"])
precondition(!probe.captured.contains { $0.name == "status" })
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS decodes old and new alignment shifts without exposing unrelated fields', () => {
    const service = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeSupabaseService.swift', import.meta.url), 'utf8');
    const model = service.slice(service.indexOf('indirect enum EmployeeJSONValue:'), service.indexOf('struct EmployeeVerificationArchive:'));
    const source = `
import Foundation
${model}
let json = """
{"id":"change-1","attendance_id":null,"day":"2026-11-18","status":"pending","revision":1,"kind":"alignment_day","source_name":"Lorenzo",
 "reason":"Correzione","created_at":null,"before_values":[{"ora_ingresso":"08:00"}],
 "after_values":[{"ora_ingresso":"09:00"}]}
"""
let event = try JSONDecoder().decode(EmployeeAttendanceChange.self, from: Data(json.utf8))
precondition(event.sourceName == "Lorenzo" && event.createdAt == nil && event.attendanceID == nil)
guard case .array(let before) = event.beforeValues, case .object(let old) = before[0],
      case .array(let after)? = event.afterValues, case .object(let updated) = after[0] else { fatalError() }
precondition(old["ora_ingresso"]?.stringValue == "08:00")
precondition(updated["ora_ingresso"]?.stringValue == "09:00")
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS pairs monthly shifts and preserves their independent decisions', () => {
    const service = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeSupabaseService.swift', import.meta.url), 'utf8');
    const views = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeViews.swift', import.meta.url), 'utf8');
    const model = service.slice(service.indexOf('indirect enum EmployeeJSONValue:'), service.indexOf('struct EmployeeVerificationArchive:'));
    const cards = views.slice(views.indexOf('private struct AttendanceChangeCard:'), views.indexOf('private func attendanceChangeTimestamp('));
    const source = `
import Foundation
${model}
${cards}
let json = """
{"id":"change-1","attendance_id":null,"day":"2026-11-01","status":"pending","revision":2,
 "kind":"alignment_month","reason":"Correzione",
 "before_values":[{"data":"2026-11-18","ora_ingresso":"08:15"},{"missing":true,"data":"2026-11-19"}],
 "after_values":[{"data":"2026-11-18","ora_ingresso":"08:00"},{"data":"2026-11-19","ora_ingresso":"09:00"}],
 "alignment_payload":{"operations":[{},{}],"shift_decisions":{"0":{"status":"accepted"}}}}
"""
let change = try JSONDecoder().decode(EmployeeAttendanceChange.self, from: Data(json.utf8))
private let cards = attendanceChangeCards(change)!
precondition(cards.count == 2 && cards[0].status == "accepted" && cards[1].status == "pending")
guard case .object(let old) = cards[1].before, case .bool(true)? = old["missing"],
      case .object(let updated)? = cards[1].after else { fatalError() }
precondition(updated["ora_ingresso"]?.stringValue == "09:00")
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS discards stale unread requests after signing out and signing back in', () => {
    const store = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeAppStore.swift', import.meta.url), 'utf8');
    const refresh = store.slice(store.indexOf('    func refreshAttendanceChanges()'), store.indexOf('    func acceptAttendanceChange('));
    const signOut = store.slice(store.indexOf('    func signOut()'));
    const reset = signOut.slice(signOut.indexOf('        attendanceChangesUnread = []'),
        signOut.indexOf('        attendanceChangesHistoryError = nil') + '        attendanceChangesHistoryError = nil'.length);
    assert.ok(reset.startsWith('        attendanceChangesUnread = []'));
    const source = `
import Foundation
struct Profile { let id: String }
struct EmployeeSession {}
struct Change { let value: String }
struct EmployeeAttendanceEvent {}
struct EmployeeAttendanceHistoryEvent {}
@MainActor final class Service {
    var pending: [CheckedContinuation<[Change], Error>] = []
    func loadAttendanceChanges(employeeID: String, month: Date?, session: EmployeeSession) async throws -> [Change] {
        try await withCheckedThrowingContinuation { pending.append($0) }
    }
    func unreadAttendanceEvents(session: EmployeeSession) async throws -> [EmployeeAttendanceEvent] { [] }
    func acknowledgeAttendanceEvent(_ event: EmployeeAttendanceEvent, session: EmployeeSession) async throws {}
}
@MainActor final class Probe {
    let service = Service()
    var profile: Profile? = Profile(id: "same-user")
    var session: EmployeeSession? = EmployeeSession()
    var attendanceChangesUnread: [Change] = []
    var attendanceEventsUnread: [EmployeeAttendanceEvent] = []
    var attendanceChangesHistory: [Change] = []
    var legacyAttendanceHistory: [String] = []
    var attendanceHistoryEvents: [String: [EmployeeAttendanceHistoryEvent]] = [:]
    var attendanceChangesError: String?
    var attendanceChangesHistoryError: String?
    var attendanceChangesLoading = false
    var attendanceChangesSaving = false
    var loadingAttendanceChangesUnread = false
    var attendanceChangesRefreshAgain = false
    var attendanceChangesUnreadRequest = UUID()
    var attendanceChangesHistoryRequest = UUID()
    var attendanceChangesSaveRequest = UUID()
${refresh}
    func reset() {
        profile = nil
${reset}
    }
}
@MainActor func run() async {
    let store = Probe()
    let old = Task { await store.refreshAttendanceChanges() }
    while store.service.pending.count < 1 { await Task.yield() }
    store.reset()
    store.profile = Profile(id: "same-user")
    let current = Task { await store.refreshAttendanceChanges() }
    while store.service.pending.count < 2 { await Task.yield() }
    store.service.pending[0].resume(returning: [Change(value: "stale")])
    await old.value
    precondition(store.attendanceChangesUnread.isEmpty && store.loadingAttendanceChangesUnread)
    store.service.pending[1].resume(returning: [Change(value: "current")])
    await current.value
    precondition(store.attendanceChangesUnread.map(\\.value) == ["current"] && !store.loadingAttendanceChangesUnread)
}
await run()
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('iOS shows acceptance progress and stale-proposal errors in both entry points', () => {
    const views = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeViews.swift', import.meta.url), 'utf8');
    const message = views.slice(
        views.indexOf('private func attendanceProposalAcceptanceMessage('),
        views.indexOf('private struct EmployeeAttendanceChangesAlert:')
    );
    const alert = views.slice(
        views.indexOf('private struct EmployeeAttendanceChangesAlert:'),
        views.indexOf('private struct EmployeeAttendanceChangesHistory:')
    );
    const history = views.slice(views.indexOf('private struct EmployeeAttendanceChangesHistory:'));
    assert.match(alert, /ProgressView\(\).*Conferma in corso…/s);
    assert.match(alert, /acceptanceErrors\[card\.id\]/);
    assert.match(alert, /attendanceProposalAcceptanceMessage\(/);
    assert.match(history, /ProgressView\(\).*Conferma in corso…/s);
    assert.match(history, /acceptanceErrors\[card\.id\]/);
    assert.match(history, /attendanceProposalAcceptanceMessage\(/);

    const source = `
import Foundation
${message}
precondition(attendanceProposalAcceptanceMessage("40001: La timbratura è cambiata: chiedi all’ufficio una nuova proposta.") ==
    "Questa proposta è superata perché la timbratura è stata aggiornata. Chiedi all'ufficio una nuova proposta.")
precondition(attendanceProposalAcceptanceMessage("Rete non disponibile") ==
    "Conferma non riuscita: Rete non disponibile")
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});
