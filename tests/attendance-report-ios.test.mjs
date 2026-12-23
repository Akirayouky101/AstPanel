import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

test('iOS report data reads every page for the selected employee and month', () => {
    const service = readFileSync(new URL('../ASTIOS/ZGDipendenti/Sources/EmployeeSupabaseService.swift', import.meta.url), 'utf8');
    const load = service.slice(service.indexOf('    func loadAttendance('), service.indexOf('    func loadCommunications('));
    const formatter = service.slice(service.indexOf('private extension DateFormatter {'), service.indexOf('    static let isoDay:'));
    const source = `
import Foundation
struct EmployeeSession {}
struct EmployeeAttendance: Decodable { let id: Int }
final class Probe {
    var queries: [[URLQueryItem]] = []
${load}
    private func get<T: Decodable>(_ table: String, query: [URLQueryItem], session active: EmployeeSession) async throws -> T {
        precondition(table == "timbrature_giornaliere")
        queries.append(query)
        let offset = Int(query.first { $0.name == "offset" }!.value!)!
        let count = offset == 0 ? 500 : 2
        let rows = (offset..<(offset + count)).map { ["id": $0] }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: rows))
    }
}
${formatter}
}
let probe = Probe()
let month = DateFormatter.attendanceDay.date(from: "2028-02-01")!
let entries = try await probe.loadAttendance(employeeID: "employee-1", month: month, session: EmployeeSession())
precondition(entries.count == 502 && entries.last?.id == 501)
precondition(probe.queries.map { $0.first { $0.name == "offset" }?.value } == ["0", "500"])
for query in probe.queries {
    precondition(query.first { $0.name == "user_id" }?.value == "eq.employee-1")
    precondition(query.filter { $0.name == "giorno" }.map { $0.value } == ["gte.2028-02-01", "lte.2028-02-29"])
}
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});
