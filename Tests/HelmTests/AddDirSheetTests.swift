import SwiftUI
import Testing
@testable import Helm

@MainActor
struct AddDirSheetTests {
    private func folder() throws -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("adddir-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    private final class Counter {
        var ids: [String] = []
    }

    @Test func addingWritesOnlyTheListAndRelaunchesOnce() async throws {
        let file = try SettingsFileWriterTests.tempCopy()
        let dir = try folder()
        let before = SettingsFileWriterTests.bytes(file)
        let counter = Counter()
        let outcome = await AddDirSheet.apply(dir, to: file, sessionId: "s1", relaunch: { counter.ids.append($0) })
        #expect(outcome == AddDirSheet.Outcome(restarted: true) && counter.ids == ["s1"])
        let after = SettingsFileWriterTests.bytes(file)
        #expect(SettingsFileWriterTests.onlyInserted(before, after, ",\n    \"additionalDirectories\": [\"\(dir)\"]"))
        #expect(SettingsFileWriterTests.mode(file) == 0o600)
        #expect(AddDirSheet.directories(try #require(SettingsFileWriterTests.json(file))) == [dir])
        // Again: refused, byte-identical, no relaunch.
        let again = await AddDirSheet.apply(dir, to: file, sessionId: "s1", relaunch: { counter.ids.append($0) })
        #expect(again.failure != nil && counter.ids == ["s1"] && SettingsFileWriterTests.bytes(file) == after)
        // The writer removes the element, not the list it created: only `[]` stays behind.
        #expect(SettingsFileWriter.removeRule(dir, from: "additionalDirectories", in: file) == nil)
        #expect(SettingsFileWriterTests.onlyInserted(before, SettingsFileWriterTests.bytes(file), ",\n    \"additionalDirectories\": []"))
        #expect(AddDirSheet.directories(try #require(SettingsFileWriterTests.json(file))).isEmpty)
    }

    @Test func refusalsLeaveTheFileAndNeverRelaunch() async throws {
        let counter = Counter()
        let dir = try folder()
        for (path, content) in [(dir + "/missing", nil), (dir, "not json")] as [(String, String?)] {
            let file = try SettingsFileWriterTests.tempCopy(content)
            let before = SettingsFileWriterTests.bytes(file)
            let outcome = await AddDirSheet.apply(path, to: file, sessionId: "s1", relaunch: { counter.ids.append($0) })
            #expect(outcome.failure != nil && SettingsFileWriterTests.bytes(file) == before)
        }
        #expect(counter.ids.isEmpty)
    }

    @Test func noSessionIdOrNoRelaunchSavesOnly() async throws {
        let counter = Counter()
        let dir = try folder()
        let withoutId = await AddDirSheet.apply(dir, to: try SettingsFileWriterTests.tempCopy(), sessionId: nil, relaunch: { counter.ids.append($0) })
        let withoutRelaunch = await AddDirSheet.apply(dir, to: try SettingsFileWriterTests.tempCopy(), sessionId: "s1", relaunch: nil)
        #expect(withoutId.notice != nil && withoutRelaunch.notice != nil && counter.ids.isEmpty)
    }

    @Test func theSheetDrawsWithoutOpeningThePicker() throws {
        var opened = false
        let sheet = AddDirSheet(cwd: "", home: NSTemporaryDirectory() + "ad-" + UUID().uuidString, sessionId: nil, relaunch: nil,
                                pickFolder: { opened = true; return nil }, failure: .constant(nil), progress: .constant(nil), onDone: {})
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.medium))) > 1)
        #expect(!opened)
    }
}
