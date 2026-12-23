import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, rmSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../../', import.meta.url));
const service = readFileSync(new URL('../Sources/EmployeeSupabaseService.swift', import.meta.url), 'utf8');
const store = readFileSync(new URL('../Sources/EmployeeAppStore.swift', import.meta.url), 'utf8');
const models = service.slice(service.indexOf('enum EmployeeTaskWorkAction:'), service.indexOf('struct EmployeeAttendance:'));
const methods = store.slice(store.indexOf('    @Published private(set) var taskWorkState:'), store.indexOf('    func refreshAttendanceChanges()'));

test('employee work clock: net pauses, server clock, durable retry, account isolation and fail-closed', () => {
    const scratch = `.ios-work-clock-test-${process.pid}`;
    const source = `
import Foundation
import Combine
${models}
let taskID = UUID()
let otherTaskID = UUID()
let userID = UUID()
let stamp = Date(timeIntervalSince1970: 1_800_000_000)
func session(_ start: Double, _ end: Double?, _ pauses: [(Double, Double?)]) -> EmployeeTaskWorkState.Session {
    .init(id: UUID(), task_id: taskID, started_at: stamp.addingTimeInterval(start),
          ended_at: end.map { stamp.addingTimeInterval($0) },
          pauses: pauses.map { .init(started_at: stamp.addingTimeInterval($0.0),
                                     ended_at: $0.1.map { stamp.addingTimeInterval($0) }) })
}
let empty = EmployeeTaskWorkState(sessions: [], open_task_id: nil, server_now: stamp)
let running = EmployeeTaskWorkState(sessions: [
    session(0, 100, [(10, 30), (20, 40)]),
    session(200, nil, [(220, 230), (250, nil)])
], open_task_id: taskID, server_now: stamp.addingTimeInterval(300))
try running.validate(taskID: taskID)
precondition(running.netSeconds(at: stamp.addingTimeInterval(300)) == 110)
precondition(running.netSeconds(at: stamp.addingTimeInterval(900)) == 110)
let closed = EmployeeTaskWorkState(sessions: [session(0, 100, [(10, 40)])], open_task_id: nil, server_now: stamp)
precondition(closed.netSeconds(at: stamp.addingTimeInterval(-3600)) == 70)
precondition(running.actions(taskID: taskID, finished: true) == [.resume, .finish])
precondition(empty.actions(taskID: taskID, finished: false) == [.start])
precondition(empty.actions(taskID: taskID, finished: true).isEmpty)
let elsewhere = EmployeeTaskWorkState(sessions: [], open_task_id: otherTaskID, server_now: stamp)
precondition(elsewhere.actions(taskID: taskID, finished: false).isEmpty)
let invalid = EmployeeTaskWorkState(sessions: [session(200, 100, [])], open_task_id: nil, server_now: stamp)
do { try invalid.validate(taskID: taskID); fatalError("invalid state accepted") } catch {}
let fractional = Data("{\\"sessions\\":[],\\"open_task_id\\":null,\\"server_now\\":\\"2026-12-11T14:00:00.123456+00:00\\"}".utf8)
let decoded = try EmployeeTaskWorkState.decode(EmployeeTaskWorkState.self, from: fractional)
precondition(decoded.server_now.timeIntervalSince1970 > 0)
for raw in [
    "{\\"sessions\\":[],\\"open_task_id\\":null}",
    "{\\"sessions\\":[],\\"open_task_id\\":null,\\"server_now\\":null}"
] {
    do {
        _ = try EmployeeTaskWorkState.decode(EmployeeTaskWorkState.self, from: Data(raw.utf8))
        fatalError("missing or null server clock accepted")
    } catch {}
}
do {
    _ = try EmployeeTaskWorkState.decode(EmployeeTaskWorkState.self, from: Data("{\\"sessions\\":[],\\"server_now\\":\\"invalid\\"}".utf8))
    fatalError("malformed time accepted")
} catch {}

struct Profile { let id: String }
struct EmployeeSession {}
enum Failure: Error { case responseLost }
@MainActor final class FakeService {
    var journal: EmployeeTaskWorkJournal
    var failAction = false
    var failState = false
    var rejectAction = false
    var delay = false
    var state = empty
    var sent: [EmployeeTaskWorkPending] = []
    init(_ journal: EmployeeTaskWorkJournal) { self.journal = journal }
    func taskWorkState(taskID: UUID, session: EmployeeSession) async throws -> EmployeeTaskWorkState {
        if failState { throw Failure.responseLost }
        return state
    }
    func taskWorkAction(_ pending: EmployeeTaskWorkPending, session: EmployeeSession) async throws {
        // The real store must persist the complete operation before touching the network.
        let saved = try journal.read(userID: pending.userID)
        precondition(saved == pending)
        sent.append(pending)
        if delay { try await Task.sleep(nanoseconds: 50_000_000) }
        if failAction { throw Failure.responseLost }
        if rejectAction { throw EmployeeTaskWorkRejection(message: "Lavorazione non assegnata.") }
    }
}
@MainActor final class Harness: ObservableObject {
    var profile: Profile?
    var session: EmployeeSession? = EmployeeSession()
    let service: FakeService
    init(_ journal: EmployeeTaskWorkJournal, _ service: FakeService, user: UUID = userID) {
        self.taskWorkJournal = journal
        self.service = service
        self.profile = Profile(id: user.uuidString)
    }
    func logout() { resetTaskWork(); profile = nil }
${methods}
}
let directory = URL(fileURLWithPath: "${scratch}", isDirectory: true)
let journal = EmployeeTaskWorkJournal(directory: directory)
let api = FakeService(journal)
let first = Harness(journal, api)
precondition(first.taskWorkNow == nil)
await first.loadTaskWork(taskID: taskID)
precondition(abs(first.taskWorkNow!.timeIntervalSince(stamp)) < 2)
api.failAction = true
await first.performTaskWork(taskID: taskID, action: .start, finished: false)
let pending = try journal.read(userID: userID)!
precondition(pending.action == .start && pending.taskID == taskID)
precondition(first.taskWorkState == nil && first.taskWorkError!.contains("Esito non confermato"))
first.logout()
let afterLogout = try journal.read(userID: userID)
precondition(afterLogout == pending)

let isolated = Harness(journal, api, user: UUID())
await isolated.loadTaskWork(taskID: taskID)
precondition(isolated.taskWorkPending == nil)
let restarted = Harness(journal, api)
await restarted.loadTaskWork(taskID: otherTaskID)
precondition(restarted.taskWorkPending == pending)
api.failAction = false
api.failState = true
await restarted.performTaskWork(taskID: otherTaskID, action: nil, finished: false)
precondition(api.sent.last == pending)
let afterFailedRefresh = try journal.read(userID: userID)
precondition(afterFailedRefresh == nil && restarted.taskWorkPending == nil)
precondition(restarted.taskWorkState == nil && restarted.taskWorkNow == nil)
precondition(restarted.taskWorkError!.contains("Timbratura confermata dalla ricevuta"))
api.failState = false
await restarted.loadTaskWork(taskID: otherTaskID)
precondition(api.sent.count == 2 && api.sent.allSatisfy { $0 == pending })
let afterConfirmation = try journal.read(userID: userID)
precondition(afterConfirmation == nil)
precondition(restarted.taskWorkPending == nil && restarted.taskWorkState != nil)

await restarted.loadTaskWork(taskID: taskID)
api.delay = true
let call = Task { await restarted.performTaskWork(taskID: taskID, action: .start, finished: false) }
await Task.yield()
await restarted.performTaskWork(taskID: taskID, action: .start, finished: false)
await call.value
precondition(api.sent.count == 3, "double tap issued another request")

api.delay = false
api.rejectAction = true
await restarted.loadTaskWork(taskID: taskID)
await restarted.performTaskWork(taskID: taskID, action: .start, finished: false)
let rejectedFirstAttempt = try journal.read(userID: userID)
precondition(rejectedFirstAttempt == nil && restarted.taskWorkPending == nil)
precondition(restarted.taskWorkError!.contains("Richiesta rifiutata dal database"))
precondition(restarted.taskWorkState == nil && restarted.taskWorkNow == nil)

api.rejectAction = false
api.failAction = true
await restarted.loadTaskWork(taskID: taskID)
await restarted.performTaskWork(taskID: taskID, action: .start, finished: false)
let ambiguous = try journal.read(userID: userID)!
api.failAction = false
api.rejectAction = true
let retryAfterRestart = Harness(journal, api)
await retryAfterRestart.loadTaskWork(taskID: taskID)
await retryAfterRestart.performTaskWork(taskID: taskID, action: nil, finished: false)
let rejectedRetry = try journal.read(userID: userID)
precondition(rejectedRetry == ambiguous && retryAfterRestart.taskWorkPending == ambiguous)
precondition(retryAfterRestart.taskWorkError!.contains("tentativo precedente resta non confermato"))
precondition(api.sent.count == 6)

let corruptURL = directory.appendingPathComponent("\\(userID.uuidString).json")
try Data("broken journal".utf8).write(to: corruptURL)
await restarted.loadTaskWork(taskID: taskID)
precondition(restarted.taskWorkState == nil && restarted.taskWorkError != nil)
await restarted.performTaskWork(taskID: taskID, action: .start, finished: false)
precondition(api.sent.count == 6, "corrupt journal must never trigger network writes")

let blocked = directory.appendingPathComponent("not-a-directory")
try Data().write(to: blocked)
let failingJournal = EmployeeTaskWorkJournal(directory: blocked)
let failedAPI = FakeService(failingJournal)
let failedStore = Harness(failingJournal, failedAPI)
await failedStore.loadTaskWork(taskID: taskID)
await failedStore.performTaskWork(taskID: taskID, action: .start, finished: false)
precondition(failedAPI.sent.isEmpty && failedStore.taskWorkState == nil)
print("Work clock assertions passed")
`;
    try {
        const result = spawnSync('swift', ['-'], { cwd: root, input: source, encoding: 'utf8', timeout: 120000 });
        assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
    } finally {
        rmSync(new URL(`../../../${scratch}`, import.meta.url), { recursive: true, force: true });
    }
});

