import XCTest
@testable import Helm

final class WorkflowDispatchTests: XCTestCase {
    private let opus = StageRouting.Entry(model: "opus", effort: "high")
    private let none = StageRouting.Entry(model: nil, effort: nil)

    private func line(_ stage: WorkflowGates.Stage = .execute, _ phase: String = "1", _ entry: StageRouting.Entry? = nil,
                      reason: String? = nil) -> Result<String, WorkflowDispatch.Refusal> {
        WorkflowDispatch.line(stage: stage, phase: phase, routing: entry ?? none, reason: reason)
    }

    func testContextLine() throws {
        XCTAssertEqual(try line(.context, "1", opus).get(),
                       "Cadence stage: skill=/cadence:cad-context phase=1 model=opus effort=high")
    }

    func testLandLineHasNoReasonAndNoArg() throws {
        let entry = StageRouting.Entry(model: "sonnet", effort: "high")
        let text = try WorkflowDispatch.line(skill: "/cadence:cad-land", phase: "3", routing: entry).get()
        XCTAssertEqual(text, "Cadence stage: skill=/cadence:cad-land phase=3 model=sonnet effort=high")
        XCTAssertFalse(text.contains(" reason:") || text.contains("arg="))
        XCTAssertEqual(WorkflowDispatch.label(skill: "/cadence:cad-land", phase: "3"), "cad-land-p3")
    }

    func testUnsetRoutingIsNone() throws {
        XCTAssertEqual(try line().get(), "Cadence stage: skill=/cadence:cad-execute phase=1 model=none effort=none")
    }

    func testLabels() {
        XCTAssertEqual(WorkflowDispatch.label(stage: .execute, phase: "1.1"), "cad-execute-p1-1")
        XCTAssertEqual(WorkflowDispatch.label(stage: .execute, phase: "3"), "cad-execute-p3")
    }

    func testNoPhaseNoArgumentLine() throws {
        let sonnet = StageRouting.Entry(model: "sonnet", effort: nil)
        XCTAssertEqual(try WorkflowDispatch.line(skill: "/cadence:cad-audit", phase: nil, routing: sonnet).get(),
                       "Cadence stage: skill=/cadence:cad-audit model=sonnet effort=none")
        XCTAssertEqual(WorkflowDispatch.label(skill: "/cadence:cad-audit", phase: nil), "cad-audit")
        XCTAssertEqual(WorkflowDispatch.label(skill: "/cadence:cad-coverage", phase: "3"), "cad-coverage-p3")
    }

    func testArgumentSitsBetweenPhaseAndModelAndReasonComesLast() throws {
        let sonnet = StageRouting.Entry(model: "sonnet", effort: nil)
        let path = ".planning/phases/1.1/CONTEXT.md"
        let text = try WorkflowDispatch.line(skill: "/cadence:cad-decision-review", phase: "1.1", argument: path,
                                             routing: sonnet, reason: "why").get()
        XCTAssertEqual(text, "Cadence stage: skill=/cadence:cad-decision-review phase=1.1 arg=\(path) model=sonnet effort=none reason: why")
        XCTAssertEqual(WorkflowDispatch.label(skill: "/cadence:cad-decision-review", phase: "1.1"), "cad-decision-review-p1-1")
    }

    private func chip(_ skill: String, _ phase: String? = nil, _ arg: String? = nil) -> Result<String, WorkflowDispatch.Refusal> {
        WorkflowDispatch.chipLine(skill: skill, phase: phase, argument: arg, routing: .init(model: "sonnet", effort: nil))
    }

    func testConfigLineKeepsTableOrder() throws {
        XCTAssertEqual(try chip("/cadence:cad-config", nil, "planning.code_map=true workflow.plan_check=true").get(),
                       "Cadence stage: skill=/cadence:cad-config arg=workflow.plan_check=true planning.code_map=true model=sonnet effort=none")
        XCTAssertEqual(WorkflowDispatch.label(skill: "/cadence:cad-config", phase: nil), "cad-config")
    }

