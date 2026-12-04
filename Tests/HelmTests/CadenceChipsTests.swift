import XCTest
@testable import Helm

final class CadenceChipsTests: XCTestCase {
    private func row(_ n: String, _ stage: WorkflowStage) -> WorkflowBoard.Row {
        .init(n: n, name: "p", display: .stage(stage))
    }

    private func chips(_ rows: [WorkflowBoard.Row] = [], next: WorkflowGates.Next? = nil, drift: Int = 0,
                       suggest: [CadenceSuggest.Entry] = [], decisions: [String: Int] = [:]) -> [CadenceChip] {
        CadenceChips.make(rows: rows, next: next, drift: drift, suggest: suggest, decisions: decisions,
                          reviewerModel: "sonnet", reviewerEffort: "medium")
    }

    func testVerifyPhaseGivesCoverageAndMinimalism() {
        let result = chips([row("2", .verify), row("3", .planned)])
        XCTAssertEqual(result.map(\.skill), ["/cadence:cad-coverage", "/cadence:cad-minimalism-review"])
        XCTAssertEqual(result.map(\.phase), ["2", "2"])
        XCTAssertNil(result[0].innerRole)
        XCTAssertEqual(result[1].innerRole, "cad-reviewer: sonnet / medium")
    }

    func testSuggestOnlyForSuggestEntries() {
        XCTAssertTrue(chips().isEmpty)
        let result = chips(suggest: [.init(subject: "a", evidence: "e")])
        XCTAssertEqual(result.map(\.skill), ["/cadence:cad-suggest"])
        XCTAssertEqual(result[0].rule, "a: e")
    }

    func testTwoSuggestEntriesGiveOneChipWithUniqueLabels() {
        let result = chips([row("2", .verify)], drift: 1,
                           suggest: [.init(subject: "cad-executor", evidence: "ev1"), .init(subject: "cad-executor", evidence: "ev2")])
        XCTAssertEqual(result.filter { $0.skill == "/cadence:cad-suggest" }.count, 1)
        let rule = result.first { $0.skill == "/cadence:cad-suggest" }?.rule ?? ""
        XCTAssertTrue(rule.contains("ev1") && rule.contains("ev2"))
        XCTAssertEqual(rule, "cad-executor: ev1; cad-executor: ev2")
        XCTAssertEqual(Set(result.map(\.label)).count, result.count)
    }

