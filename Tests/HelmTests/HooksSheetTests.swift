import SwiftUI
import Testing
@testable import Helm

@MainActor
struct HooksSheetTests {
    private func fixtureJSON() throws -> [String: Any] {
        try #require(SettingsFileWriterTests.json(SettingsFileWriterTests.fixture.path))
    }

    private func recordedBody() throws -> String {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-group-a.jsonl")
        let line = try #require(String(contentsOf: file, encoding: .utf8).split(separator: "\n").first { $0.contains("\"get_hooks_listing\"") })
        let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let inner = try #require(((object["response"] as? [String: Any])?["response"] as? [String: Any])?["response"])
        return String(decoding: try JSONSerialization.data(withJSONObject: inner), as: UTF8.self)
    }

    @Test func theFixtureHasOneRow() throws {
        #expect(HooksSheet.rows(try fixtureJSON()) == [
            HooksSheet.Row(event: "PreToolUse", matcher: "Bash", type: "command", text: "echo \"model\": \"opus\" > /dev/null"),
        ])
        #expect(HooksSheet.rows([:]).isEmpty)
        #expect(HooksSheet.rows(["hooks": 3]).isEmpty)
    }

    @Test func urlAndPromptHooksShowTheirText() {
        let json: [String: Any] = ["hooks": ["Stop": [["hooks": [["type": "http", "url": "https://example.test/h"], ["type": "prompt", "prompt": "check"]]]]]]
        #expect(HooksSheet.rows(json).map(\.text) == ["https://example.test/h", "check"])
        #expect(HooksSheet.rows(json).map(\.matcher) == ["all", "all"])
    }

    @Test func aValidatedVerdictAsksTheSessionAndReadsTheRecordedShape() async throws {
        let verdict = try SpikeVerdicts.verdict("hooks")
        #expect(verdict.validated)
        let body = try recordedBody()
        let rows = await HooksSheet.session(asks: verdict.validated, query: { name in name == "get_hooks_listing" ? body : nil })
        #expect(rows == [])
        let listed = #"{"hooks":[{"event":"Stop","matcher":"x","type":"command","command":"c"}]}"#
        #expect(HooksSheet.sessionRows(listed) == [HooksSheet.Row(event: "Stop", matcher: "x", type: "command", text: "c")])
        #expect(HooksSheet.sessionRows("nope") == nil)
    }

    @Test func anInvalidatedVerdictNeverCallsTheQuery() async {
        var calls = 0
        let rows = await HooksSheet.session(asks: false, query: { _ in calls += 1; return nil })
        #expect(rows == nil && calls == 0)
    }

    @Test func theSheetDrawsAndWritesNothing() throws {
        let file = try SettingsFileWriterTests.tempCopy(name: "settings.json")
        let home = (file as NSString).deletingLastPathComponent + "/home"
        try FileManager.default.createDirectory(atPath: home + "/.claude", withIntermediateDirectories: true)
        try FileManager.default.moveItem(atPath: file, toPath: home + "/.claude/settings.json")
        let before = SettingsFileWriterTests.bytes(home + "/.claude/settings.json")
        let sheet = HooksSheet(cwd: "", home: home, asksSession: false, query: { _ in nil }, failure: .constant(nil), progress: .constant(nil))
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.large))) > 1)
        #expect(SettingsFileWriterTests.bytes(home + "/.claude/settings.json") == before)
    }
}
