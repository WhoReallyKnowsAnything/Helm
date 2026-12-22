import Foundation
import Testing
@testable import Helm

/// The fold turns the report tool's `tool_use` events into reports (AC1, D-13, D-16) and the tool contract stays one
/// contract across Swift, the launch flags, the prompt and the node script (D-12).
struct ProblemReportFoldTests {
    private func folded(_ lines: [String]) -> SessionStatusFold {
        var fold = SessionStatusFold()
        fold.feed(lines)
        return fold
    }

    /// One complete `assistant` line carrying one report call with the given input.
    private func line(id: String = "toolu_x", input: [String: Any], parent: String? = nil) throws -> String {
        let block: [String: Any] = ["type": "tool_use", "id": id, "name": ProblemReport.toolName, "input": input]
        let object: [String: Any] = ["type": "assistant", "parent_tool_use_id": parent ?? NSNull(),
                                     "message": ["role": "assistant", "content": [block]]]
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    @Test func foldsOnlyWellFormedReportsOnceInOrder() throws {
        let fold = folded(try ConversationFixtures.lines("report-problem"))
        #expect(fold.reports.map(\.id) == ["toolu_rep_1", "toolu_rep_2", "toolu_rep_6", "toolu_rep_7"])
        #expect(fold.reports[0].kind == .missingFile)
        #expect(fold.reports[0].detail == "config.yml is not in the repo")
        #expect(fold.reports[0].path == "/work/app/config.yml")
        #expect(fold.reports[1].kind == .badCredential)
        #expect(fold.reports[1].path == nil)
        #expect(fold.reports[3].kind == .missingFile)
    }

    @Test func workerTextIsShownEscaped() throws {
        let report = try #require(folded(try ConversationFixtures.lines("report-problem")).reports.first { $0.id == "toolu_rep_6" })
        #expect(report.detail == "first\\nsecond \\u{202E}evil")
        #expect(report.path == "/work/a\\tb")
        for scalar in (report.detail + (report.path ?? "")).unicodeScalars {
            #expect(![.control, .format].contains(scalar.properties.generalCategory), "raw scalar \(scalar.value) left")
        }
    }

    @Test func feedingTheLogAgainAddsNothing() throws {
        let lines = try ConversationFixtures.lines("report-problem")
        var fold = folded(lines)
        let before = fold
        fold.feed(lines)
        #expect(fold == before)
        #expect(fold.reports.count == 4)
    }

    @Test func twoFoldsFedTheSameLinesAreEqual() throws {
        let lines = try ConversationFixtures.lines("report-problem")
        #expect(folded(lines) == folded(lines))
    }

    @Test func detailAndPathAreCutToFiveHundredScalars() throws {
        let long = String(repeating: "x", count: 600)
        let report = try #require(folded([try line(input: ["kind": "missing file", "detail": long, "path": long])]).reports.first)
        #expect(report.detail.unicodeScalars.count == 500)
        #expect(report.path?.unicodeScalars.count == 500)
    }

    @Test func aNumericPathIsDropped() throws {
        let report = try #require(folded([try line(input: ["kind": "missing file", "detail": "d", "path": 5])]).reports.first)
        #expect(report.path == nil)
    }

    @Test func kindMatchingIsCaseSensitive() throws {
        #expect(folded([try line(input: ["kind": "Missing File", "detail": "d"])]).reports.isEmpty)
        #expect(folded([try line(input: ["kind": "missing file", "detail": "d"])]).reports.count == 1)
    }

    @Test func visibleDropsDismissedKeepsOrderAndKnowsNoUnknownNode() throws {
        let fold = folded(try ConversationFixtures.lines("report-problem"))
        let log = ["alpha": SessionStatusStore.Entry(fold: fold, modified: Date(timeIntervalSince1970: 0))]
        #expect(ProblemReport.visible(in: log, node: "alpha", dismissed: []).map(\.id)
            == ["toolu_rep_1", "toolu_rep_2", "toolu_rep_6", "toolu_rep_7"])
        #expect(ProblemReport.visible(in: log, node: "alpha", dismissed: ["toolu_rep_2"]).map(\.id)
            == ["toolu_rep_1", "toolu_rep_6", "toolu_rep_7"])
        #expect(ProblemReport.visible(in: log, node: "beta", dismissed: []).isEmpty)
    }

    private func text(_ relative: String) throws -> String {
        try String(contentsOfFile: ApprovePathScan.root + "/" + relative, encoding: .utf8)
    }

    @Test func toolNameAndKindsAgreeAcrossSwiftAndTheLaunchSide() throws {
        #expect(ProblemReport.Kind.allCases.count == 3)
        for file in ["orchestration/lib/dispatch-task.sh", "orchestration/prompts/worker-dependency-awareness.md"] {
            #expect(try text(file).contains(ProblemReport.toolName), "\(file) lacks \(ProblemReport.toolName): fix the side that drifted")
        }
        let script = "orchestration/lib/report-problem-mcp.js"
        let node = try text(script)
        for word in ["helm-report", "report_problem"] + ProblemReport.Kind.allCases.map(\.rawValue) {
            #expect(node.contains(word), "\(script) lacks \(word): fix the side that drifted")
        }
    }

    @Test func onlyTheFoldParsesRawLines() throws {
        for file in ["ProblemReport.swift", "CardQueue.swift", "WorkerTreeView.swift"] {
            #expect(!(try text("Sources/Helm/" + file)).contains("JSONSerialization"), "\(file) parses a raw line")
        }
    }
}
