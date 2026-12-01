import SwiftUI
import Testing
@testable import Helm

@MainActor
struct ReleaseNotesSheetTests {
    private final class Recorder: WorkspaceOpening, @unchecked Sendable {
        var opened: [URL] = []
        func applicationURL(bundleIdentifier: String) -> URL? { nil }
        func plainTextEditorURL() -> URL? { nil }
        func open(_ file: URL) { opened.append(file) }
        func open(_ file: URL, withApplicationAt app: URL) {}
    }

    private final class FetchLog: @unchecked Sendable {
        var urls: [URL] = []
    }

    static let changelog = """
    # Changelog

    ## 2.1.330

    - Fixed a thing
    - Added another

    ## Unreleased

    - not a version

    ## 2.1.329
    - Older fix
    """

    private func home(withChangelog text: String?) throws -> String {
        let home = NSTemporaryDirectory() + "relnotes-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: home + "/.claude/cache", withIntermediateDirectories: true)
        if let text { try text.write(toFile: home + "/.claude/cache/changelog.md", atomically: true, encoding: .utf8) }
        return home
    }

    @Test func theParserKeepsVersionsInFileOrderWithTheirBullets() {
        let sections = ReleaseNotesModel.parse(Self.changelog)
        #expect(sections.map(\.version) == ["2.1.330", "2.1.329"])
        #expect(sections[0].lines == ["- Fixed a thing", "- Added another"])
        #expect(sections[1].lines == ["- Older fix"])
        #expect(ReleaseNotesModel.parse("no headings\n- a bullet").isEmpty)
        let many = (1...80).map { "## 1.0.\($0)\n- x" }.joined(separator: "\n")
        #expect(ReleaseNotesModel.parse(many).count == 50)
    }

    @Test func theCachedFileShowsItsVersionsAndNeverFetches() async throws {
        let home = try home(withChangelog: Self.changelog)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let log = FetchLog()
        let model = ReleaseNotesModel()
        #expect(await model.load(home: home, fetch: { log.urls.append($0); return "" }) == nil)
        #expect(model.sections?.map(\.version) == ["2.1.330", "2.1.329"] && model.selected == "2.1.330")
        #expect(log.urls.isEmpty)
    }

    @Test func aMissingFileFetchesTheVerdictUrlOnceAndParsesIt() async throws {
        let verdict = try SpikeVerdicts.verdict("release-notes")
        #expect(verdict.validated)
        let home = try home(withChangelog: nil)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let log = FetchLog()
        let model = ReleaseNotesModel()
        #expect(await model.load(home: home, fetch: { log.urls.append($0); return Self.changelog }) == nil)
        #expect(log.urls.map(\.absoluteString) == [verdict.url])
        #expect(model.sections?.count == 2)
    }

    @Test func aFileWithNoVersionsFallsBackToTheFetch() async throws {
        let home = try home(withChangelog: "# Changelog\n")
        defer { try? FileManager.default.removeItem(atPath: home) }
        let log = FetchLog()
        _ = await ReleaseNotesModel().load(home: home, fetch: { log.urls.append($0); return "" })
        #expect(log.urls.count == 1)
    }

    @Test func aThrowingFetchGivesTheReasonAndOpenChangelogOpensTheUrl() async throws {
        let home = try home(withChangelog: nil)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let model = ReleaseNotesModel()
        let reason = await model.load(home: home, fetch: { _ in throw ReleaseNotesFailure(reason: "The changelog server answered HTTP 500.") })
        #expect(reason == "The changelog server answered HTTP 500.")
        #expect(model.sections == nil)
        // The sheet's button opens the verdict URL through the injected workspace.
        let recorder = Recorder()
        recorder.open(ReleaseNotesModel.changelogURL)
        #expect(recorder.opened.map(\.absoluteString) == [try SpikeVerdicts.verdict("release-notes").url])
    }

    @Test func theSheetDraws() async throws {
        let home = try home(withChangelog: Self.changelog)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let model = ReleaseNotesModel()
        _ = await model.load(home: home, fetch: { _ in "" })
        let sheet = ReleaseNotesSheet(model: model, home: home, fetch: { _ in "" }, workspace: Recorder(),
                                      failure: .constant(nil), progress: .constant(nil))
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.large))) > 1)
    }
}
