import Foundation

@main
struct TaskWorkSummaryTests {
    static func main() throws {
        func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
        let json = """
        {"root_task_id":"00000000-0000-0000-0000-000000000001","visibility_unverified":true,"sessions":[
          {"id":"10000000-0000-0000-0000-000000000001","task_id":"00000000-0000-0000-0000-000000000001","task_title":"Iniziale","user_id":"20000000-0000-0000-0000-000000000001","user_name":"Anna","started_at":"2026-03-10T07:00:00Z","ended_at":"2026-03-10T11:00:00Z","pauses":[{"started_at":"2026-03-10T09:00:00Z","ended_at":"2026-03-10T09:30:00Z"}]},
          {"id":"10000000-0000-0000-0000-000000000002","task_id":"00000000-0000-0000-0000-000000000002","task_title":"Rientro","user_id":"20000000-0000-0000-0000-000000000001","user_name":"Anna","started_at":"2026-03-11T07:00:00Z","ended_at":"2026-03-11T09:00:00Z","pauses":[]},
          {"id":"10000000-0000-0000-0000-000000000003","task_id":"00000000-0000-0000-0000-000000000002","task_title":"Rientro","user_id":"20000000-0000-0000-0000-000000000002","user_name":"Bruno","started_at":"2026-03-11T22:30:00Z","ended_at":"2026-03-12T00:30:00Z","pauses":[{"started_at":"2026-03-11T22:45:00Z","ended_at":"2026-03-11T23:15:00Z"}]},
          {"id":"10000000-0000-0000-0000-000000000004","task_id":"00000000-0000-0000-0000-000000000002","task_title":"Rientro","user_id":"20000000-0000-0000-0000-000000000002","user_name":"Bruno","started_at":"2026-03-12T08:00:00Z","ended_at":null,"pauses":[{"started_at":"2026-03-12T08:30:00Z","ended_at":null}]}
        ]}
        """
        let summary = try TaskWorkSummary.decode(Data(json.utf8))
        let people = summary.people()
        let groups = summary.groupedByClassification()
        precondition(groups.count == 2)
        precondition(groups[0].1.first { $0.name == "Anna" }!.seconds == 3.5 * 3600)
        precondition(groups[1].1.first { $0.name == "Anna" }!.seconds == 2 * 3600)
        precondition(summary.visibilityUnverified && people.count == 2)
        let anna = people.first { $0.name == "Anna" }!
        precondition(anna.seconds == 5.5 * 3600 && !anna.partial && anna.days.count == 2)
        precondition(anna.days[0].sessions[0].seconds == 3.5 * 3600)
        precondition(anna.days[1].sessions[0].session.taskId != summary.rootTaskId)
        let bruno = people.first { $0.name == "Bruno" }!
        precondition(bruno.partial && bruno.seconds == 2 * 3600 && bruno.days.count == 2)
        precondition(bruno.days[0].sessions[0].seconds == 15 * 60)
        precondition(bruno.days[1].sessions[0].seconds == 75 * 60)
        precondition(bruno.days[1].sessions[1].seconds == 30 * 60)
        precondition(bruno.days[1].seconds == 105 * 60 && bruno.openSessions.count == 1)
        precondition(bruno.days[1].sessions[1].session.endedAt == nil)
        let beforeMidnight = bruno.days[0].sessions[0]
        let afterMidnight = bruno.days[1].sessions[0]
        precondition(beforeMidnight.work.count == 1 && beforeMidnight.pauses.count == 1)
        precondition(beforeMidnight.work[0].start == date("2026-03-11T22:30:00Z"))
        precondition(beforeMidnight.work[0].end == date("2026-03-11T22:45:00Z"))
        precondition(beforeMidnight.pauses[0].start == date("2026-03-11T22:45:00Z"))
        precondition(beforeMidnight.pauses[0].end == date("2026-03-11T23:00:00Z"))
        precondition(beforeMidnight.pauses[0].endsAtDayBoundary)
        precondition(afterMidnight.pauses.count == 1 && afterMidnight.work.count == 1)
        precondition(afterMidnight.pauses[0].start == date("2026-03-11T23:00:00Z"))
        precondition(afterMidnight.pauses[0].startsAtDayBoundary)
        precondition(afterMidnight.pauses[0].end == date("2026-03-11T23:15:00Z"))
        precondition(afterMidnight.work[0].start == date("2026-03-11T23:15:00Z"))
        precondition(afterMidnight.work[0].end == date("2026-03-12T00:30:00Z"))
        let pausedSession = bruno.days[1].sessions[1]
        precondition(pausedSession.work[0].end == date("2026-03-12T08:30:00Z"))
        precondition(pausedSession.pauses[0].start == date("2026-03-12T08:30:00Z"))
        precondition(pausedSession.pauses[0].end == nil)
        let invalid = json.replacingOccurrences(of: "2026-03-10T09:30:00Z", with: "2026-03-10T08:30:00Z")
        do {
            _ = try TaskWorkSummary.decode(Data(invalid.utf8))
            fatalError("Intervallo non valido accettato")
        } catch { }
        let daylight = """
        {"root_task_id":"00000000-0000-0000-0000-000000000001","visibility_unverified":true,"sessions":[
          {"id":"10000000-0000-0000-0000-000000000001","task_id":"00000000-0000-0000-0000-000000000001","task_title":"Iniziale","user_id":"20000000-0000-0000-0000-000000000001","user_name":"Anna","started_at":"2026-03-28T22:30:00Z","ended_at":"2026-03-29T02:30:00Z","pauses":[{"started_at":"2026-03-29T00:00:00Z","ended_at":"2026-03-29T00:15:00Z"},{"started_at":"2026-03-29T00:15:00Z","ended_at":"2026-03-29T00:45:00Z"}]}
        ]}
        """
        let dstPerson = try TaskWorkSummary.decode(Data(daylight.utf8)).people()[0]
        precondition(dstPerson.days.count == 2 && dstPerson.seconds == 3.25 * 3600)
        precondition(dstPerson.days[0].sessions[0].seconds == 30 * 60)
        precondition(dstPerson.days[1].sessions[0].seconds == 2.75 * 3600)
        precondition(dstPerson.days[0].sessions[0].work[0].end == date("2026-03-28T23:00:00Z"))
        precondition(dstPerson.days[0].sessions[0].work[0].endsAtDayBoundary)
        precondition(dstPerson.days[1].sessions[0].work[0].start == date("2026-03-28T23:00:00Z"))
        precondition(dstPerson.days[1].sessions[0].work[0].startsAtDayBoundary)
        let open = """
        {"root_task_id":"00000000-0000-0000-0000-000000000001","visibility_unverified":true,"sessions":[
          {"id":"10000000-0000-0000-0000-000000000001","task_id":"00000000-0000-0000-0000-000000000001","task_title":"Iniziale","user_id":"20000000-0000-0000-0000-000000000001","user_name":"Anna","started_at":"2026-03-12T08:00:00Z","ended_at":null,"pauses":[{"started_at":"2026-03-12T08:30:00Z","ended_at":"2026-03-12T08:45:00Z"},{"started_at":"2026-03-12T09:00:00Z","ended_at":"2026-03-12T09:15:00Z"}]},
          {"id":"10000000-0000-0000-0000-000000000002","task_id":"00000000-0000-0000-0000-000000000001","task_title":"Iniziale","user_id":"20000000-0000-0000-0000-000000000002","user_name":"Bruno","started_at":"2026-03-12T08:00:00Z","ended_at":null,"pauses":[]}
        ]}
        """
        let openPeople = try TaskWorkSummary.decode(Data(open.utf8)).people()
        precondition(openPeople[0].seconds == 45 * 60 && openPeople[0].partial)
        precondition(openPeople[1].seconds == 0 && openPeople[1].openSessions.count == 1)
        let unfinished = openPeople[1].days[0].sessions[0].work[0]
        precondition(unfinished.start == date("2026-03-12T08:00:00Z") && unfinished.end == nil)
        let resumed = openPeople[0].days[0].sessions[0].work.last!
        precondition(resumed.start == date("2026-03-12T09:15:00Z") && resumed.end == nil)
        precondition(openPeople[0].days[0].sessions[0].work.count == 3)
        let invalidResponses = [
            daylight.replacingOccurrences(of: "2026-03-29T00:15:00Z", with: "2026-03-29T00:30:00Z", options: [], range: daylight.range(of: "2026-03-29T00:15:00Z")),
            daylight.replacingOccurrences(of: "2026-03-29T00:45:00Z", with: "2026-03-29T03:00:00Z"),
            daylight.replacingOccurrences(of: "2026-03-29T00:00:00Z", with: "2026-03-28T22:00:00Z"),
            daylight.replacingOccurrences(of: #""ended_at":"2026-03-29T00:15:00Z""#, with: #""ended_at":null"#),
            open.replacingOccurrences(of: #""ended_at":"2026-03-12T08:45:00Z""#, with: #""ended_at":null"#)
        ]
        for response in invalidResponses {
            do {
                _ = try TaskWorkSummary.decode(Data(response.utf8))
                fatalError("Pausa non valida accettata")
            } catch { }
        }
        precondition(TaskWorkSummary.needsSummary(taskExists: true, previousProgress: 95, previousStatus: "in_corso", newProgress: 100, newStatus: "in_corso"))
        precondition(TaskWorkSummary.needsSummary(taskExists: true, previousProgress: 50, previousStatus: "in_corso", newProgress: 50, newStatus: "completato"))
        precondition(!TaskWorkSummary.needsSummary(taskExists: false, previousProgress: 0, previousStatus: "da_fare", newProgress: 100, newStatus: "completato"))
        precondition(!TaskWorkSummary.needsSummary(taskExists: true, previousProgress: 100, previousStatus: "in_corso", newProgress: 100, newStatus: "completato"))
        precondition(!TaskWorkSummary.needsSummary(taskExists: true, previousProgress: 100, previousStatus: "completato", newProgress: 100, newStatus: "completato"))
        precondition(!TaskWorkSummary.needsSummary(taskExists: true, previousProgress: 90, previousStatus: "in_corso", newProgress: 95, newStatus: "in_corso"))
        print("TaskWorkSummaryTests: OK")
    }
}
