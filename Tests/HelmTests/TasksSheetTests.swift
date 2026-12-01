import SwiftUI
import Testing
@testable import Helm

@MainActor
struct TasksSheetTests {
    private let tasks = [
        SessionTask(id: "a1", title: "Sleep", taskType: "local_bash", status: "running", toolUseId: nil),
        SessionTask(id: "b2", title: "Build", taskType: "local_bash", status: "running", toolUseId: nil),
        SessionTask(id: "c3", title: "Lint", taskType: "local_agent", status: "completed", toolUseId: nil),
    ]

    private final class Calls {
        var sent: [(ControlLineWriter.Subtype, [String: Any])] = []
    }

    @Test func threeTasksDrawThreeRowsAndExactlyTwoStopButtons() throws {
        let rows = TasksSheet.rows(tasks)
        #expect(rows.map(\.id) == ["a1", "b2", "c3"] && rows.filter(\.canStop).map(\.id) == ["a1", "b2"])
        let rep = try RenderSupport.render(TasksSheet(tasks: tasks, call: { _, _ in nil }, failure: .constant(nil)), .content(width: SheetWidth.medium))
        #expect(RenderSupport.distinctColours(rep) > 1)
    }

    @Test func pressingStopSendsOneStopTaskWithThatRowsId() async throws {
        #expect(try SpikeVerdicts.verdict("tasks").validated)
        let calls = Calls()
        let reason = await TasksSheet.stop("b2", call: { subtype, fields in
            calls.sent.append((subtype, fields))
            return AppAction.ControlAnswer(body: "{}", error: nil)
        })
        #expect(reason == nil && calls.sent.count == 1)
        #expect(calls.sent[0].0 == .stopTask && calls.sent[0].1["task_id"] as? String == "b2")
        #expect(ControlLineWriter.requestLine(.stopTask, fields: calls.sent[0].1) != nil)
    }

    @Test func anErrorAnswerOrNoAnswerIsShownAndTheListIsNotEdited() async {
        #expect(await TasksSheet.stop("a1", call: { _, _ in .init(body: nil, error: "no such task") }) == "no such task")
        #expect(await TasksSheet.stop("a1", call: { _, _ in nil }) == AppAction.noAnswerMessage)
        #expect(TasksSheet.rows(tasks).filter(\.canStop).count == 2)
    }

    @Test func aTaskWithoutATitleShowsItsId() {
        let row = TasksSheet.rows([SessionTask(id: "z9", title: "", taskType: "", status: "running", toolUseId: nil)])[0]
        #expect(row.title == "z9" && row.detail == "running")
    }

    @Test func anEmptyListDrawsItsNotice() throws {
        let rep = try RenderSupport.render(TasksSheet(tasks: [], call: { _, _ in nil }, failure: .constant(nil)), .content(width: SheetWidth.medium))
        #expect(RenderSupport.distinctColours(rep) > 1)
    }

    @Test func tasksAndBashesOpenTheSheetAndWorkflowsIsTheRecordedNote() throws {
        #expect(try SpikeVerdicts.verdict("tasks").validated)
        for name in ["tasks", "bashes"] { #expect(SlashMenu.action(for: "/\(name)") == .native(.tasks), "\(name)") }
        let workflows = try SpikeVerdicts.verdict("workflows")
        #expect(!workflows.validated)
        #expect(SlashMenu.action(for: "/workflows") == .note(try #require(workflows.fallback?.text)))
    }
}
