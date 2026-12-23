import Foundation
import Testing
@testable import Helm

@Suite struct CadenceConfigCheckTests {
    private func get(_ planCheck: Bool = true, diffGate: String = "off", warnings: String = "[]") -> String {
        #"{"ok":true,"values":{"workflow.plan_check":\#(planCheck),"review.triggers.plan.gate":"advisory","review.triggers.diff.gate":"\#(diffGate)"},"warnings":\#(warnings)}"#
    }

    private func check(_ text: String) throws -> CadenceConfigCheck {
        try CadenceConfigCheck.parse(text).get()
    }

    @Test func tableListsTheThreeKeysInOrder() {
        #expect(CadenceConfigCheck.recommended.map(\.key) == [
            "workflow.plan_check", "review.triggers.plan.gate", "review.triggers.diff.gate"])
        #expect(CadenceConfigCheck.recommendedValue(for: "review.triggers.diff.gate") == .string("off"))
        #expect(CadenceConfigCheck.recommendedValue(for: "planning.code_map") == nil)
    }

    @Test func recommendedValuesFlagNothing() throws {
        #expect(try check(get()).rows.filter(\.differs).isEmpty)
    }

    @Test func twoDifferingKeysAreFlaggedExactly() throws {
        let rows = try check(get(false, diffGate: "blocking")).rows
        #expect(rows.filter(\.differs).map(\.key) == ["workflow.plan_check", "review.triggers.diff.gate"])
    }

    @Test func aMissingKeyIsUnsetAndFlagged() throws {
        let text = #"{"ok":true,"values":{"workflow.plan_check":true},"warnings":[]}"#
        let rows = try check(text).rows
        #expect(rows.count == 3)
        #expect(rows[1].current == nil && rows[1].differs)
    }

    @Test func anUnknownKeyFailsWithItsReason() {
        let unknown = #"{"ok":false,"reason":"unknown-key","detail":["review.triggers"],"hint":"keys"}"#
        guard case .failure(let problem) = CadenceConfigCheck.parse(unknown) else { Issue.record("expected failure"); return }
        #expect(problem.reason.contains("unknown-key") && problem.reason.contains("review.triggers"))
    }

    @Test func retiredKeyWarningTextIsReturned() throws {
        let result = try check(get(warnings: #"["config key \"model.effort.cad-executor\" was retired"]"#))
        #expect(result.warnings.first?.contains("retired") == true)
    }

    @Test func failureAndGarbageGiveAReasonAndNoRows() {
        for text in [#"{"ok":false,"reason":"bad"}"#, "garbage"] {
            guard case .failure = CadenceConfigCheck.parse(text) else { Issue.record("expected failure for \(text)"); return }
        }
    }
}
