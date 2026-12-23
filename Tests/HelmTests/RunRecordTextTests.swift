import Testing
@testable import Helm

@Suite struct RunRecordTextTests {
    private func result(rotated: String? = nil) -> RunRecordResult {
        RunRecordResult(render: RunRecordRender(file: ".planning/trace.jsonl", capped: "false", rotated: rotated, lifecycle: "3"))
    }

    @Test func theScopeLineHasTheFileAndRotatedShowsOnlyWhenSet() {
        let line = RunRecordText.make(result: result()).scopeLine ?? ""
        #expect(line.contains(".planning/trace.jsonl") && !line.contains("rotated"))
        #expect(RunRecordText.make(result: result(rotated: "true")).scopeLine?.contains("rotated: true") == true)
    }

    @Test func theCountsLineSaysNotGivenForAnAbsentCount() {
        #expect(RunRecordText.make(result: result()).countsLine == "events: lifecycle 3  outcome not given")
    }

    @Test func aFailureGivesReasonsAndNoFigures() {
        let text = RunRecordText.make(result: RunRecordResult(reasons: ["render broke"]))
        #expect(text.reasons == ["render broke"] && text.countsLine == nil && text.scopeLine == nil)
    }
}
