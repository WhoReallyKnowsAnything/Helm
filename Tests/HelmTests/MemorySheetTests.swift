import SwiftUI
import Testing
@testable import Helm

@MainActor
struct MemorySheetTests {
    private final class Recorder: WorkspaceOpening {
        var opened: [URL] = []
        func applicationURL(bundleIdentifier: String) -> URL? { nil }
        func plainTextEditorURL() -> URL? { nil }
        func open(_ file: URL) { opened.append(file) }
        func open(_ file: URL, withApplicationAt app: URL) { opened.append(file) }
    }

    private func temp() throws -> (cwd: String, home: String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mem-\(UUID().uuidString)").path
        for sub in ["/cwd", "/home/user/.claude"] { try FileManager.default.createDirectory(atPath: root + sub, withIntermediateDirectories: true) }
        return (root + "/cwd", root + "/home/user")
    }

    @Test func theListingMarksPresentAndMissingFiles() throws {
        let (cwd, home) = try temp()
        for file in [cwd + "/CLAUDE.md", home + "/.claude/CLAUDE.md"] { FileManager.default.createFile(atPath: file, contents: Data()) }
        let listing = MemorySheet.listing(cwd: cwd, home: home)
        #expect(listing.files.filter(\.present).map(\.path) == [cwd + "/CLAUDE.md", home + "/.claude/CLAUDE.md"])
        #expect(listing.files.filter { !$0.present }.count == 2)
        let empty = MemorySheet.listing(cwd: "", home: home)
        #expect(empty.files.count == 1 && empty.note != nil)
    }

    @Test func memoryEntriesListMemoryFirstThenByName() throws {
        let (cwd, home) = try temp()
        let folder = home + "/.claude/projects/" + ResumeList.slug(cwd) + "/memory"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for name in ["b.md", "MEMORY.md", "a.txt"] { FileManager.default.createFile(atPath: folder + "/" + name, contents: Data()) }
        #expect(MemorySheet.listing(cwd: cwd, home: home).memories.map { ($0.path as NSString).lastPathComponent } == ["MEMORY.md", "b.md"])
    }

    @Test func openGivesTheWorkspaceExactlyThePickedFile() {
        let recorder = Recorder()
        let url = URL(fileURLWithPath: "/tmp/x/CLAUDE.md")
        MemorySheet.open(url, workspace: recorder)
        #expect(recorder.opened == [url])
    }

    @Test func theToggleWritesTrueThenFalseAndNothingElse() throws {
        let file = try SettingsFileWriterTests.tempCopy()
        let home = (file as NSString).deletingLastPathComponent + "/home"
        try FileManager.default.createDirectory(atPath: home + "/.claude", withIntermediateDirectories: true)
        let target = home + "/.claude/settings.json"
        try FileManager.default.moveItem(atPath: file, toPath: target)
        let before = SettingsFileWriterTests.bytes(target)
        #expect(MemorySheet.setAutoMemory(true, home: home) == nil)
        let on = SettingsFileWriterTests.bytes(target)
        #expect(SettingsFileWriterTests.onlyInserted(before, on, ",\n  \"autoMemoryEnabled\": true"))
        #expect(SettingsFileWriterTests.json(target)?["autoMemoryEnabled"] as? Bool == true)
        #expect(SettingsFileWriterTests.mode(target) == 0o600)
        #expect(MemorySheet.setAutoMemory(false, home: home) == nil)
        #expect(SettingsFileWriterTests.onlyOneSpanChanged(on, SettingsFileWriterTests.bytes(target), from: "true\n}", to: "false\n}"))
    }

    @Test func aValidatedVerdictListsTheRecordedFilesAndAnInvalidatedOneNeverAsks() async throws {
        #expect(try SpikeVerdicts.verdict("memory").validated)
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-group-a.jsonl")
        let line = try #require(String(contentsOf: file, encoding: .utf8).split(separator: "\n").first { $0.contains("\"get_memory_dialog\"") })
        let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let inner = try #require(((object["response"] as? [String: Any])?["response"] as? [String: Any])?["response"])
        let body = String(decoding: try JSONSerialization.data(withJSONObject: inner), as: UTF8.self)
        let files = try #require(await MemorySheet.session(asks: true, query: { _ in body }))
        #expect(files.map(\.present) == [true, false] && files.allSatisfy { $0.path.hasSuffix("CLAUDE.md") })
        var calls = 0
        let none = await MemorySheet.session(asks: false, query: { _ in calls += 1; return nil })
        #expect(none == nil && calls == 0)
    }

    @Test func theSheetDraws() throws {
        let (cwd, home) = try temp()
        let sheet = MemorySheet(cwd: cwd, home: home, asksSession: false, query: { _ in nil }, failure: .constant(nil), progress: .constant(nil))
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.medium))) > 1)
    }
}
