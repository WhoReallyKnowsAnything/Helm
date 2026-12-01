import Foundation
import Testing
@testable import Helm

struct WorkspaceDiffTests {
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [[String]] = []
        func add(_ args: [String]) { lock.lock(); all.append(args); lock.unlock() }
        var value: [[String]] { lock.lock(); defer { lock.unlock() }; return all }
    }

    private func runner(_ calls: Calls, status: Int32 = 0, stdout: String = "", stderr: String = "") -> WorkspaceDiff.Git {
        { args in calls.add(args); return (status, stdout, stderr) }
    }

    private let twoFiles = """
    diff --git a/a.txt b/a.txt
    index 1..2 100644
    --- a/a.txt
    +++ b/a.txt
    @@ -1,2 +1,2 @@
     same
    -old
    +new
    diff --git a/dir/b.txt b/dir/b.txt
    new file mode 100644
    --- /dev/null
    +++ b/dir/b.txt
    @@ -0,0 +1,2 @@
    +one
    +two
    """

    @Test func aTwoFileDiffParsesIntoSectionsWithCounts() {
        let parsed = WorkspaceDiff.parse(twoFiles)
        #expect(parsed.sections.map(\.path) == ["a.txt", "dir/b.txt"])
        #expect(parsed.sections.map(\.added) == [1, 2])
        #expect(parsed.sections.map(\.removed) == [1, 0])
        #expect(parsed.more == 0)
        let first = parsed.sections[0].lines.map(\.kind)
        #expect(first == [.meta, .meta, .meta, .hunk, .context, .removed, .added])
    }

    @Test func aHugeDiffKeepsTheCapAndCountsTheRest() {
        let body = (0..<2499).map { "+line \($0)" }.joined(separator: "\n")
        let parsed = WorkspaceDiff.parse("diff --git a/f b/f\n@@ -0,0 +1,2499 @@\n" + body)
        // hunk line + 2499 added = 2500 lines: 2000 shown.
        #expect(parsed.sections[0].lines.count == 2000)
        #expect(parsed.more == 500)
        #expect(parsed.sections[0].added == 2499)
    }

    @Test func gitGetsExactlyTheReadOnlyArguments() async {
        let calls = Calls()
        _ = await WorkspaceDiff.load(folder: "/tmp/x", git: runner(calls))
        #expect(calls.value == [["-C", "/tmp/x", "diff", "--no-color", "--no-ext-diff"]])
    }

    @Test func controlTextSkipsGitAndNilFallsBackToIt() async {
        let calls = Calls()
        let fromControl = await WorkspaceDiff.load(folder: "/tmp/x", git: runner(calls, stdout: twoFiles), control: { self.twoFiles })
        guard case .sections(let parsed) = fromControl else { Issue.record("\(fromControl)"); return }
        #expect(parsed.sections.count == 2 && calls.value.isEmpty)
        let fallback = await WorkspaceDiff.load(folder: "/tmp/x", git: runner(calls, stdout: twoFiles), control: { nil })
        #expect(fallback == .sections(WorkspaceDiff.parse(twoFiles)) && calls.value.count == 1)
    }

    @Test func emptyOutputIsCleanAndFailuresGiveTheirLine() async {
        let clean = await WorkspaceDiff.load(folder: "/tmp/x", git: runner(Calls(), stdout: "\n"))
        #expect(clean == .clean)
        let notRepo = await WorkspaceDiff.load(folder: "/tmp/x", git: runner(Calls(), status: 128, stderr: "warning\nfatal: not a git repository (or any of the parent directories): .git\n"))
        #expect(notRepo == .failure("fatal: not a git repository (or any of the parent directories): .git"))
        let silent = await WorkspaceDiff.load(folder: "/tmp/x", git: runner(Calls(), status: 3))
        #expect(silent == .failure("git exited 3"))
        let threw = await WorkspaceDiff.load(folder: "/tmp/x", git: { _ in throw WorkspaceDiff.GitFailure(reason: "git not found") })
        #expect(threw == .failure("git not found"))
    }

    @Test func anEmptyFolderRunsNothing() async {
        let calls = Calls()
        let result = await WorkspaceDiff.load(folder: "", git: runner(calls), control: { Issue.record("control ran"); return nil })
        #expect(result == .failure(WorkspaceDiff.noFolder) && calls.value.isEmpty)
    }
}
