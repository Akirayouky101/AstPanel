import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import test from 'node:test';

test('iOS attendance summaries use approved daily bands and shared night accounting', () => {
    const root = new URL('../ASTIOS/', import.meta.url);
    const service = readFileSync(new URL('ZGDipendenti/Sources/EmployeeSupabaseService.swift', root), 'utf8');
    const model = service.slice(service.indexOf('struct EmployeeAttendance:'), service.indexOf('struct EmployeeCalendarAbsence:'));
    const breakdown = readFileSync(new URL('ASTPanel/Models/AttendanceBreakdown.swift', root), 'utf8');
    const source = `
import Foundation
${breakdown}
${model}
func entry(_ id: String, status: String, hours: Double, date: String, day: String,
           daily: Double, entry: String, exit: String, startedAt: String, endedAt: String) throws -> EmployeeAttendance {
    let values: [String:Any] = [
        "id": id, "data": date, "giorno": day, "tipo": "normale", "stato": status,
        "ore_lavorate": hours, "ore_giornaliere": daily, "ora_ingresso": entry, "ora_uscita": exit,
        "ingresso_at": startedAt, "uscita_at": endedAt
    ]
    return try JSONDecoder().decode(EmployeeAttendance.self, from: JSONSerialization.data(withJSONObject: values))
}
let rows = try [
    entry("day", status:"approved", hours:8, date:"2026-11-02", day:"2026-11-02", daily:8,
          entry:"08:00", exit:"16:00", startedAt:"2026-11-02T07:00:00Z", endedAt:"2026-11-02T15:00:00Z"),
    entry("extra", status:"approved", hours:1.5, date:"2026-11-02", day:"2026-11-02", daily:1.5,
          entry:"17:00", exit:"18:30", startedAt:"2026-11-02T16:00:00Z", endedAt:"2026-11-02T17:30:00Z"),
    entry("night", status:"approved", hours:2, date:"2026-11-01", day:"2026-11-01", daily:2,
          entry:"22:00", exit:"00:00", startedAt:"2026-11-01T21:00:00Z", endedAt:"2026-11-01T23:00:00Z"),
    entry("pending", status:"pending", hours:50, date:"2026-11-02", day:"2026-11-02", daily:50,
          entry:"08:00", exit:"16:00", startedAt:"2026-11-02T07:00:00Z", endedAt:"2026-11-02T15:00:00Z")
]
let summary = EmployeeAttendanceSummary(rows)
precondition(summary.ordinaryHours == 8)
precondition(summary.overtimeHours == 1.5)
precondition(summary.festiveHours == 2)
precondition(summary.nightHours == 2)
precondition(summary.festiveNightHours == 2)
precondition(summary.totalHours == 11.5)
`;
    const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
    assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);

    const employeeViews = readFileSync(new URL('ZGDipendenti/Sources/EmployeeViews.swift', root), 'utf8');
    const adminView = readFileSync(new URL('ASTPanel/Views/TimeManagementView.swift', root), 'utf8');
    assert.ok(employeeViews.includes('EmployeeAttendanceSummary(store.attendanceHistory)'));
    assert.ok(adminView.includes('AttendanceHoursBreakdown.byEmployeeDay(allWorkRows)'));
});
