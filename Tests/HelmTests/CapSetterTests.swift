import Foundation
import Testing
@testable import Helm

@Suite(.serialized) struct CapSetterTests {
    private func newFolder() throws -> String {
        let dir = NSTemporaryDirectory() + "gui-test-" + String(UUID().uuidString.prefix(8)).lowercased()
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    /// What `pwd -P` prints: `/var` resolves to `/private/var`.
    private func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// A stub for `session-cap.sh`: `body` is its shell text. `$MARK` is a file the stub writes to.
    private func stub(_ body: String) throws -> (path: String, mark: String) {
        let dir = NSTemporaryDirectory() + "cap-stub-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/stub.sh", mark = dir + "/mark"
        try "#!/bin/bash\nMARK='\(mark)'\n\(body)\n".write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return (path, mark)
    }

    private func withClaudeMarkers<T>(_ body: () throws -> T) rethrows -> T {
        let names = ["CLAUDECODE", "CLAUDE_CODE_SESSION_ID"]
        let old = names.map { getenv($0).map { String(cString: $0) } }
        for name in names { setenv(name, "1", 1) }
        defer { for (name, value) in zip(names, old) { if let value { setenv(name, value, 1) } else { unsetenv(name) } } }
        return try body()
    }

    private let recordEverything = #"""
    printf '%s\n' "$@" > "$MARK"
    { echo "ROOT=$ORCH_PROJECT_ROOT"; echo "CC=${CLAUDECODE-unset}"; echo "SID=${CLAUDE_CODE_SESSION_ID-unset}"; echo "PWD=$(pwd -P)"; } >> "$MARK"
    """#

    private func recorded(_ scope: CapScope, amount: Double) throws -> (result: CapSetter.Result, lines: [String], folder: String) {
        let folder = try newFolder()
        let s = try stub(recordEverything)
        let result = withClaudeMarkers { CapSetter.set(scope, amount: amount, folder: folder, script: s.path) }
        let lines = try String(contentsOfFile: s.mark, encoding: .utf8).split(separator: "\n").map(String.init)
        return (result, lines, folder)
    }

    @Test func aWorkerCapPassesWorkerLabelAndAmountInACleanEnvironmentFromTheFolder() throws {
        let r = try recorded(.worker("bravo"), amount: 12.5)
        #expect(r.result == .delivered)
        #expect(r.lines == ["worker", "bravo", "12.50", "ROOT=\(r.folder)", "CC=unset", "SID=unset", "PWD=\(realPath(r.folder))"])
    }

    @Test func aProjectCapPassesProjectAndAmount() throws {
        let r = try recorded(.project, amount: 20)
        #expect(r.result == .delivered)
        #expect(Array(r.lines.prefix(2)) == ["project", "20.00"])
    }

    @Test func removingTheProjectCapPassesClearProjectInACleanEnvironment() throws {
        let folder = try newFolder()
        let s = try stub(recordEverything)
        let result = withClaudeMarkers { CapSetter.clearProject(folder: folder, script: s.path) }
        let lines = try String(contentsOfFile: s.mark, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(result == .delivered)
        #expect(lines == ["clear", "project", "ROOT=\(folder)", "CC=unset", "SID=unset", "PWD=\(realPath(folder))"])
    }

    @Test func aRefusedRemoveReportsTheScriptsLine() throws {
        let line = "Error: session-cap refused: the caller is not the orchestrator-gui app"
        let s = try stub("echo '\(line)' >&2; exit 1")
        #expect(CapSetter.clearProject(folder: try newFolder(), script: s.path) == .failed(line))
    }

    @Test func theAmountHasTwoDecimalsAndADot() {
        #expect(CapSetter.amountText(5) == "5.00")
        #expect(CapSetter.amountText(0.1) == "0.10")
        #expect(CapSetter.amountText(1234.5) == "1234.50")
        #expect(!CapSetter.amountText(7.25).contains(","))
    }

    @Test func aRefusalShowsTheLastNonEmptyStderrLine() throws {
        let line = "Error: session-cap refused: the caller is not the orchestrator-gui app"
        let s = try stub("echo 'first' >&2; echo '\(line)' >&2; echo >&2; exit 1")
        #expect(CapSetter.set(.project, amount: 5, folder: try newFolder(), script: s.path) == .failed(line))
    }

    @Test func aFailureWithoutTextShowsTheExitCode() throws {
        let s = try stub("exit 3")
        #expect(CapSetter.set(.project, amount: 5, folder: try newFolder(), script: s.path) == .failed("exit code 3"))
    }

    @Test func aScriptThatOutlastsTheTimeoutIsAnError() throws {
        let s = try stub("sleep 30")
        let result = CapSetter.set(.project, amount: 5, folder: try newFolder(), script: s.path, timeout: 0.5)
        guard case .failed(let text) = result else { Issue.record("expected a failure, got \(result)"); return }
        #expect(text.contains("took more than"))
    }
}