    func testIdenticalSuggestEntriesGiveTheTextOnce() {
        let entry = CadenceSuggest.Entry(subject: "cad-executor", evidence: "33 checkpoint return(s) - plans may exceed one context")
        let result = chips(suggest: [entry, entry]).filter { $0.skill == "/cadence:cad-suggest" }
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].rule, "cad-executor: 33 checkpoint return(s) - plans may exceed one context")
    }

    func testMapChipFollowsCodeMapSetting() {
        func make(_ codeMap: Bool, agile: Bool = false) -> [CadenceChip] {
            CadenceChips.make(rows: [], next: nil, drift: 0, suggest: [], decisions: [:], reviewerModel: nil,
                              reviewerEffort: nil, agile: agile, codeMap: codeMap)
        }
        XCTAssertEqual(make(true).map(\.skill), ["/cadence:cad-map"])
        XCTAssertEqual(make(true).map(\.label), ["cad-map"])
        XCTAssertTrue(make(false).isEmpty)
        XCTAssertTrue(make(true, agile: true).isEmpty)
        XCTAssertTrue(chips().isEmpty)
    }

    func testDocsVerifyAndSpikeChipsFollowTheirFlags() {
        func make(docs: Bool, spike: Bool) -> [CadenceChip] {
            CadenceChips.make(rows: [], next: nil, drift: 0, suggest: [], decisions: [:], reviewerModel: nil,
                              reviewerEffort: nil, docsVerify: docs, spike: spike)
        }
        XCTAssertEqual(make(docs: true, spike: true).map(\.label), ["cad-docs-verify", "cad-spike"])
        XCTAssertEqual(make(docs: true, spike: false).map(\.label), ["cad-docs-verify"])
        XCTAssertEqual(make(docs: false, spike: true).map(\.label), ["cad-spike"])
        XCTAssertNil(make(docs: false, spike: true)[0].argument)
        XCTAssertTrue(make(docs: false, spike: false).isEmpty)
    }

    func testSpikeChipLeavesTheMenuForItsOwnField() {
        let spike = CadenceChip(skill: "/cadence:cad-spike", phase: nil, rule: "r")
        let docs = CadenceChip(skill: "/cadence:cad-docs-verify", phase: nil, rule: "r")
        XCTAssertEqual(WorkflowBoardRows.splitChips([spike, docs], rows: []).menu.map(\.label), ["cad-docs-verify"])
    }

    func testSeldonChipShowsOnEveryBoardAndHandoffFollowsFolders() {
        func make(agile: Bool, folders: [String]) -> [CadenceChip] {
            CadenceChips.make(rows: [], next: nil, drift: 0, suggest: [], decisions: [:], reviewerModel: nil,
                              reviewerEffort: nil, agile: agile, seldon: true, seldonFolders: folders)
        }
        for agile in [false, true] {
            XCTAssertEqual(make(agile: agile, folders: []).map(\.label), ["seldon"])
            XCTAssertNil(make(agile: agile, folders: [])[0].argument)
        }
        let old = make(agile: false, folders: [".planning/seldon", ".planning/seldon/a"])
        XCTAssertEqual(old.dropFirst().map(\.skill), ["/cadence:cad-phase", "/cadence:cad-phase"])
        XCTAssertEqual(old.dropFirst().compactMap(\.argument), ["add --brief .planning/seldon", "add --brief .planning/seldon/a"])
        let agileChips = make(agile: true, folders: [".planning/seldon/a"])
        XCTAssertEqual(agileChips.dropFirst().map(\.skill), ["/cadence:cad-agile"])
        XCTAssertEqual(agileChips.dropFirst().compactMap(\.argument), ["--brief .planning/seldon/a"])
    }

    func testSeldonChipsLeaveTheMenu() {
        let seldon = CadenceChip(skill: "/seldon:seldon", phase: nil, rule: "r")
        let hand = CadenceChip(skill: "/cadence:cad-phase", phase: nil, argument: "add --brief .planning/seldon", rule: "r")
        let docs = CadenceChip(skill: "/cadence:cad-docs-verify", phase: nil, rule: "r")
        XCTAssertEqual(WorkflowBoardRows.splitChips([seldon, hand, docs], rows: []).menu.map(\.label), ["cad-docs-verify"])
    }

    func testSeldonFoldersNeedEpicsMd() throws {
        let root = NSTemporaryDirectory() + "seldon-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        func touch(_ path: String) throws {
            try FileManager.default.createDirectory(atPath: (root + "/" + path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: root + "/" + path, contents: Data())
        }
        XCTAssertEqual(CadenceChips.seldonFolders(project: root), [])
        try touch(".planning/seldon/prd.md")
        try touch(".planning/seldon/b/epics.md")
        try touch(".planning/seldon/a/epics.md")
        try touch(".planning/seldon/c/prd.md")
        try touch(".planning/seldon/Bad Name/epics.md")
        XCTAssertEqual(CadenceChips.seldonFolders(project: root), [".planning/seldon/a", ".planning/seldon/b"])
        try touch(".planning/seldon/epics.md")
        XCTAssertEqual(CadenceChips.seldonFolders(project: root), [".planning/seldon", ".planning/seldon/a", ".planning/seldon/b"])
    }

    func testHealthNeedsDrift() {
        XCTAssertTrue(chips(drift: 0).isEmpty)
        XCTAssertEqual(chips(drift: 1).map(\.skill), ["/cadence:cad-health"])
    }

    func testAuditFollowsMilestoneAsNextStage() {
        XCTAssertEqual(chips(next: .init(stage: .milestone, phase: "3", reason: nil)).map(\.skill), ["/cadence:cad-audit"])
        XCTAssertTrue(chips(next: .init(stage: .verify, phase: "3", reason: nil)).isEmpty)
        XCTAssertTrue(chips(next: .init(stage: .milestone, phase: "3", reason: nil))[0].rule.hasPrefix("board rule"))
    }

    func testEveryPhaseCompleteGivesAuditAndClosedMilestoneGivesNone() {
        let done = [CadenceStatus.Phase(n: "1", name: "a", status: "complete")]
        let open = CadenceStatus(current: nil, total: 1, cycle: nil, phases: done, cursorNext: nil)
        let closed = CadenceStatus(current: nil, total: 1, cycle: "none", phases: done, cursorNext: nil)
        let openNext = WorkflowGates.nextStage(status: open, hasContext: true, skipDiscuss: false)
        let closedNext = WorkflowGates.nextStage(status: closed, hasContext: true, skipDiscuss: false)
        XCTAssertEqual(chips(next: openNext).map(\.skill), ["/cadence:cad-audit"])
        XCTAssertNil(closedNext.stage)
        XCTAssertTrue(chips(next: closedNext).isEmpty)
    }

    func testDecisionReviewForPlannedPhaseWithDecisionsAndItStaysOnRepeat() {
        let rows = [row("1.1", .planned)]
        let first = chips(rows, decisions: ["1.1": 2])
        XCTAssertEqual(first.map(\.skill), ["/cadence:cad-decision-review"])
        XCTAssertEqual(first[0].phase, "1.1")
        XCTAssertEqual(first[0].argument, ".planning/phases/1.1/CONTEXT.md")
        XCTAssertEqual(first[0].label, "cad-decision-review-p1-1")
        XCTAssertEqual(chips(rows, decisions: ["1.1": 2]), first)
        XCTAssertTrue(chips(rows, decisions: ["1.1": 0]).isEmpty)
        XCTAssertTrue(chips([row("1.1", .executing)], decisions: ["1.1": 2]).isEmpty)
    }

    func testAgileHidesCoverageSuggestHealthAndAuditOnly() {
        let milestone = WorkflowGates.nextStage(
            status: CadenceStatus(current: nil, total: 1, cycle: nil, phases: [], cursorNext: nil),
            hasContext: true, skipDiscuss: false)
        let inputs: ([WorkflowBoard.Row], [CadenceSuggest.Entry]) = ([row("2", .verify), row("3", .planned)], [.init(subject: "a", evidence: "e")])
        func make(agile: Bool) -> [CadenceChip] {
            CadenceChips.make(rows: inputs.0, next: milestone, drift: 1, suggest: inputs.1, decisions: ["3": 1],
                              reviewerModel: "sonnet", reviewerEffort: "medium", agile: agile)
        }
        XCTAssertEqual(make(agile: true).map(\.skill), ["/cadence:cad-minimalism-review", "/cadence:cad-decision-review"])
        let old = make(agile: false).map(\.skill)
        XCTAssertEqual(old, chips(inputs.0, next: milestone, drift: 1, suggest: inputs.1, decisions: ["3": 1]).map(\.skill))
        for skill in ["cad-coverage", "cad-suggest", "cad-health"] { XCTAssertTrue(old.contains("/cadence:" + skill)) }
    }

    func testDurableCountOnlyUnderItsHeading() {
        let text = "## Decisions\n- D-09 (x): a\n## Durable decisions\n- D-01 (a): b\n- D-02 (c): d\n  - D-03 (n)\nprose\n## Other\n- D-04 (z)\n"
        XCTAssertEqual(CadenceChips.durableDecisionCount(in: text), 2)
        XCTAssertEqual(CadenceChips.durableDecisionCount(in: "## Decisions\n- D-09 (x)\n"), 0)
    }
}
