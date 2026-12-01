import SwiftUI
import Testing
@testable import Helm

@MainActor
struct UltrareviewJobTests {
    private func folder() -> String { "/tmp/ultra-" + UUID().uuidString }

    @Test func aTargetRunsTheVerdictArgvInTheSessionFolderAndNeverPosts() async throws {
        #expect(try SpikeVerdicts.verdict("ultrareview").validated)
        let verdict = try VerdictFile.command("ultrareview")
        #expect(verdict == ["claude"] + UltrareviewStore.command + ["<text>"])
        let fake = FakeCLI()
        fake.gate = true
        fake.result = (0, "review text\n", "")
        let store = UltrareviewStore()
        let path = folder()
        #expect(store.start(target: "12", folder: path, runner: fake.runner) == "Ultrareview running, the result shows here when it ends")
        while fake.calls.isEmpty { await Task.yield() }
        #expect(fake.argumentLists == [["ultrareview", "12"]])
        #expect(fake.calls[0].folder == path && fake.calls[0].timeout == 3000)
        guard case .running? = store.states[path] else { Issue.record("not running"); return }
        // A second start while running sends nothing, and a new store view over the shared instance would read the same state.
        #expect(store.start(target: "12", folder: path, runner: fake.runner).contains("already running"))
        #expect(fake.calls.count == 1)
        fake.release()
        await store.finished(path)
        #expect(store.states[path] == .finished(text: "review text", status: 0))
        #expect(!fake.argumentLists.flatMap { $0 }.contains { $0 == "--post" || $0 == "--trust-workspace" })
        store.dismiss(path)
        #expect(store.states[path] == nil)
    }

    @Test func noTargetLeavesTheTargetOut() async {
        let fake = FakeCLI()
        let store = UltrareviewStore()
        let path = folder()
        _ = store.start(target: "", folder: path, runner: fake.runner)
        await store.finished(path)
        #expect(fake.argumentLists == [["ultrareview"]])
    }

    @Test func theSharedInstanceKeepsTheStateForTheFolder() async {
        let fake = FakeCLI()
        let path = folder()
        _ = UltrareviewStore.shared.start(target: "main", folder: path, runner: fake.runner)
        await UltrareviewStore.shared.finished(path)
        // What a rebuilt `Live` reads: the same state for the same folder.
        #expect(UltrareviewStore.shared.states[path] == .finished(text: "", status: 0))
        UltrareviewStore.shared.dismiss(path)
    }

    @Test func aBadTargetOrAnEmptyFolderRunsNothing() {
        let fake = FakeCLI()
        let store = UltrareviewStore()
        for target in ["--post", "a b", "12;ls", "--trust-workspace", "-x", "a\n"] {
            #expect(store.start(target: target, folder: folder(), runner: fake.runner) == "Not a PR number or branch name", "\(target)")
        }
        #expect(store.start(target: "12", folder: "", runner: fake.runner) == "Send a first message, then run /ultrareview")
        #expect(fake.calls.isEmpty && store.states.isEmpty)
        #expect(["12", "feature/x-1.2", "a_b", ""].allSatisfy(UltrareviewStore.validTarget))
    }

    @Test func aFailedRunFinishesWithTheLastStderrLineAndTheStatus() async {
        let fake = FakeCLI()
        fake.result = (1, "partial out\n", "noise\nno trust\n")
        let store = UltrareviewStore()
        let path = folder()
        _ = store.start(target: "12", folder: path, runner: fake.runner)
        await store.finished(path)
        #expect(store.states[path] == .finished(text: "no trust\npartial out", status: 1))
        fake.error = EnvironmentCaptureFailure(reason: "claude is not on the PATH of your shell.")
        let other = folder()
        _ = store.start(target: "", folder: other, runner: fake.runner)
        await store.finished(other)
        #expect(store.states[other] == .finished(text: "claude is not on the PATH of your shell.", status: nil))
    }

    @Test func theCardDraws() throws {
        let card = UltrareviewCard(text: "found 2 issues", status: 1, onDismiss: {})
        #expect(card.title == "Ultrareview ended with status 1")
        #expect(RenderSupport.distinctColours(try RenderSupport.render(card, .content(width: SheetWidth.large))) > 1)
    }
}
