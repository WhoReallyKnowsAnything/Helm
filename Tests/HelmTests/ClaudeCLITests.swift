import Foundation
import Testing
@testable import Helm

/// The recorded `command` argv of a spike verdict (SpikeVerdicts keeps no argv), for the plan-6 routing tests.
enum VerdictFile {
    static func command(_ name: String) throws -> [String] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-verdicts.json")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [String: Any]])
        return try #require(root[name]?["command"] as? [String], "no command for \(name)")
    }
}

/// A `ClaudeCLI.Runner` that starts nothing: records each call, answers from `answers` (keyed by the joined arguments)
/// else `result`; with `gate` set each call suspends until `release()`.
final class FakeCLI: @unchecked Sendable {
    typealias Call = (arguments: [String], folder: String?, timeout: TimeInterval)
    private let lock = NSLock()
    private var log: [Call] = []
    private var waiter: CheckedContinuation<Void, Never>?
    var result: ClaudeCLI.Result = (0, "", "")
    var answers: [String: ClaudeCLI.Result] = [:]
    var error: Error?
    var gate = false

    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return log }
    var argumentLists: [[String]] { calls.map(\.arguments) }

    func release() { lock.lock(); let w = waiter; waiter = nil; lock.unlock(); w?.resume() }

    var runner: ClaudeCLI.Runner {
        { [self] arguments, folder, timeout in
            lock.lock(); log.append((arguments, folder, timeout)); lock.unlock()
            if gate { await withCheckedContinuation { lock.lock(); waiter = $0; lock.unlock() } }
            if let error { throw error }
            return answers[arguments.joined(separator: " ")] ?? result
        }
    }
}

/// A stub `claude` shell script in a temp folder, first on a supplied PATH: no real `claude` starts.
struct ClaudeCLITests {
    private func stub(_ body: String) throws -> (bin: String, env: [String: String]) {
        let bin = FileManager.default.temporaryDirectory.appendingPathComponent("claude-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let script = bin.appendingPathComponent("claude")
        try ("#!/bin/sh\n" + body + "\n").write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return (bin.path, ["PATH": "\(bin.path):/usr/bin:/bin"])
    }

    @Test func argumentsFolderStatusAndStreamsComeBack() async throws {
        let (_, env) = try stub(#"echo "args:$*"; pwd -P; echo oops >&2; exit 3"#)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("claude-cli-cwd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let real = String(cString: realpath(folder.path, nil))
        let result = try await ClaudeCLI.real(environment: env)(["plugin", "list", "--json"], folder.path, 5)
        #expect(result.status == 3)
        #expect(result.stdout == "args:plugin list --json\n\(real)\n")
        #expect(result.stderr == "oops\n")
    }

    @Test func slowRunThrowsDidNotFinish() async throws {
        let (_, env) = try stub("sleep 10")
        let long = String(repeating: "x", count: 200)
        await #expect {
            try await ClaudeCLI.real(environment: env)(["doctor", long], nil, 1)
        } throws: {
            ($0 as? EnvironmentCaptureFailure)?.reason == "claude doctor \(long.prefix(73)) did not finish in time."
        }
    }

    @Test func missingClaudeThrowsNotOnThePath() async {
        await #expect {
            try await ClaudeCLI.real(environment: ["PATH": "/nonexistent-helm-dir"])(["doctor"], nil, 1)
        } throws: { ($0 as? EnvironmentCaptureFailure)?.reason.contains("not on the PATH") == true }
    }
}
