import Foundation
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct IdeSheetTests {
    private final class Calls {
        var made: [(String?, [String], RelaunchNote?)] = []
    }

    private func makeHome(locks: [String: String]) throws -> String {
        let home = NSTemporaryDirectory() + "ide-sheet-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: home + "/.claude/ide", withIntermediateDirectories: true)
        for (name, text) in locks { try text.write(toFile: home + "/.claude/ide/" + name, atomically: true, encoding: .utf8) }
        return home
    }

    private func lock(_ name: String, pid: Int) -> String {
        "{\"ideName\":\"\(name)\",\"workspaceFolders\":[\"/tmp/proj-a\"],\"pid\":\(pid),\"authToken\":\"token-must-not-appear\"}"
    }

    @Test func twoLockFilesGiveTwoRowsAndNoLockFilesGiveNone() async throws {
        let home = try makeHome(locks: ["1.lock": lock("Alpha IDE", pid: 1), "2.lock": lock("Beta IDE", pid: 2)])
        defer { try? FileManager.default.removeItem(atPath: home) }
        let rows = await IdeSheet.load(home: home, isAlive: { $0 == 2 })
        #expect(rows.map(\.name) == ["Beta IDE", "Alpha IDE"])
        let empty = try makeHome(locks: [:])
        defer { try? FileManager.default.removeItem(atPath: empty) }
        #expect(await IdeSheet.load(home: empty).isEmpty)
    }

    @Test func connectRelaunchesOnTheSessionIdWithExactlyTheIdeFlag() async throws {
        #expect(try SpikeVerdicts.verdict("ide").validated)
        #expect(try VerdictFile.command("ide") == ["claude", "--ide"])
        let calls = Calls()
        let failure = await IdeSheet.connect(sessionId: "s1", relaunch: { id, flags, note in calls.made.append((id, flags, note)) })
        #expect(failure == nil)
        #expect(calls.made.count == 1 && calls.made[0].0 == "s1" && calls.made[0].1 == ["--ide"] && calls.made[0].2?.message.isEmpty == false)
    }

    @Test func connectWithNoSessionIdOrAFailingRelaunchSetsTheFailureLine() async {
        struct Boom: LocalizedError { var errorDescription: String? { "boom" } }
        let calls = Calls()
        for id in [nil, ""] as [String?] {
            #expect(await IdeSheet.connect(sessionId: id, relaunch: { i, f, n in calls.made.append((i, f, n)) }) != nil)
        }
        #expect(calls.made.isEmpty)
        #expect(await IdeSheet.connect(sessionId: "s1", relaunch: { _, _, _ in throw Boom() }) == "boom")
    }

    @Test func rowsNoticeAndWorkerNoteEachDrawMoreThanOneColour() throws {
        let live = IdeConnection(id: "1", name: "Alpha IDE", folders: ["/tmp/proj-a"], pid: 1, isAlive: true)
        let dead = IdeConnection(id: "2", name: "Beta IDE", folders: [], pid: 2, isAlive: false)
        for rows in [[live, dead], []] {
            for relaunch in [nil, { _, _, _ in }] as [IdeSheet.Relaunch?] {
                let sheet = IdeSheet(home: "/tmp", sessionId: "s1", relaunch: relaunch, failure: .constant(nil), progress: .constant(nil),
                                     onDone: {}, rows: rows)
                let rep = try RenderSupport.render(sheet, .content(width: SheetWidth.medium))
                #expect(RenderSupport.distinctColours(rep) > 1, "\(rows.count) \(relaunch == nil)")
            }
        }
    }
}