    private func pair(_ action: String, _ proposed: String) -> Result<String, WorkflowDispatch.Refusal> {
        WorkflowDispatch.suggestionConfigLine(action: action, proposed: proposed, routing: .init(model: "sonnet", effort: nil))
    }

    func testSuggestionPairBuildsTheConfigLineOutsideTheFixedSeven() throws {
        XCTAssertEqual(try pair("workflow.max_plan_tasks", "7").get(),
                       "Cadence stage: skill=/cadence:cad-config arg=workflow.max_plan_tasks=7 model=sonnet effort=none")
    }

    func testSuggestionPairRefusesBadKeysAndValues() {
        let bad = [("--global", "true"), ("workflow.max_plan_tasks", ""), ("workflow.max_plan_tasks", "7 8"),
                   ("workflow max", "7"), ("--workflow.x", "7"), ("", "7"), ("workflow.x", "--global"), ("workflow.x", "a\nb")]
        for (key, value) in bad {
            guard case .failure(.badChip) = pair(key, value) else { return XCTFail("accepted: \(key)=\(value)") }
        }
    }

    func testConfigRefusesAnythingOffTheTable() {
        let bad = ["--global", "workflow.plan_check=true --global", "workflow.foo=true", "workflow.verifier=false",
                   "workflow.verifier=maybe", "workflow.plan_check=true workflow.verifier=false", "",
                   "workflow.plan_check=true  planning.code_map=true"]
        for arg in bad {
            guard case .failure(.badChip) = chip("/cadence:cad-config", nil, arg) else { return XCTFail("accepted: \(arg)") }
        }
        guard case .failure = chip("/cadence:cad-config") else { return XCTFail("no argument accepted") }
    }

    func testDecisionReviewArgumentIsFixedList() throws {
        XCTAssertNotNil(try? chip("/cadence:cad-decision-review", "2", ".planning/PROJECT.md").get())
        XCTAssertNotNil(try? chip("/cadence:cad-decision-review", "2", ".planning/phases/2/CONTEXT.md").get())
        for (phase, arg) in [("2", "../x.md"), ("1.1x", ".planning/phases/1.1x/CONTEXT.md"), ("2", ".planning/STATE.md"),
                             ("2", ".planning/phases/3/CONTEXT.md")] {
            guard case .failure = chip("/cadence:cad-decision-review", phase, arg) else { return XCTFail(arg) }
        }
    }

    func testMapChipIsBareWithLabelAndSentLine() throws {
        XCTAssertEqual(try chip("/cadence:cad-map").get(), "Cadence stage: skill=/cadence:cad-map model=sonnet effort=none")
        XCTAssertEqual(WorkflowDispatch.label(skill: "/cadence:cad-map", phase: nil), "cad-map")
        for (phase, arg) in [("2", nil), (nil, "x")] as [(String?, String?)] {
            guard case .failure(.badChip) = chip("/cadence:cad-map", phase, arg) else { return XCTFail("accepted \(String(describing: phase)) \(String(describing: arg))") }
        }
    }

    func testDocsVerifyChipIsBareWithLabelAndSentLine() throws {
        XCTAssertEqual(try chip("/cadence:cad-docs-verify").get(),
                       "Cadence stage: skill=/cadence:cad-docs-verify model=sonnet effort=none")
        XCTAssertEqual(WorkflowDispatch.label(skill: "/cadence:cad-docs-verify", phase: nil), "cad-docs-verify")
        for (phase, arg) in [("2", nil), (nil, "x")] as [(String?, String?)] {
            guard case .failure(.badChip) = chip("/cadence:cad-docs-verify", phase, arg) else { return XCTFail("accepted \(String(describing: phase)) \(String(describing: arg))") }
        }
    }

    func testSpikeChipTakesOneQuestionAndNoPhase() throws {
        XCTAssertEqual(try chip("/cadence:cad-spike", nil, "Can SwiftUI host a PTY view?").get(),
                       "Cadence stage: skill=/cadence:cad-spike arg=Can SwiftUI host a PTY view? model=sonnet effort=none")
        XCTAssertEqual(WorkflowDispatch.label(skill: "/cadence:cad-spike", phase: nil), "cad-spike")
        guard case .failure(.badChip) = chip("/cadence:cad-spike") else { return XCTFail("no question accepted") }
        guard case .failure(.badChip) = chip("/cadence:cad-spike", "2", "q") else { return XCTFail("phase accepted") }
    }

