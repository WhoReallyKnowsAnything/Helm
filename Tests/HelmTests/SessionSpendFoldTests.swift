import Foundation
import Testing
@testable import Helm

/// The spend fixtures and their hand-computed expectations are shared with the node tests (`test/session-spend.test.js`).
enum SpendFixtures {
    static let names = ["spend-sonnet-turns", "spend-session-change", "spend-in-turn", "spend-ergo", "spend-haiku-long", "spend-haiku-margin", "spend-missing-since"]
    static let helmCostNames = ["spend-helm-cost", "spend-helm-cost-unpriced"]

    static var tablePath: String { directory.appendingPathComponent("spend-test-table.json").path }
    private static var directory: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures") }

    static func table() -> PriceTable { PriceTable(path: tablePath) }

    /// The expectations for one fixture: `spend-expected.json` keyed by file name.
    static func expected(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: directory.appendingPathComponent("spend-expected.json"))
        let all = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(all["\(name).jsonl"] as? [String: Any])
    }

    static func fold(_ name: String) throws -> SessionSpendFold {
        var fold = SessionSpendFold(table: table())
        fold.feed(try ConversationFixtures.lines(name))
        return fold
    }
}

@Suite struct SessionSpendFoldTests {
    @Test(arguments: SpendFixtures.names)
    func matchesTheHandComputedExpectation(name: String) throws { try expectHandComputed(name) }

    /// The `helm_cost` fixtures (D-15): a priced pair of cost lines after a result, and one for a model the table lacks.
    @Test(arguments: SpendFixtures.helmCostNames)
    func helmCostLinesMatchTheHandComputedExpectation(name: String) throws { try expectHandComputed(name) }

    @Test func feedingHelmCostLinesOneAtATimeEqualsFeedingAllAtOnce() throws {
        let lines = try ConversationFixtures.lines("spend-helm-cost")
        var one = SessionSpendFold(table: SpendFixtures.table())
        for line in lines { one.feed(line) }
        var all = SessionSpendFold(table: SpendFixtures.table())
        all.feed(lines)
        #expect(one == all)
        #expect(one != SessionSpendFold(table: SpendFixtures.table()))
    }

    @Test func aCostLineFromAnotherSourceChangesNothing() {
        var fold = SessionSpendFold(table: SpendFixtures.table())
        let usage = #""model":"claude-haiku-5-5","usage":{"inputTokens":20000,"outputTokens":2000}}"#
        fold.feed([#"{"type":"helm_cost",\#(usage)"#, #"{"type":"helm_cost","source":"other",\#(usage)"#])
        #expect(fold == SessionSpendFold(table: SpendFixtures.table()))
    }

    private func expectHandComputed(_ name: String) throws {
        let fold = try SpendFixtures.fold(name)
        let want = try SpendFixtures.expected(name)
        func close(_ got: Double?, _ key: String) {
            if want[key] is NSNull { #expect(got == nil, "\(name) \(key)") }
            else { #expect(abs((got ?? .nan) - (want[key] as? Double ?? .infinity)) < 1e-6, "\(name) \(key): \(String(describing: got))") }
        }
        close(fold.resultsUsd, "resultsUsd")
        close(fold.inTurnUsd, "inTurnUsd")
        close(fold.totalUsd, "totalUsd")
        close(fold.tokens, "tokens")
        close(fold.cachedShare, "cachedShare")
        close(fold.lastPromptTokens, "lastPromptTokens")
        close(fold.marginUsd, "marginUsd")
        #expect(fold.results == want["results"] as? Int, "\(name) results")
        #expect(fold.sinceMissing == want["sinceMissing"] as? Int, "\(name) sinceMissing")
        #expect(fold.unpricedModels == want["unpricedModels"] as? [String], "\(name) unpricedModels")
        #expect(fold.computable == want["computable"] as? Bool, "\(name) computable")
        #expect(fold.model == want["model"] as? String, "\(name) model")
    }

    @Test func feedingOneLineAtATimeEqualsFeedingAllAtOnce() throws {
        let lines = try ConversationFixtures.lines("spend-in-turn")
        var one = SessionSpendFold(table: SpendFixtures.table())
        for line in lines { one.feed(line) }
        var all = SessionSpendFold(table: SpendFixtures.table())
        all.feed(lines)
        #expect(one == all)
        #expect(one != SessionSpendFold(table: SpendFixtures.table()))
    }

    @Test func aResultReplacesTheInTurnEstimate() throws {
        let lines = try ConversationFixtures.lines("spend-in-turn")
        var fold = SessionSpendFold(table: SpendFixtures.table())
        fold.feed(Array(lines[0..<3])) // init, message_start, the first turn's delta
        #expect(fold.resultsUsd == 0)
        #expect(fold.inTurnUsd > 0)
        fold.feed(lines[3]) // its result: 40*2 + 100*10 + 800*2.50 = 3080 per million, replacing the estimate
        #expect(abs(fold.resultsUsd - 0.00308) < 1e-9)
        #expect(fold.inTurnUsd == 0)
    }

    @Test func twoModelsInOneLogArePricedEachAtTheirOwnRates() throws {
        let lines = try ConversationFixtures.lines("spend-in-turn")
        var fold = SessionSpendFold(table: SpendFixtures.table())
        fold.feed(Array(lines[0..<6])) // through the delta after message_start "claude-sonnet-5-5[1m]"
        #expect(fold.model == "claude-sonnet-5-5")
        #expect(abs(fold.inTurnUsd - 0.00631) < 1e-9)
        fold.feed(Array(lines[6...])) // message_start haiku, then its delta: + 91 per million
        #expect(fold.model == "claude-haiku-5-5")
        #expect(abs(fold.inTurnUsd - 0.006401) < 1e-9)
    }

    @Test func unreadableLinesChangeNothing() throws {
        var fold = SessionSpendFold(table: SpendFixtures.table())
        fold.feed(["", "not json \"type\":\"result\"", "{\"type\":\"assistant\",\"nested\":{\"type\":\"result\"}}"])
        #expect(fold == SessionSpendFold(table: SpendFixtures.table()))
    }
}
