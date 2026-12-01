import SwiftUI
import Testing
@testable import Helm

@MainActor
struct SandboxSheetTests {
    @Test func aMissingKeyGetsOnlyTheInsertedMember() throws {
        let file = try SettingsFileWriterTests.tempCopy()
        let before = SettingsFileWriterTests.bytes(file)
        #expect(SandboxSheet.set(true, in: file) == nil)
        #expect(SettingsFileWriterTests.onlyInserted(before, SettingsFileWriterTests.bytes(file), ",\n  \"sandbox\": {\"enabled\": true}"))
        #expect(SandboxSheet.enabled(try #require(SettingsFileWriterTests.json(file))))
        #expect(SettingsFileWriterTests.mode(file) == 0o600)
    }

    @Test func anExistingFlagChangesOnlyItsValue() throws {
        let file = try SettingsFileWriterTests.tempCopy(#"{"sandbox": {"enabled": false, "network": {}}}"#)
        let before = SettingsFileWriterTests.bytes(file)
        #expect(SandboxSheet.set(true, in: file) == nil)
        #expect(SettingsFileWriterTests.onlyOneSpanChanged(before, SettingsFileWriterTests.bytes(file), from: "\"enabled\": false", to: "\"enabled\": true"))
        #expect(SettingsFileWriterTests.json(file) != nil)
    }

    @Test func theModeIsKept() throws {
        let file = try SettingsFileWriterTests.tempCopy()
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file)
        #expect(SandboxSheet.set(true, in: file) == nil)
        #expect(SettingsFileWriterTests.mode(file) == 0o640)
    }

    @Test func aFileThatIsNotAnObjectIsRefusedAndUntouched() throws {
        for text in ["[1, 2]", "not json"] {
            let file = try SettingsFileWriterTests.tempCopy(text)
            let before = SettingsFileWriterTests.bytes(file)
            #expect(SandboxSheet.set(true, in: file) != nil)
            #expect(SettingsFileWriterTests.bytes(file) == before)
        }
    }

    @Test func theToggleReadsOffForAbsentAndOnForTrue() {
        #expect(!SandboxSheet.enabled([:]))
        #expect(!SandboxSheet.enabled(["sandbox": 3]))
        #expect(SandboxSheet.enabled(["sandbox": ["enabled": true]]))
    }

    @Test func theSessionLineFollowsTheVerdict() async throws {
        #expect(try SpikeVerdicts.verdict("sandbox").validated)
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-group-a.jsonl")
        let line = try #require(String(contentsOf: file, encoding: .utf8).split(separator: "\n").first { $0.contains("\"get_sandbox_dialog\"") })
        let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let inner = try #require(((object["response"] as? [String: Any])?["response"] as? [String: Any])?["response"])
        let body = String(decoding: try JSONSerialization.data(withJSONObject: inner), as: UTF8.self)
        #expect(await SandboxSheet.session(asks: true, query: { _ in body }) == "off")
        var calls = 0
        #expect(await SandboxSheet.session(asks: false, query: { _ in calls += 1; return nil }) == nil)
        #expect(calls == 0)
    }

    @Test func theSheetDraws() throws {
        let sheet = SandboxSheet(cwd: "", home: NSTemporaryDirectory() + "sb-" + UUID().uuidString, asksSession: false,
                                 query: { _ in nil }, failure: .constant(nil), progress: .constant(nil))
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.medium))) > 1)
    }
}
