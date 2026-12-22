import Testing
@testable import Helm

@Suite struct RunRecordTextTests {
    private func result(rotated: String? = nil) -> RunRecordResult {
        let rows = [
            RunRecordRender.Dispatch(role: "cad-executor", plan: "p1", event: "return", ms: "100", tokens: "5", turns: nil),
            RunRecordRender.Dispatch(role: "cad-executor", plan: "p2", event: "return", ms: "23", tokens: nil, turns: "2")]
        let role = RunRecordRender.Role(name: "cad-executor", dispatches: "2", tokens: "5", turns: "2", unrecorded: nil,
                                        turnsUnrecorded: nil, wallMs: 123, wallCount: 2)
        return RunRecordResult(
            render: RunRecordRender(file: ".planning/trace.jsonl", capped: "false", rotated: rotated, roles: [role], brackets: rows))
    }

    @Test func wholeRecordScopeLineHasTheFileAndNoNote() {
        let line = RunRecordText.make(phase: nil, result: result()).scopeLine ?? ""
        #expect(line.contains(".planning/trace.jsonl") && !line.contains("older cycle"))
        #expect(!line.contains("rotated"))
    }

    @Test func aPhasePickAddsTheNoteAndRotatedShowsOnlyWhenSet() {
        let line = RunRecordText.make(phase: "1", result: result(rotated: "true")).scopeLine ?? ""
        #expect(line.contains("older cycle") && line.contains("rotated: true"))
    }

    @Test func roleWallClockIsTheSumAndAbsentFiguresSayNotGiven() {
        let role = RunRecordText.make(phase: nil, result: result()).roles[0]
        #expect(role.wallClock == "wall clock 123 ms (sum of 2 dispatches)")
        #expect(role.figures.contains("unrecorded not given") && role.figures.contains("dispatches 2"))
        #expect(role.dispatchRows.count == 2 && role.dispatchRows[0].contains("turns not given"))
    }

    @Test func aFailureGivesReasonsAndNoRows() {
        let text = RunRecordText.make(phase: nil, result: RunRecordResult(reasons: ["render broke"]))
        #expect(text.reasons == ["render broke"] && text.roles.isEmpty && text.scopeLine == nil)
    }

    @Test func pickerIsWholeRecordThenEachBoardPhase() {
        let rows = [WorkflowBoard.Row(n: "1", name: "Foo", display: .stage(.verify))]
        let options = RunRecordText.options(rows: rows)
        #expect(options.map(\.label) == ["Whole record", "1  Foo"] && options.map(\.phase) == [nil, "1"])
    }
}
