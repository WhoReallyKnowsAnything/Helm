import Foundation
import Testing
@testable import Helm

/// The live context percent and the spend the status fold carries (D-04, D-16, D-19). `SessionStatusFoldTests` stays unedited.
struct SessionMeterFoldTests {
    private let initLine = #"{"type":"system","subtype":"init","model":"claude-haiku-5-5"}"#

    private func result(tokens: Int) -> String {
        #"{"type":"result","result":"ok","usage":{"iterations":[{"input_tokens":\#(tokens),"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}]},"modelUsage":{"claude-haiku-5-5":{"contextWindow":1000000}}}"#
    }

    /// 320000 tokens: 100000 + 50000 + 150000 + 20000.
    private func delta(parent: String = "null") -> String {
        #"{"type":"stream_event","event":{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"input_tokens":100000,"output_tokens":50000,"cache_read_input_tokens":150000,"cache_creation_input_tokens":20000}},"parent_tool_use_id":\#(parent)}"#
    }

    private func fold(_ lines: String...) -> SessionStatusFold {
        var fold = SessionStatusFold(table: SpendFixtures.table())
        fold.feed(lines)
        return fold
    }

    @Test func aDeltaAfterAResultMovesThePercentBeforeTheNextResult() {
        #expect(fold(initLine, result(tokens: 420_000)).contextPercent == 42)
        #expect(fold(initLine, result(tokens: 420_000), delta()).contextPercent == 32)
    }

    @Test func aSubAgentDeltaDoesNotMoveIt() {
        #expect(fold(initLine, result(tokens: 420_000), delta(parent: #""toolu_1""#)).contextPercent == 42)
    }

    @Test func aResultAfterADeltaTakesTheLastIterationRuleAgain() {
        #expect(fold(initLine, result(tokens: 420_000), delta(), result(tokens: 100_000)).contextPercent == 10)
    }

    @Test func aDeltaBeforeAnyResultLeavesThePercentNil() {
        #expect(fold(initLine, delta()).contextPercent == nil)
    }

    @Test func spendMatchesTheHandComputedExpectationForTheSharedFixture() throws {
        var status = SessionStatusFold(table: SpendFixtures.table())
        status.feed(try ConversationFixtures.lines("spend-in-turn"))
        let want = try SpendFixtures.expected("spend-in-turn")
        #expect(status.spend == (try SpendFixtures.fold("spend-in-turn")))
        #expect(abs(status.spend.totalUsd - (want["totalUsd"] as? Double ?? .nan)) < 1e-6)
        #expect(status.spend.tokens == want["tokens"] as? Double)
    }
}
