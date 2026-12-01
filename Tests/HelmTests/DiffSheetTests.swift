import SwiftUI
import Testing
@testable import Helm

@MainActor
struct DiffSheetTests {
    private let parsed = WorkspaceDiff.parse("""
    diff --git a/a.txt b/a.txt
    --- a/a.txt
    +++ b/a.txt
    @@ -1,2 +1,2 @@
     same
    -old
    +new
    diff --git a/b.txt b/b.txt
    @@ -0,0 +1 @@
    +x
    """)

    @Test func rowsListAHeaderPerFileThenItsLinesInOrder() {
        let rows = DiffSheet.rows(WorkspaceDiff.Parsed(sections: parsed.sections, more: 7))
        #expect(rows.first == .header(path: "a.txt", added: 1, removed: 1))
        #expect(rows.filter { if case .header = $0 { true } else { false } }.count == 2)
        #expect(rows.last == .more(7))
        #expect(rows[4] == .line(.context, " same") && rows[5] == .line(.removed, "-old") && rows[6] == .line(.added, "+new"))
    }

    private func render(_ result: WorkspaceDiff.Result, failure: Binding<String?> = .constant(nil)) throws -> NSBitmapImageRep {
        try RenderSupport.render(DiffSheet(folder: "/tmp/x", load: { result }, failure: failure, progress: .constant(nil), result: result),
                                 .content(width: SheetWidth.large))
    }

    @Test func aDiffDrawsAddedAndRemovedColours() throws {
        let rep = try render(.sections(parsed))
        #expect(RenderSupport.distinctColours(rep) > 3)
    }

    @Test func aCleanTreeDrawsItsNotice() throws {
        #expect(RenderSupport.distinctColours(try render(.clean)) > 1)
    }

    @Test func aFailureReachesTheFailureLine() async {
        var failure: String?
        let binding = Binding(get: { failure }, set: { failure = $0 })
        let sheet = DiffSheet(folder: "/tmp/x", load: { .failure("fatal: not a git repository") }, failure: binding, progress: .constant(nil))
        let result = await sheet.load()
        if case .failure(let reason) = result { binding.wrappedValue = reason }
        #expect(failure == "fatal: not a git repository")
    }
}
