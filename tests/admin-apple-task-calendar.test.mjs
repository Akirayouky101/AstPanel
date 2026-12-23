import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

test('Il calendario Apple riconosce i rientri anche nei weekend', () => {
  const model = readFileSync(new URL('../ASTIOS/ASTPanel/Models/AdminTask.swift', import.meta.url), 'utf8');
  const source = `${model}
let decoder = JSONDecoder()
decoder.keyDecodingStrategy = .convertFromSnakeCase
let json = """
{"id":"00000000-0000-4000-8000-000000000001","titolo":"Rientro",
"parent_task_id":"00000000-0000-4000-8000-000000000002",
"data_inizio":"2026-12-20","scadenza":"2026-12-20","ora_inizio":"09:00","ora_fine":"11:30"}
"""
let task = try decoder.decode(AdminTask.self, from: Data(json.utf8))
precondition(task.parentTaskId?.uuidString == "00000000-0000-4000-8000-000000000002")
precondition(task.calendarEntries.count == 1)
precondition(task.calendarEntries[0].date == "2026-12-20")
precondition(task.calendarEntries[0].startTime == "09:00")
let multi = """
{"id":"00000000-0000-4000-8000-000000000003","data_inizio":"2026-12-20","scadenza":"2026-12-21",
"giornate_json":"[{\\\\"data\\\\":\\\\"2026-12-20\\\\",\\\\"ora_inizio\\\\":\\\\"10:00\\\\",\\\\"ora_fine\\\\":\\\\"12:00\\\\"}]"}
"""
let detailed = try decoder.decode(AdminTask.self, from: Data(multi.utf8))
precondition(detailed.calendarEntries.count == 1)
precondition(detailed.calendarEntries[0].date == "2026-12-20")
precondition(detailed.calendarEntries[0].startTime == "10:00")
`;
  const result = spawnSync('swift', ['-'], { input: source, encoding: 'utf8', timeout: 120000 });
  assert.equal(result.status, 0, `${result.stdout}\n${result.stderr}`);
});
