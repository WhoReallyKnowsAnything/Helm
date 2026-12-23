import Foundation
import Testing
@testable import Helm

@Suite struct CadenceAgileTests {
    private func project(state: String?) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agile-\(UUID().uuidString)")
        let records = dir.appendingPathComponent(".planning/records")
        try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
        if let state { try state.write(to: records.appendingPathComponent("state.json"), atomically: true, encoding: .utf8) }
        return dir.path
    }

    @Test func detectionReadsThePathMarker() throws {
        #expect(CadenceAgile.isAgile(project: try project(state: #"{"layout":2,"path":"agile"}"#)))
        #expect(!CadenceAgile.isAgile(project: try project(state: #"{"layout":2}"#)))
        #expect(!CadenceAgile.isAgile(project: try project(state: nil)))
        #expect(!CadenceAgile.isAgile(project: try project(state: "not json")))
        #expect(!CadenceAgile.isAgile(project: try project(state: #"{"path":"old"}"#)))
    }

    @Test func parsesNothingStepWithNoRelease() throws {
        let value = try CadenceAgile.parse(#"{"ok":true,"step":"nothing","warnings":[]}"#).get()
        #expect(value.release == nil && value.sprint == nil && value.step == "nothing")
        #expect(value.display == ["no release open", "nothing"])
    }

    @Test func parsesBuildStepWithSprint() throws {
        let value = try CadenceAgile.parse(#"{"ok":true,"step":"build","sprint":3,"warnings":[]}"#).get()
        #expect(value.step == "build" && value.sprint == 3)
        #expect(value.display == ["no release open", "sprint 3", "build"])
    }

    @Test func parsesPlanningStepsAndKeepsAnUnknownOne() throws {
        #expect(try CadenceAgile.parse(#"{"ok":true,"step":"sprint-planning"}"#).get().step == "sprint-planning")
        #expect(try CadenceAgile.parse(#"{"ok":true,"step":"refinement"}"#).get().step == "refinement")
        #expect(try CadenceAgile.parse(#"{"ok":true,"step":"retrospective","sprint":2}"#).get().step == "retrospective")
        #expect(try CadenceAgile.parse(#"{"ok":true,"step":"later-word"}"#).get().step == "later-word")
    }

    @Test func aStepWordIsRequiredAndASprintMustBeANumber() {
        guard case .failure = CadenceAgile.parse(#"{"ok":true,"sprint":1}"#) else { Issue.record("no step loaded"); return }
        guard case .failure = CadenceAgile.parse(#"{"ok":true,"step":"build","sprint":"one"}"#) else {
            Issue.record("text sprint loaded"); return
        }
    }

    @Test func releaseNameComesFromTheConfigAnswer() throws {
        let open = try CadenceAgile.parseRelease(#"{"ok":true,"values":{"git.release_branch_name":"release/v1.2"},"source":"repo"}"#).get()
        #expect(open == "release/v1.2")
        let none = try CadenceAgile.parseRelease(#"{"ok":true,"values":{"git.release_branch_name":null}}"#).get()
        #expect(none == nil)
        guard case .failure = CadenceAgile.parseRelease(#"{"ok":true,"values":{"git.release_branch_name":7}}"#) else {
            Issue.record("numeric release loaded"); return
        }
        guard case .failure(let refused) = CadenceAgile.parseRelease(#"{"ok":false,"reason":"unknown-key"}"#) else {
            Issue.record("refusal loaded"); return
        }
        #expect(refused.reason.contains("unknown-key"))
    }

    @Test func displayNamesTheReleaseThenTheSprintThenTheStep() {
        let value = CadenceAgile(release: "release/v1.2", step: "review", sprint: 4)
        #expect(value.display == ["release/v1.2", "sprint 4", "review"])
        #expect(CadenceAgile(release: "release/v1.2", step: "refinement", sprint: nil).display == ["release/v1.2", "refinement"])
    }

    /// One stub for both scripts: `step` answers the agile step, `get` answers the release name.
    private func stub(_ body: String) throws -> CadenceLocator.Scripts {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("a.sh").path
        try body.write(toFile: path, atomically: true, encoding: .utf8)
        return CadenceLocator.Scripts(node: "/bin/sh", planning: path, config: path, agile: path)
    }

    private func stub(next: String, get: String, exit code: Int = 0, log: String? = nil) throws -> CadenceLocator.Scripts {
        let record = log.map { "echo \"$*\" >> '\($0)'; " } ?? ""
        return try stub("\(record)case \"$1\" in step) echo '\(next)';; get) echo '\(get)';; esac; exit \(code)")
    }

    @Test func runReadsTheStepAndTheReleaseAndPassesTheArguments() throws {
        let folder = try project(state: nil)
        let log = folder + "/args.txt"
        let scripts = try stub(
            next: #"{"ok":true,"step":"build","sprint":3,"warnings":[]}"#,
            get: #"{"ok":true,"values":{"git.release_branch_name":"release/v1.2"}}"#, log: log)
        let value = try CadenceAgile.run(scripts, project: folder).get()
        #expect(value == CadenceAgile(release: "release/v1.2", step: "build", sprint: 3))
        let args = try String(contentsOfFile: log, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(args == ["step --dir \(folder)/.planning", "get git.release_branch_name"])
    }

    private func git(_ arguments: [String], in folder: String) throws {
        let result = ProcessRunner.run("/usr/bin/git", ["-C", folder] + arguments, environment: CadenceLocator.environment, timeout: 20)
        try #require(result.status == 0, "\(result.stderr)")
    }

    @Test func theGitConfigReleaseBranchWins() throws {
        let folder = try project(state: nil)
        try git(["init", "-q"], in: folder)
        try git(["config", "--local", "cadence.releaseBranch", "release/v2.0"], in: folder)
        let scripts = try stub(
            next: #"{"ok":true,"step":"build","sprint":1}"#,
            get: #"{"ok":true,"values":{"git.release_branch_name":"release/old"}}"#)
        #expect(try CadenceAgile.run(scripts, project: folder).get().release == "release/v2.0")
    }

    @Test func theOldKeyIsUsedWhenGitConfigIsUnset() throws {
        let folder = try project(state: nil)
        try git(["init", "-q"], in: folder)
        let scripts = try stub(
            next: #"{"ok":true,"step":"build","sprint":1}"#,
            get: #"{"ok":true,"values":{"git.release_branch_name":"release/old"}}"#)
        #expect(try CadenceAgile.run(scripts, project: folder).get().release == "release/old")
    }

    @Test func neitherSourceGivesNoRelease() throws {
        let folder = try project(state: nil)
        try git(["init", "-q"], in: folder)
        let scripts = try stub(
            next: #"{"ok":true,"step":"sprint-planning"}"#,
            get: #"{"ok":true,"values":{"git.release_branch_name":null}}"#)
        #expect(try CadenceAgile.run(scripts, project: folder).get().release == nil)
    }

    @Test func runWithNoReleaseOpenStillShowsTheStep() throws {
        let folder = try project(state: nil)
        let scripts = try stub(
            next: #"{"ok":true,"step":"sprint-planning","warnings":[]}"#,
            get: #"{"ok":true,"values":{"git.release_branch_name":null}}"#)
        let value = try CadenceAgile.run(scripts, project: folder).get()
        #expect(value.release == nil && value.display == ["no release open", "sprint-planning"])
    }

    @Test func aFailedConfigReadFailsTheRun() throws {
        let folder = try project(state: nil)
        let refused = try stub(next: #"{"ok":true,"step":"build","sprint":1}"#, get: #"{"ok":false,"reason":"unknown-key"}"#)
        guard case .failure(let failure) = CadenceAgile.run(refused, project: folder) else { Issue.record("loaded"); return }
        #expect(failure.reason.contains("unknown-key"))
    }

    @Test func runFailuresCarryTheirReason() throws {
        let folder = try project(state: nil)
        let damaged = try stub(#"echo '{"ok":false,"reason":"release-damaged"}'; exit 1"#)
        guard case .failure(let failure) = CadenceAgile.run(damaged, project: folder) else { Issue.record("loaded"); return }
        #expect(failure.reason.contains("release-damaged"))
        guard case .failure = CadenceAgile.run(try stub("echo boom >&2; exit 1"), project: folder) else {
            Issue.record("garbage loaded"); return
        }
        let missing = CadenceLocator.Scripts(node: "/bin/sh", planning: "/x", config: "/x", agile: "/nonexistent/agile.mjs")
        guard case .failure(let none) = CadenceAgile.run(missing, project: folder) else { Issue.record("loaded"); return }
        #expect(none.reason.contains("/nonexistent/agile.mjs"))
    }

    @Test func failureCarriesItsReason() {
        let result = CadenceAgile.parse(#"{"ok":false,"reason":"release-damaged","detail":"d","hint":"h"}"#)
        guard case .failure(let failure) = result else { Issue.record("expected failure"); return }
        #expect(failure.reason.contains("release-damaged"))
        guard case .failure = CadenceAgile.parse("garbage") else { Issue.record("expected failure"); return }
    }
}
