import AppKit
import Foundation
import Testing
@testable import Helm

/// The meter lines under a node (D-19): formats, which pieces show, where the start time comes from, and the width.
/// `NodeInfoTests` stays unedited and pins every line that existed before.
struct NodeMeterLinesTests {
    static let now = NodeInfoTests.now
    private static let key = "alpha"

    /// A fold of a log with one result carrying usage: `since` is its `model_usage_since_last_result` entry.
    private static func entry(model: String = "claude-sonnet-5-5", context: Int = 120_000, since: String? = nil,
                              started: Date? = nil) -> SessionStatusStore.Entry {
        let since = since ?? #""inputTokens":1000,"outputTokens":2000,"cacheReadInputTokens":9000,"cacheCreationInputTokens":0"#
        var fold = SessionStatusFold(table: SpendFixtures.table())
        fold.feed(#"{"type":"result","result":"Set effort level to high","usage":{"iterations":[{"input_tokens":\#(context),"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}]},"modelUsage":{"\#(model)":{"contextWindow":1000000}},"model_usage_since_last_result":{"\#(model)":{\#(since)}}}"#)
        return SessionStatusStore.Entry(fold: fold, modified: now, started: started)
    }

    /// A worker row created `age` seconds before `now`, in the database's UTC text form.
    private static func row(age: TimeInterval?) -> WorkerRow {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return WorkerRow(agentId: key, status: "running", taskTitle: nil, lastEvent: nil, model: nil, effort: nil,
                         createdAt: age.map { format.string(from: now.addingTimeInterval(-$0)) })
    }

    private static func lines(_ log: [String: SessionStatusStore.Entry], rows: [WorkerRow] = []) -> [String: [String]] {
        NodeInfo.lines(log: log, nodes: NodeInfoTests.nodes, rows: rows, now: now)
    }

    @Test func aNodeWithUsageShowsThreeMeterLines() {
        let result = Self.lines([Self.key: Self.entry()], rows: [Self.row(age: 3900)])[Self.key]
        #expect(result == ["12% · 12k tok · 90% cached", "$0.02 · 1h 05m", "Sonnet 5.5 · High"])
    }

    @Test func tokensAreWrittenWithTheirUnit() {
        let cases: [(Double, String)] = [(999, "999 tok"), (1000, "1k tok"), (12_300, "12.3k tok"), (12_000, "12k tok"),
                                         (999_949, "999.9k tok"), (999_950, "1M tok"), (1_200_000, "1.2M tok"),
                                         (999_900_000, "999.9M tok")]
        for (tokens, text) in cases { #expect(NodeInfo.tokenText(tokens) == text) }
    }

    @Test func elapsedTimeIsWrittenInItsLargestUnits() {
        let cases: [(TimeInterval, String)] = [(45, "45s"), (59, "59s"), (60, "1m"), (870, "14m"), (3600, "1h 00m"),
                                               (3900, "1h 05m"), (360_000, "100h 00m"), (-5, "0s")]
        for (seconds, text) in cases { #expect(NodeInfo.elapsedText(seconds) == text) }
    }

    @Test func aNodeShowsOnlyThePiecesItHas() {
        // A start time and context, no usage: the cost and token pieces stay out.
        var fold = SessionStatusFold()
        fold.feed(#"{"type":"result","result":"ok","usage":{"iterations":[{"input_tokens":420000}]},"modelUsage":{"claude-haiku-5-5":{"contextWindow":1000000}}}"#)
        let log = [Self.key: SessionStatusStore.Entry(fold: fold, modified: Self.now)]
        #expect(Self.lines(log, rows: [Self.row(age: 180)])[Self.key] == ["42%", "3m", "Haiku 5.5"])
        // Usage with no start time: no elapsed piece.
        #expect(Self.lines([Self.key: Self.entry()])[Self.key] == ["12% · 12k tok · 90% cached", "$0.02", "Sonnet 5.5 · High"])
        // Nothing at all, and a row without a start time.
        #expect(Self.lines([:], rows: [Self.row(age: nil)])[Self.key] == ["no data"])
    }

    @Test func theRowsStartTimeBeatsTheLogFilesAndTheOrchestratorUsesTheFile() {
        let started = Self.now.addingTimeInterval(-90)
        let log = [Self.key: Self.entry(started: started), WorkerTree.orchestratorKey: Self.entry(started: started)]
        #expect(Self.lines(log, rows: [Self.row(age: 7200)])[Self.key]?[1] == "$0.02 · 2h 00m")
        #expect(Self.lines(log, rows: [Self.row(age: 7200)])[WorkerTree.orchestratorKey]?[1] == "$0.02 · 1m")
        #expect(Self.lines(log)[Self.key]?[1] == "$0.02 · 1m")
    }

    @Test func aCostThatCannotBeComputedCarriesATilde() {
        let result = Self.lines([Self.key: Self.entry(model: "claude-mystery-9")])[Self.key]
        #expect(result?[1] == "~$0.00")
    }

    @Test func theLongestRealisticLinesFitTheNodeWidth() {
        let since = #""inputTokens":0,"outputTokens":100000000,"cacheReadInputTokens":899900000,"cacheCreationInputTokens":0"#
        let entry = Self.entry(context: 1_000_000, since: since)
        let lines = Self.lines([Self.key: entry], rows: [Self.row(age: 360_000)])[Self.key] ?? []
        #expect(lines.prefix(2) == ["100% · 999.9M tok · 100% cached", "$1089.99 · 100h 00m"])
        let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        for text in lines + ["~$1089.99 · 100h 00m"] {
            let width = NSAttributedString(string: text, attributes: [.font: font]).size().width
            #expect(width <= TreeLayout.nodeSize.width - 10, "\(text)")
        }
    }
}