    func testSpikeQuestionRefusals() throws {
        let bad = ["", "line one\nline two", "tab\there", "--global", "does --force work", "ok --", String(repeating: "q", count: 301)]
        for arg in bad {
            guard case .failure = chip("/cadence:cad-spike", nil, arg) else { return XCTFail("accepted: \(arg)") }
        }
        XCTAssertNotNil(try? chip("/cadence:cad-spike", nil, String(repeating: "q", count: 300)).get())
        XCTAssertNotNil(try? chip("/cadence:cad-spike", nil, "a-b -c x--y").get())
    }

    func testChipShapesAndUnlistedSkills() throws {
        XCTAssertEqual(try chip("/cadence:cad-coverage", "3").get(),
                       "Cadence stage: skill=/cadence:cad-coverage phase=3 model=sonnet effort=none")
        XCTAssertEqual(chip("/cadence:cad-coverage", "1."), .failure(.badPhase("1.")))
        for skill in ["/cadence:cad-map", "/cadence:cad-capture", "/cadence:cad-context"] {
            guard case .failure(.badChip) = chip(skill, "1") else { return XCTFail(skill) }
        }
        guard case .failure(.badChip) = chip("/cadence:cad-audit", "1") else { return XCTFail("audit took a phase") }
    }

    func testBadArgumentIsRefusedNotCleaned() {
        for arg in ["a\nb", ""] {
            XCTAssertEqual(WorkflowDispatch.line(skill: "/cadence:cad-x", phase: nil, argument: arg, routing: none),
                           .failure(.badArgument(arg)))
        }
    }

    func testBadPhasesAreRefused() {
        for phase in ["1.1x", "1.", "", "1 2", "1\n", "x"] {
            XCTAssertEqual(line(.execute, phase), .failure(.badPhase(phase)), phase)
        }
    }

    func testReasonIsFlattenedToOneLine() throws {
        let text = try line(.plan, "1", reason: "a\n$(touch /tmp/ac5)").get()
        XCTAssertFalse(text.contains("\n"))
        XCTAssertTrue(text.hasSuffix(" reason: a $(touch /tmp/ac5)"))
    }

    func testReasonCannotChangeFixedFields() throws {
        let text = try line(.plan, "1", reason: "phase=2 skill=/cadence:cad-milestone").get()
        XCTAssertTrue(text.hasPrefix("Cadence stage: skill=/cadence:cad-plan phase=1 model=none effort=none reason: "))
        XCTAssertTrue(text.hasSuffix(" reason: phase=2 skill=/cadence:cad-milestone"))
    }

    func testLongReasonPassesWhole() throws {
        let reason = String(repeating: "r", count: 1500)
        XCTAssertTrue(try line(.plan, "1", reason: reason).get().hasSuffix(reason))
    }

    func testOverLimitLineIsRefusedNotCut() {
        let head = try! line(.plan, "1", reason: "x").get().unicodeScalars.count - 1
        XCTAssertNotNil(try? line(.plan, "1", reason: String(repeating: "r", count: 2000 - head)).get())
        guard case .failure(.tooLong(let count)) = line(.plan, "1", reason: String(repeating: "r", count: 2001 - head)) else {
            return XCTFail("expected a refusal")
        }
        XCTAssertEqual(count, 2001)
    }

    func testEmptyReasonAndOpusMaxAreRefused() {
        XCTAssertEqual(line(.plan, "1", reason: " \n"), .failure(.emptyReason))
        guard case .failure(.badRouting) = line(.context, "1", .init(model: "opus", effort: "max")) else {
            return XCTFail("expected a refusal")
        }
    }

