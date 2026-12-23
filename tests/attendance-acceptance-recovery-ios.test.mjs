import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

test('iOS reconciles an uncertain acceptance before allowing another submission', () => {
    const store = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeAppStore.swift', import.meta.url), 'utf8');
    const methods = store.slice(store.indexOf('    func acceptAttendanceChange('), store.indexOf('    func requestAttendanceCorrection('));
    const source = `
import Foundation
struct UserDefaults {
    static var standard = UserDefaults()
    static var values: [String: Bool] = [:]
    func bool(forKey key: String) -> Bool { Self.values[key] ?? false }
    func set(_ value: Bool, forKey key: String) { Self.values[key] = value }
    func removeObject(forKey key: String) { Self.values.removeValue(forKey: key) }
}
struct Profile { let id: String }
struct EmployeeSession {}
indirect enum EmployeeJSONValue {
    case object([String: EmployeeJSONValue])
    case string(String)
    var stringValue: String? { if case .string(let value) = self { return value }; return nil }
}
struct EmployeeAttendanceChange {
    let id: String
    let revision: Int
    let status: String
    let alignmentPayload: EmployeeJSONValue?
}
enum Failure: Error { case timeout, offline }
@MainActor final class Service {
    var sends = 0
    var readFails = false
    var result = EmployeeAttendanceChange(id: "proposal", revision: 1, status: "pending", alignmentPayload: nil)
    func acceptAttendanceChange(_ change: EmployeeAttendanceChange, session: EmployeeSession) async throws {
        sends += 1
        throw Failure.timeout
    }
    func decideAttendanceShift(_ change: EmployeeAttendanceChange, index: Int, accept: Bool, note: String?, session: EmployeeSession) async throws {
        sends += 1
        throw Failure.timeout
    }
    func loadAttendanceChange(_ change: EmployeeAttendanceChange, employeeID: String, session: EmployeeSession) async throws -> EmployeeAttendanceChange {
        if readFails { throw Failure.offline }
        return result
    }
}
@MainActor final class Probe {
    let service: Service
    init(service: Service) { self.service = service }
    var profile: Profile? = Profile(id: "employee")
    var session: EmployeeSession? = EmployeeSession()
    var attendanceChangesSaving = false
    var attendanceChangesSaveRequest = UUID()
    var attendanceChangesError: String?
    var refreshCount = 0
    func refreshAttendanceChanges() async {}
    func refreshAttendance() async { refreshCount += 1 }
${methods}
}
@MainActor func run() async {
    let proposal = EmployeeAttendanceChange(id: "proposal", revision: 1, status: "pending", alignmentPayload: nil)
    let store = Probe(service: Service())
    store.service.readFails = true
    let first = await store.acceptAttendanceChange(proposal)
    precondition(!first && store.service.sends == 1 && store.attendanceChangesError!.contains("verificare"))
    store.service.readFails = false
    store.service.result = EmployeeAttendanceChange(id: "proposal", revision: 2, status: "accepted", alignmentPayload: nil)
    let reopened = Probe(service: store.service)
    let second = await reopened.acceptAttendanceChange(proposal)
    precondition(second && store.service.sends == 1 && reopened.refreshCount == 1)
    let third = await reopened.acceptAttendanceChange(proposal)
    precondition(third && store.service.sends == 2)
    store.service.result = proposal
    let pending = await reopened.acceptAttendanceChange(proposal)
    precondition(!pending && reopened.attendanceChangesError!.contains("ancora in sospeso"))
    store.service.result = EmployeeAttendanceChange(id: "proposal", revision: 2, status: "pending",
        alignmentPayload: .object(["shift_decisions": .object(["0": .object(["status": .string("accepted")])])]))
    let monthly = await reopened.decideAttendanceShift(proposal, index: 0, accept: true)
    precondition(monthly && reopened.refreshCount == 3)
}
await run()
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});