test('employee RPC payloads and note/signature patches never write administrative progress or state', () => {
    const rpcMethods = service.slice(service.indexOf('    func taskWorkState('), service.indexOf('    func signIn('));
    const taskMethods = service.slice(service.indexOf('    func updateTask('), service.indexOf('    private func makeTaskReport('));
    const source = `
import Foundation
${models}
struct EmployeeSession {}
struct EmployeeTask { let id: String }
enum EmployeeServiceError: Error { case requestFailed(String) }
enum SupabaseConfiguration { static let baseURL = URL(string: "https://example.invalid")! }
extension DateFormatter {
    static var isoDay: DateFormatter {
        let value = DateFormatter()
        value.dateFormat = "yyyy-MM-dd"
        return value
    }
}
final class Probe {
    var patches: [[String: Any]] = []
    var calls: [(String, [String: Any])] = []
    var response = Data()
${rpcMethods}
${taskMethods}
    private func rpcData(_ name: String, values: [String: Any], session: EmployeeSession) async throws -> Data {
        calls.append((name, values))
        return response
    }
    private func patch(_ table: String, query: [URLQueryItem], values: [String: Any], session: EmployeeSession) async throws {
        precondition(table == "tasks")
        patches.append(values)
    }
    private func makeRequest(url: URL, method: String, token: String) -> URLRequest { URLRequest(url: url) }
    private func sessionData(for request: URLRequest) async throws -> Data { Data() }
    private func makeTaskReport(_ task: EmployeeTask, signaturePNG: Data) -> Data { Data() }
}
`;
    const runnable = source
        .replace('struct EmployeeSession {}', 'struct EmployeeSession { let accessToken = "test-only" }')
        + `
let probe = Probe()
let taskID = UUID()
let actor = EmployeeSession()
let task = EmployeeTask(id: taskID.uuidString)
try await probe.updateTask(task, notes: "Nota preservata", startTime: "08:00", endTime: "", session: actor)
precondition(Set(probe.patches[0].keys) == Set(["note_progresso", "ora_inizio", "ora_fine"]))
precondition(probe.patches[0]["note_progresso"] as? String == "Nota preservata")
precondition(probe.patches[0]["ora_fine"] is NSNull)
_ = try await probe.signTask(task, signaturePNG: Data([1, 2, 3]), session: actor)
precondition(Set(probe.patches[1].keys) == Set(["firma_cliente", "firma_timestamp"]))
precondition(Set(probe.patches[2].keys) == Set(["pdf_report_url"]))
precondition(probe.patches.allSatisfy { $0["stato"] == nil && $0["progresso"] == nil })
probe.response = try JSONSerialization.data(withJSONObject: [
    "sessions": [], "open_task_id": NSNull(), "server_now": "2026-12-11T14:00:00Z"
])
_ = try await probe.taskWorkState(taskID: taskID, session: actor)
precondition(probe.calls.last!.0 == "task_work_my_state")
precondition(probe.calls.last!.1["p_task_id"] as? String == taskID.uuidString)
let pending = EmployeeTaskWorkPending(id: UUID(), taskID: taskID, userID: UUID(), action: .pause)
probe.response = try JSONSerialization.data(withJSONObject: [
    "session_id": UUID().uuidString, "task_id": taskID.uuidString,
    "action": "pause", "at": "2026-12-11T14:00:01.123456Z"
])
try await probe.taskWorkAction(pending, session: actor)
precondition(probe.calls.last!.0 == "task_work_action")
let payload = probe.calls.last!.1
precondition(Set(payload.keys) == Set(["p_request_id", "p_task_id", "p_action"]))
precondition(payload["p_request_id"] as? String == pending.id.uuidString)
precondition(payload["p_action"] as? String == "pause")
let start = EmployeeTaskWorkPending(id: UUID(), taskID: taskID, userID: UUID(), action: .start)
probe.response = try JSONSerialization.data(withJSONObject: [
    "session_id": UUID().uuidString, "task_id": taskID.uuidString,
    "action": "start", "at": "2026-12-11T14:00:01.123456Z"
])
do {
    try await probe.taskWorkAction(start, session: actor)
    fatalError("start receipt for another request accepted")
} catch EmployeeTaskWorkError.invalidState {}
probe.response = try JSONSerialization.data(withJSONObject: [
    "session_id": start.id.uuidString, "task_id": taskID.uuidString,
    "action": "start", "at": "2026-12-11T14:00:01.123456Z"
])
try await probe.taskWorkAction(start, session: actor)
probe.response = Data("{}".utf8)
do {
    try await probe.taskWorkAction(pending, session: actor)
    fatalError("invalid receipt accepted")
} catch {}
`;
    const result = spawnSync('swift', ['-'], { cwd: root, input: runnable, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});

test('only allowlisted database rejections from the action RPC are definitive', () => {
    const transport = service.slice(service.indexOf('    private func sessionData(for request:'), service.indexOf('    private func makeSession('));
    const source = `
import Foundation
${models}
enum EmployeeServiceError: Error { case requestFailed(String), invalidResponse }
struct ServiceErrorBody: Decodable { let message: String? }
final class Transport {
    var status = 403
    var payload = Data()
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        return (payload, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}
final class Probe {
    let session = Transport()
${transport}
    func send(_ request: URLRequest) async throws -> Data { try await sessionData(for: request) }
}
let probe = Probe()
var request = URLRequest(url: URL(string: "https://example.invalid/rest/v1/rpc/task_work_action")!)
request.httpMethod = "POST"
func check(_ status: Int, _ code: String, _ message: String, definitive: Bool) async throws {
    probe.session.status = status
    probe.session.payload = try JSONSerialization.data(withJSONObject: ["code": code, "message": message])
    do {
        _ = try await probe.send(request)
        fatalError("error treated as success")
    } catch is EmployeeTaskWorkRejection {
        precondition(definitive, "nondefinitive response recognized as rollback")
    } catch {
        precondition(!definitive, "known rollback lost its classification")
    }
}
try await check(403, "42501", "Lavorazione non assegnata.", definitive: true)
try await check(400, "22023", "La sessione non è in pausa.", definitive: true)
try await check(409, "23505", "È già aperta una sessione su una lavorazione.", definitive: true)
try await check(500, "42501", "Lavorazione non assegnata.", definitive: false)
try await check(403, "PGRST301", "Lavorazione non assegnata.", definitive: false)
try await check(403, "42501", "Unknown gateway failure", definitive: false)
request.url = URL(string: "https://example.invalid/rest/v1/rpc/task_work_my_state")!
try await check(403, "42501", "Lavorazione non assegnata.", definitive: false)
request.url = URL(string: "https://example.invalid/rest/v1/rpc/task_work_action")!
request.httpMethod = "GET"
try await check(403, "42501", "Lavorazione non assegnata.", definitive: false)
`;
    const result = spawnSync('swift', ['-'], { cwd: root, input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});