    func testAgileLineWithAndWithoutBrief() throws {
        XCTAssertEqual(try WorkflowDispatch.agileLine(brief: nil, routing: .init(model: "sonnet", effort: nil)).get(),
                       "Cadence stage: skill=/cadence:cad-agile model=sonnet effort=none")
        XCTAssertEqual(try WorkflowDispatch.agileLine(brief: "my-design", routing: none).get(),
                       "Cadence stage: skill=/cadence:cad-agile arg=--brief .planning/seldon/my-design model=none effort=none")
        XCTAssertEqual(WorkflowDispatch.label(skill: WorkflowDispatch.agileSkill, phase: nil), "cad-agile")
    }

    func testAgileBadBriefAndRoutingAreRefused() {
        for slug in ["", "My", "a b", "a/b", "../x", "a.b", "é", "a\n"] {
            XCTAssertEqual(WorkflowDispatch.agileLine(brief: slug, routing: none), .failure(.badBrief(slug)), slug)
        }
        guard case .failure(.badRouting) = WorkflowDispatch.agileLine(brief: nil, routing: .init(model: "opus", effort: "xhigh")) else {
            return XCTFail("expected a refusal")
        }
    }

    func testSeldonChipLabelLineAndBareForm() throws {
        XCTAssertEqual(WorkflowDispatch.label(skill: "/seldon:seldon", phase: nil), "seldon")
        XCTAssertEqual(try chip("/seldon:seldon", nil, "a habit tracker for climbers").get(),
                       "Cadence stage: skill=/seldon:seldon arg=a habit tracker for climbers model=sonnet effort=none")
        XCTAssertEqual(try chip("/seldon:seldon").get(), "Cadence stage: skill=/seldon:seldon model=sonnet effort=none")
        guard case .failure(.badChip) = chip("/seldon:seldon", "2", "x") else { return XCTFail("phase accepted") }
    }

    func testSeldonTextRefusals() throws {
        let bad = ["line\nbreak", "tab\there", "--global", "do --force now", String(repeating: "q", count: 2001)]
        for arg in bad {
            guard case .failure = chip("/seldon:seldon", nil, arg) else { return XCTFail("accepted: \(arg.prefix(20))") }
        }
        XCTAssertNotNil(try? chip("/seldon:seldon", nil, "a-b -c x--y").get())
    }

    func testHandoffLinesOldPathAndAgile() throws {
        for folder in [".planning/seldon", ".planning/seldon/my-design"] {
            XCTAssertEqual(try chip("/cadence:cad-phase", nil, "add --brief \(folder)").get(),
                           "Cadence stage: skill=/cadence:cad-phase arg=add --brief \(folder) model=sonnet effort=none")
            XCTAssertEqual(try chip("/cadence:cad-agile", nil, "--brief \(folder)").get(),
                           "Cadence stage: skill=/cadence:cad-agile arg=--brief \(folder) model=sonnet effort=none")
        }
        XCTAssertEqual(WorkflowDispatch.label(skill: "/cadence:cad-phase", phase: nil), "cad-phase")
    }

    func testHandoffRefusesEveryOtherShape() {
        let phaseBad = ["", "add", "add --brief", "add --brief .planning/seldon/", "add --brief .planning/seldon/My", "add --brief .planning/seldon/a/b",
                        "add --brief .planning/other", "add --brief ../x", "remove --brief .planning/seldon", "insert --brief .planning/seldon",
                        "add --brief .planning/seldon --global", "--brief .planning/seldon", "add  --brief .planning/seldon"]
        for arg in phaseBad {
            guard case .failure = chip("/cadence:cad-phase", nil, arg.isEmpty ? nil : arg) else { return XCTFail("phase accepted: \(arg)") }
        }
        let agileBad = ["--brief .planning/seldon/", "--brief .planning/seldon/a.b", "--brief .planning/other", "add --brief .planning/seldon", "--brief"]
        for arg in agileBad {
            guard case .failure = chip("/cadence:cad-agile", nil, arg) else { return XCTFail("agile accepted: \(arg)") }
        }
        guard case .failure = chip("/cadence:cad-phase", "1", "add --brief .planning/seldon") else { return XCTFail("phase arg") }
    }

    func testChipLineStillRefusesAgile() {
        guard case .failure(.badChip) = WorkflowDispatch.chipLine(skill: "/cadence:cad-agile", phase: nil, routing: none) else {
            return XCTFail("agile is not a chip")
        }
    }
}
