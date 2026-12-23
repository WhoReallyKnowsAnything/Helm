import XCTest
@testable import Helm

final class WorkflowDispatchTests: XCTestCase {
    private let sonnet = StageRouting.Entry(model: "sonnet", effort: nil)
    private let none = StageRouting.Entry(model: nil, effort: nil)

    private func line(_ skill: String, _ argument: String? = nil, _ entry: StageRouting.Entry? = nil) -> Result<String, WorkflowDispatch.Refusal> {
        WorkflowDispatch.line(skill: skill, argument: argument, routing: entry ?? sonnet)
    }

    private func refused(_ skill: String, _ argument: String?, file: StaticString = #filePath, at: UInt = #line) {
        guard case .failure = line(skill, argument) else {
            return XCTFail("accepted: \(skill) \(argument?.prefix(40) ?? "nil")", file: file, line: at)
        }
    }

    private static let kept: [(skill: String, argument: String?, label: String)] = [
        ("/cadence:cad-next", nil, "cad-next"), ("/cadence:cad-release", nil, "cad-release"),
        ("/cadence:cad-land", nil, "cad-land"), ("/cadence:cad-docs-verify", nil, "cad-docs-verify"),
        ("/cadence:cad-task", "add the export", "cad-task"), ("/cadence:cad-debug", "the list is empty", "cad-debug"),
        ("/cadence:cad-capture", "todo: fix it", "cad-capture"), ("/cadence:cad-spike", "Can SwiftUI host a PTY view?", "cad-spike"),
        ("/cadence:cad-backlog", "list", "cad-backlog"), ("/seldon:seldon", "a habit tracker", "seldon"),
        ("/cadence:cad-why", "Sources/a.swift:12", "cad-why"), ("/cadence:cad-plan-review", ".planning/x/PLAN.md", "cad-plan-review"),
        ("/cadence:cad-minimalism-review", "Sources", "cad-minimalism-review"),
        ("/cadence:cad-decision-review", ".planning/PROJECT.md", "cad-decision-review"),
        ("/cadence:cad-config", "workflow.plan_check=true", "cad-config"),
        ("/cadence:cad-agile", "--brief .planning/seldon/my-design", "cad-agile"),
    ]

    func testEveryKeptSkillBuildsItsExactLine() throws {
        XCTAssertEqual(Set(Self.kept.map(\.skill)), Set(WorkflowDispatch.skills.map(\.skill)))
        XCTAssertEqual(WorkflowDispatch.skills.count, 16)
        for entry in Self.kept {
            let arg = entry.argument.map { " arg=\($0)" } ?? ""
            XCTAssertEqual(try line(entry.skill, entry.argument).get(),
                           "Cadence stage: skill=\(entry.skill)\(arg) model=sonnet effort=none")
            XCTAssertEqual(WorkflowDispatch.label(skill: entry.skill), entry.label)
        }
    }

    func testUnsetRoutingIsNone() throws {
        XCTAssertEqual(try line("/cadence:cad-next", nil, none).get(), "Cadence stage: skill=/cadence:cad-next model=none effort=none")
    }

    func testRemovedAndUnlistedSkillsAreRefused() {
        let removed = ["/cadence:cad-context", "/cadence:cad-plan", "/cadence:cad-execute", "/cadence:cad-verify",
                       "/cadence:cad-milestone", "/cadence:cad-audit", "/cadence:cad-health", "/cadence:cad-map",
                       "/cadence:cad-coverage", "/cadence:cad-phase", "/cadence:cad-progress", "/cadence:cad-x"]
        for skill in removed {
            for argument in [nil, "x"] as [String?] {
                guard case .failure(.badChip) = line(skill, argument) else { return XCTFail("accepted: \(skill)") }
            }
        }
    }

    func testShapesDecideWhetherAnArgumentIsNeeded() throws {
        for entry in WorkflowDispatch.skills {
            switch entry.shape {
            case .bare: refused(entry.skill, "x")
            case .text, .path, .config: refused(entry.skill, nil); refused(entry.skill, "")
            case .optionalText:
                refused(entry.skill, "")
                XCTAssertEqual(try line(entry.skill).get(), "Cadence stage: skill=\(entry.skill) model=sonnet effort=none")
            case .brief:
                XCTAssertEqual(try line(entry.skill).get(), "Cadence stage: skill=\(entry.skill) model=sonnet effort=none")
            }
        }
    }

    func testTextRefusalsAndCap() {
        let skills = ["/cadence:cad-task", "/cadence:cad-debug", "/cadence:cad-capture", "/cadence:cad-spike",
                      "/cadence:cad-backlog", "/seldon:seldon"]
        let bad = ["line\nbreak", "tab\there", "a\u{2028}b", "--global", "do --force now", "ok --",
                   String(repeating: "q", count: 2001)]
        for skill in skills {
            for argument in bad { refused(skill, argument) }
        }
        XCTAssertNotNil(try? line("/cadence:cad-task", "a-b -c x--y").get())
        let longest = String(repeating: "q", count: 2000)
        guard case .failure(.tooLong) = line("/cadence:cad-task", longest) else { return XCTFail("the line cap still applies") }
    }

    func testPaths() {
        let path = ["/cadence:cad-why", "/cadence:cad-plan-review", "/cadence:cad-minimalism-review", "/cadence:cad-decision-review"]
        let bad = ["/etc/x", "../x", "a/../b", "..", "-x", "--global", "a b", "", "a\n", "é", "~/x", "a;b", "a:", "a:x",
                   "a:12:3", ":12", "../x:12", "/x:12"]
        for skill in path {
            for argument in bad { refused(skill, argument) }
            XCTAssertNotNil(try? line(skill, "Sources/Helm/a_b-c.swift").get(), skill)
        }
        XCTAssertNotNil(try? line("/cadence:cad-why", "a/b.swift:12").get())
        for skill in path.dropFirst() { refused(skill, "a/b.swift:12") }
    }

    func testConfigLineKeepsTableOrder() throws {
        XCTAssertEqual(try line("/cadence:cad-config", "review.triggers.diff.gate=off workflow.plan_check=true").get(),
                       "Cadence stage: skill=/cadence:cad-config arg=workflow.plan_check=true review.triggers.diff.gate=off model=sonnet effort=none")
    }

    func testConfigRefusesAnythingOffTheTable() {
        let bad = ["--global", "workflow.plan_check=true --global", "workflow.foo=true", "review.triggers.diff.gate=blocking",
                   "workflow.plan_check=maybe", "workflow.plan_check=true review.triggers.diff.gate=blocking", "",
                   "workflow.plan_check=true  review.triggers.diff.gate=off", "planning.code_map=true"]
        for argument in bad { refused("/cadence:cad-config", argument) }
    }

    func testBriefIsOnlyASeldonFolder() {
        for argument in ["--brief .planning/seldon", "--brief .planning/seldon/a-1"] {
            XCTAssertNotNil(try? line("/cadence:cad-agile", argument).get(), argument)
        }
        let slugs = ["", "My", "a b", "a/b", "../x", "a.b", "é", "a\n", " a"]
        for argument in slugs.map({ "--brief .planning/seldon/\($0)" })
            + ["", "--brief", "--brief .planning/other", "add --brief .planning/seldon", "--brief .planning/seldon --global"] {
            refused("/cadence:cad-agile", argument)
        }
    }

    func testOpusMaxIsRefused() {
        guard case .failure(.badRouting) = line("/cadence:cad-next", nil, .init(model: "opus", effort: "max")) else {
            return XCTFail("expected a refusal")
        }
    }
}
