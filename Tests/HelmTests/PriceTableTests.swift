import Foundation
import Testing
@testable import Helm

@Suite struct PriceTableTests {
    private func table(_ json: String) throws -> PriceTable {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("price-\(UUID().uuidString).json")
        try json.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        return PriceTable(path: file.path)
    }

    @Test func realFileGivesTheSonnetAnchor() throws {
        let t = PriceTable(path: OrchestratorPaths.priceTablePath)
        let r = try #require(t.entry(for: "claude-sonnet-5-5")).rates
        // The real result Task 2's table was fitted against: 29440 in, 8439 out, 1645969 read, 234442 w5m, 85633 w1h.
        let usd = (29440 * r.input + 8439 * r.output + 1645969 * r.cacheRead + 234442 * r.cacheWrite5m + 85633 * r.cacheWrite1h) / 1e6
        #expect(abs(usd - 1.2365039) < 1e-6)
        #expect(try #require(t.entry(for: "claude-sonnet-5-5")).useResultCost)
    }

    /// Official rates from https://platform.claude.com/docs/en/about-claude/pricing (read 2026-12-21). No long-prompt tier.
    @Test(arguments: [
        ("claude-opus-5-6", 4.0, 20.0, 0.20, 5.0, 8.0),
        ("claude-sonnet-5-6", 2.0, 10.0, 0.10, 2.50, 4.0),
    ])
    func fiveSixModelsArePricedAtTheOfficialRates(id: String, input: Double, output: Double, read: Double, w5m: Double, w1h: Double) throws {
        let t = PriceTable(path: OrchestratorPaths.priceTablePath)
        let entry = try #require(t.entry(for: id))
        #expect(entry.rates.input == input && entry.rates.output == output && entry.rates.cacheRead == read)
        #expect(entry.rates.cacheWrite5m == w5m && entry.rates.cacheWrite1h == w1h)
        #expect(entry.useResultCost)
        #expect(entry.longPrompt == nil)
        #expect(t.entry(for: id + "[1m]") == entry)
    }

    @Test func ergoIsPricedAndNotTrustedForResultCost() throws {
        let ergo = try #require(PriceTable(path: OrchestratorPaths.priceTablePath).entry(for: "global.amazon.ergo-1.0"))
        #expect(!ergo.useResultCost)
        #expect(ergo.rates.input > 0 && ergo.rates.output > 0)
    }

    @Test func haikuLongPromptTierIsRead() throws {
        let haiku = try #require(PriceTable(path: OrchestratorPaths.priceTablePath).entry(for: "claude-haiku-5-5"))
        let long = try #require(haiku.longPrompt)
        #expect(long.overTokens == 100_000)
        #expect(long.rates.input > haiku.rates.input)
    }

    @Test func trailingBracketSuffixIsDroppedAndOtherDifferencesMiss() {
        let t = PriceTable(path: OrchestratorPaths.priceTablePath)
        #expect(t.entry(for: "claude-sonnet-5-5[1m]") == t.entry(for: "claude-sonnet-5-5"))
        #expect(t.entry(for: "claude-sonnet-5-5[1m]") != nil)
        #expect(t.entry(for: "claude-sonnet-5-5x") == nil)
        #expect(t.entry(for: "mystery-model-1") == nil)
        #expect(t.entry(for: nil) == nil)
        #expect(PriceTable.modelId("a[b]c]") == "a[b]c]")
    }

    @Test func missingOrBrokenFileGivesAnEmptyTable() throws {
        #expect(PriceTable(path: "/nonexistent/price-table.json").models.isEmpty)
        #expect(try table("{ not json").models.isEmpty)
        #expect(try table("{\"models\": 3}").models.isEmpty)
    }

    @Test func oneBadEntryIsDroppedAlone() throws {
        let t = try table("""
        {"models": {
          "good": {"input": 1, "output": 2, "cacheRead": 0.1, "cacheWrite5m": 1.25, "cacheWrite1h": 2, "useResultCost": true},
          "no-rate": {"input": 1, "output": 2, "cacheRead": 0.1, "cacheWrite5m": 1.25, "useResultCost": true},
          "negative": {"input": -1, "output": 2, "cacheRead": 0.1, "cacheWrite5m": 1.25, "cacheWrite1h": 2, "useResultCost": true}
        }}
        """)
        #expect(t.models.keys.sorted() == ["good"])
    }
}
