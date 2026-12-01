import SwiftUI
import Testing
@testable import Helm

@MainActor
struct StatuslineSheetTests {
    @Test func aMissingStatusLineIsWrittenWhole() throws {
        let file = try SettingsFileWriterTests.tempCopy()
        let before = SettingsFileWriterTests.bytes(file)
        #expect(StatuslineSheet.save("~/bin/line.sh", in: file) == nil)
        #expect(SettingsFileWriterTests.onlyInserted(
            before, SettingsFileWriterTests.bytes(file), ",\n  \"statusLine\": {\"type\": \"command\", \"command\": \"~/bin/line.sh\"}"))
        #expect(SettingsFileWriterTests.json(file) != nil)
        #expect(SettingsFileWriterTests.mode(file) == 0o600)
    }

    @Test func anExistingCommandChangesOnlyItself() throws {
        let file = try SettingsFileWriterTests.tempCopy(#"{"statusLine": {"type": "command", "command": "old", "padding": 0}}"#)
        let before = SettingsFileWriterTests.bytes(file)
        #expect(StatuslineSheet.save("new", in: file) == nil)
        let after = SettingsFileWriterTests.bytes(file)
        #expect(SettingsFileWriterTests.onlyOneSpanChanged(before, after, from: "\"command\": \"old\"", to: "\"command\": \"new\""))
        #expect((SettingsFileWriterTests.json(file)?["statusLine"] as? [String: Any])?["padding"] as? Int == 0)
    }

    @Test func theModeIsKept() throws {
        let file = try SettingsFileWriterTests.tempCopy()
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file)
        #expect(StatuslineSheet.save("x", in: file) == nil)
        #expect(SettingsFileWriterTests.mode(file) == 0o640)
    }

    @Test func badInputIsRefusedAndTheFileIsUntouched() throws {
        let other = #"{"statusLine": {"type": "other", "command": "c"}}"#
        for (text, content) in [("", nil), ("a\nb", nil), ("x", other), ("x", "not json")] as [(String, String?)] {
            let file = try SettingsFileWriterTests.tempCopy(content)
            let before = SettingsFileWriterTests.bytes(file)
            #expect(StatuslineSheet.save(text, in: file) != nil, "\(text) \(content ?? "")")
            #expect(SettingsFileWriterTests.bytes(file) == before)
        }
    }

    @Test func theSheetDraws() throws {
        let sheet = StatuslineSheet(cwd: "", home: NSTemporaryDirectory() + "sl-" + UUID().uuidString, failure: .constant(nil))
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.medium))) > 1)
    }
}
