import Foundation
import Testing
@testable import Helm

/// With Cadence, Ergo and the sleep agent all missing, the core (meter lines, problem cards) still works, and no
/// core file refers to the integration check (AC6, NFR-04, D-06).
struct CoreWithoutIntegrationsTests {
    @Test func everyIntegrationMissingHidesWorkflowAndKeepsTheMeterAndReportCards() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("core-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: empty, withIntermediateDirectories: true)
        let status = OptionalIntegrations.check(
            pluginsFile: empty + "/none.json", nodeSearchPath: empty,
            ergoScript: empty + "/ergo.sh", launchAgentsFolder: empty)
        for flag in [status.cadence, status.ergo, status.sleepAgent] {
            #expect(!flag.present)
            #expect(!(flag.reason ?? "").isEmpty)
        }
        #expect(!status.showsWorkflow)
        let base = NavigationState.none.selecting("base")
        #expect(!base.showsWorkflowButton(hasFolder: true, cadencePresent: status.showsWorkflow))

        // The meter lines, as NodeMeterLinesTests builds them for its spend case (a row with no start time).
        let model = "claude-sonnet-5-5"
        let since = #""inputTokens":1000,"outputTokens":2000,"cacheReadInputTokens":9000,"cacheCreationInputTokens":0"#
        var fold = SessionStatusFold(table: SpendFixtures.table())
        fold.feed(#"{"type":"result","result":"Set effort level to high","usage":{"iterations":[{"input_tokens":120000,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}]},"modelUsage":{"\#(model)":{"contextWindow":1000000}},"model_usage_since_last_result":{"\#(model)":{\#(since)}}}"#)
        let now = NodeInfoTests.now
        let log = ["alpha": SessionStatusStore.Entry(fold: fold, modified: now, started: nil)]
        let lines = NodeInfo.lines(log: log, nodes: NodeInfoTests.nodes, rows: [], now: now)["alpha"]
        #expect(lines == ["12% · 12k tok · 90% cached", "$0.02", "Sonnet 5.5 · High"])

        // The problem reports of the Plan 2 fixture still reach a node.
        var reports = SessionStatusFold()
        reports.feed(try ConversationFixtures.lines("report-problem"))
        let reportLog = ["alpha": SessionStatusStore.Entry(fold: reports, modified: now)]
        #expect(ProblemReport.visible(in: reportLog, node: "alpha", dismissed: []).map(\.id)
            == ["toolu_rep_1", "toolu_rep_2", "toolu_rep_6", "toolu_rep_7"])
    }

    @Test func noCoreFileRefersToTheIntegrationCheck() throws {
        let core = ["NodeInfo", "SessionStatusFold", "SessionStatusStore", "ProblemReport", "ReportCards", "CardQueue",
                    "WorkerTreeView", "HoldStore", "HoldCards",
                    "SessionSpendFold", "PriceTable", "CapSetter", "ProjectCapControl"]
        let banned = ["OptionalIntegrations", "IntegrationStore", "CadenceLocator", "ErgoProxyLauncher", "LaunchAgents"]
        for name in core {
            let text = try String(contentsOfFile: ApprovePathScan.sources + "/\(name).swift", encoding: .utf8)
            for word in banned { #expect(!text.contains(word), "\(name).swift refers to \(word): core must not depend on an optional integration") }
        }
    }
}
