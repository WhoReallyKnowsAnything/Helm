import Combine
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct ResumeSheetTests {
    private func render(rows: [ResumeRow]?, canResume: Bool = true) throws -> Int {
        let sheet = ResumeSheet(
            cwd: "/tmp", sessionId: "b", projects: NSTemporaryDirectory() + "none-" + UUID().uuidString,
            relaunch: canResume ? { _ in } : nil, failure: .constant(nil), progress: .constant(nil), onDone: {}, rows: rows)
        return RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.medium)))
    }

    @Test func threeRowsWithOneCurrentDraw() throws {
        let rows = ["a", "b", "c"].map { ResumeRow(id: $0, title: "title " + $0, date: Date(), isCurrent: $0 == "b") }
        #expect(try render(rows: rows) > 1)
    }

    @Test func anEmptyListDrawsItsNotice() throws { #expect(try render(rows: []) > 1) }

    @Test func aWorkerDrawsOnlyTheNote() throws { #expect(try render(rows: nil, canResume: false) > 1) }

    /// The body of a session that can resume is never empty, also while the list loads.
    @Test func theBodyHasHeightWhileTheListLoads() {
        let sheet = ResumeSheet(cwd: "/tmp", sessionId: nil, projects: "/nonexistent", relaunch: { _ in },
                                failure: .constant(nil), progress: .constant(nil), onDone: {}, rows: nil)
        let host = NSHostingView(rootView: sheet.frame(width: SheetWidth.medium))
        #expect(host.fittingSize.height > 0)
    }

    /// A root session has no `cwd` until claude writes `init` (first message), and the list then used to be empty.
    @Test func aSessionWithoutAnInitCwdFallsBackToItsTargetFolder() {
        #expect(ResumeTarget.root.cwd(session: "") == NSHomeDirectory())
        #expect(ResumeTarget.folder("/p").cwd(session: "") == "/p")
        #expect(ResumeTarget.root.cwd(session: "/Users/x") == "/Users/x")
        #expect(ResumeTarget.folder("/p").cwd(session: "/q") == "/q")
    }

    private final class Launches: @unchecked Sendable {
        private let lock = NSLock()
        private var log: [(ResumeTarget, String?, String?, String?, [String])] = []
        var calls: [(ResumeTarget, String?, String?, String?, [String])] { lock.lock(); defer { lock.unlock() }; return log }
        func record(_ call: (ResumeTarget, String?, String?, String?, [String])) { lock.lock(); log.append(call); lock.unlock() }
    }

    @Test func relaunchHandsTheLaunchStepTheTargetTheIdAndExactlyTheFlagsPassed() async throws {
        let launches = Launches()
        let step: ResumeTarget.Launch = { launches.record(($0, $1, $2, $3, $4)) }
        try await ResumeTarget.root.relaunch(id: "s1", launch: step)
        try await ResumeTarget.folder("/p").relaunch(id: "s2", claudeFlags: ["--remote-control"], launch: step)
        try await ResumeTarget.root.relaunch(id: nil, claudeFlags: ["--teleport", "abc_123"], launch: step)
        let calls = launches.calls
        #expect(calls.count == 3)
        #expect(calls[0].0 == .root && calls[0].1 == "s1" && calls[0].4.isEmpty)
        #expect(calls[1].0 == .folder("/p") && calls[1].1 == "s2" && calls[1].4 == ["--remote-control"])
        #expect(calls[2].1 == nil && calls[2].4 == ["--teleport", "abc_123"])
    }

    @Test func aFailingLaunchStepThrowsOutOfRelaunch() async {
        struct Boom: Error {}
        await #expect(throws: Boom.self) { try await ResumeTarget.root.relaunch(id: "s1", launch: { _, _, _, _, _ in throw Boom() }) }
    }

    @MainActor @Test func theNoteIsSetBeforeTheViewIsRebuiltAndAPlainRelaunchClearsIt() {
        let carry = RelaunchCarry()
        var seen: [RelaunchNote?] = []
        let watch = carry.$relaunches.dropFirst().sink { _ in seen.append(carry.note) }
        let note = RelaunchNote(message: "Remote control is on", link: URL(string: "https://example.test/code"))
        carry.finish(note)
        carry.finish()
        #expect(seen == [note, nil] && carry.relaunches == 2)
        watch.cancel()
    }

    @Test func theResumeRuleFollowsTheNode() {
        #expect(ResumeTarget.choose(root: true, worker: nil, folder: nil) == .root)
        #expect(ResumeTarget.choose(root: false, worker: nil, folder: "/p") == .folder("/p"))
        #expect(ResumeTarget.choose(root: false, worker: "w1", folder: "/p") == nil)
        #expect(ResumeTarget.choose(root: false, worker: nil, folder: nil) == nil)
    }
}
