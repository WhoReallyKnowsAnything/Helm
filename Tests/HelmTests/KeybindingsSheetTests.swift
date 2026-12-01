import SwiftUI
import Testing
@testable import Helm

@MainActor
struct KeybindingsSheetTests {
    private final class Recorder: WorkspaceOpening {
        var opened: [URL] = []
        func applicationURL(bundleIdentifier: String) -> URL? { nil }
        func plainTextEditorURL() -> URL? { nil }
        func open(_ file: URL) { opened.append(file) }
        func open(_ file: URL, withApplicationAt app: URL) { opened.append(file) }
    }

    private func tempHome() throws -> String {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("kb-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: home + "/.claude", withIntermediateDirectories: true)
        return home
    }

    @Test func theListHoldsBackAndSave() {
        #expect(KeybindingsSheet.bindings.first { $0.name == "Back" }?.keys == "⌘[")
        #expect(KeybindingsSheet.bindings.first { $0.name == "Save" }?.keys == "⌘S")
    }

    @Test func theButtonOpensTheExistingFile() throws {
        let home = try tempHome()
        let file = home + "/.claude/keybindings.json"
        FileManager.default.createFile(atPath: file, contents: Data("{}".utf8))
        let recorder = Recorder()
        #expect(KeybindingsSheet.open(home: home, workspace: recorder))
        #expect(recorder.opened == [URL(fileURLWithPath: file)])
    }

    @Test func aMissingFileOpensNothingAndCreatesNothing() throws {
        let home = try tempHome()
        let recorder = Recorder()
        #expect(!KeybindingsSheet.open(home: home, workspace: recorder))
        #expect(recorder.opened.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: home + "/.claude/keybindings.json"))
    }

    @Test func theSheetDraws() throws {
        let sheet = KeybindingsSheet(home: try tempHome(), workspace: Recorder())
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.medium))) > 1)
    }
}
