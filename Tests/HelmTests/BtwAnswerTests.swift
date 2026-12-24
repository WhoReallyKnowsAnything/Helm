import CryptoKit
import Foundation
import Testing
@testable import Helm

@MainActor
struct BtwAnswerTests {
    /// A runner that records its calls and, when `hold` is set, suspends until `release()`.
    final class Fake: @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [([String], String?, TimeInterval)] = []
        private var continuation: CheckedContinuation<Void, Never>?
        var result: ClaudeCLI.Result = (0, "  an answer \n", "")
        var hold = false
        var calls: [([String], String?, TimeInterval)] { lock.withLock { _calls } }
        var runner: ClaudeCLI.Runner {
            { [self] args, folder, timeout in
                lock.withLock { _calls.append((args, folder, timeout)) }
                if hold { await withCheckedContinuation { c in lock.withLock { continuation = c } } }
                return result
            }
        }
        func release() { lock.withLock { let c = continuation; continuation = nil; return c }?.resume() }
        var waiting: Bool { lock.withLock { continuation != nil } }
    }

    @Test func runsOneForkedPlanModeCallAndReadsTheAnswerAfterRelease() async throws {
        let verdict = try SpikeVerdicts.verdict("branch")
        #expect(verdict.validated)
        let store = BtwStore()
        let fake = Fake()
        fake.hold = true
        #expect(store.start(question: "what monad", parent: "p1", folder: "/f", runner: fake.runner) == nil)
        while !fake.waiting { await Task.yield() }
        #expect(store.states["/f"] == .running(question: "what monad"))
        #expect(BtwStore.shared !== store)
        let call = try #require(fake.calls.first)
        #expect(fake.calls.count == 1 && call.1 == "/f" && call.2 == 300)
        #expect(call.0 == ["-p", "--resume", "p1", "--fork-session", "--permission-mode", "plan", "what monad"])
        let flags = try VerdictFile.command("branch").filter { $0.hasPrefix("-") && $0 != "--session-id" }
        #expect(flags.allSatisfy { call.0.contains($0) })
        #expect(store.start(question: "again", parent: "p1", folder: "/f", runner: fake.runner) == "A side question is already running")
        #expect(fake.calls.count == 1)
        fake.release()
        await store.finished("/f")
        #expect(store.states["/f"] == .answered(question: "what monad", text: "an answer"))
        store.dismiss("/f")
        #expect(store.states["/f"] == nil)
    }

    @Test func aLaunchGivesTheForkTheChatsFlagsReadOnly() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("btw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "CLAUDE_GUI=1\0claude\0--model\0opus[1m]\0".write(
            to: folder.appendingPathComponent(SHA256.hash(data: Data("/work/out.jsonl".utf8)).map { String(format: "%02x", $0) }.joined()),
            atomically: true, encoding: .utf8)
        let launch = try #require(ForkLaunch(outLog: "/work/out.jsonl", folder: folder.path))
        let store = BtwStore()
        let fake = Fake()
        _ = store.start(question: "-q", parent: "p1", folder: "/f", launch: launch, model: "m2", effort: "high",
                        runner: fake.runner)
        await store.finished("/f")
        #expect(fake.calls.first?.0 == [
            "--model", "opus[1m]", "--model", "m2", "--effort", "high", "-p", "--resume", "p1", "--fork-session",
            "--permission-mode", "plan", "--permission-prompts", "none", "--no-session-persistence", "Question: -q",
        ])
    }

    @Test func theSharedInstanceKeepsStateAcrossViews() async {
        let shared = BtwStore.shared
        let folder = "/shared-" + UUID().uuidString
        _ = shared.start(question: "q", parent: "p", folder: folder, runner: Fake().runner)
        await BtwStore.shared.finished(folder)
        #expect(BtwStore.shared.states[folder] == .answered(question: "q", text: "an answer"))
        shared.dismiss(folder)
    }

    @Test func aQuestionStartingWithADashIsPrefixed() async {
        let store = BtwStore()
        let fake = Fake()
        _ = store.start(question: "-rf", parent: "p", folder: "/f", runner: fake.runner)
        await store.finished("/f")
        #expect(fake.calls.first?.0.last == "Question: -rf")
    }

    @Test func refusalsRunNothing() {
        let store = BtwStore()
        let fake = Fake()
        #expect(store.start(question: "  ", parent: "p", folder: "/f", runner: fake.runner) == "Type a question after /btw")
        #expect(store.start(question: "q", parent: "", folder: "/f", runner: fake.runner) == "Send a first message, then run /btw")
        #expect(store.start(question: "q", parent: "p", folder: "", runner: fake.runner) == "Send a first message, then run /btw")
        #expect(store.start(question: "q", parent: "p", folder: "/f", forkValidated: false, runner: fake.runner) == BtwStore.forkUnavailable)
        #expect(fake.calls.isEmpty && store.states.isEmpty)
    }

    @Test func failuresShowTheLastStderrLineOrAFixedLine() async {
        let store = BtwStore()
        let fake = Fake()
        fake.result = (1, "", "warn\nboom\n")
        _ = store.start(question: "q", parent: "p", folder: "/a", runner: fake.runner)
        await store.finished("/a")
        #expect(store.states["/a"] == .failed(question: "q", reason: "boom"))
        fake.result = (0, "  \n", "")
        _ = store.start(question: "q", parent: "p", folder: "/b", runner: fake.runner)
        await store.finished("/b")
        #expect(store.states["/b"] == .failed(question: "q", reason: "claude printed no answer"))
    }
}
