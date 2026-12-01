import Foundation
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct TeleportSheetTests {
    private final class Recorder: WorkspaceOpening {
        var opened: [URL] = []
        func applicationURL(bundleIdentifier: String) -> URL? { nil }
        func plainTextEditorURL() -> URL? { nil }
        func open(_ file: URL) { opened.append(file) }
        func open(_ file: URL, withApplicationAt app: URL) {}
    }

    private final class Calls {
        var made: [(String?, [String], RelaunchNote?)] = []
    }

    @Test func aGoodIdRelaunchesWithExactlyTheTeleportFlagAndNoResumeId() async throws {
        #expect(try SpikeVerdicts.verdict("teleport").validated)
        let calls = Calls()
        let failure = await TeleportSheet.teleport(" abc_123 \n", relaunch: { id, flags, note in calls.made.append((id, flags, note)) })
        #expect(failure == nil)
        #expect(calls.made.count == 1 && calls.made[0].0 == nil && calls.made[0].1 == ["--teleport", "abc_123"])
        #expect(calls.made[0].2?.message.contains("abc_123") == true)
    }

    @Test func aMalformedIdRelaunchesNothingAndSetsTheFailureLine() async {
        let calls = Calls()
        for bad in ["x y", "-x", "", "   ", "a;b", "a\nb", "--teleport"] {
            let failure = await TeleportSheet.teleport(bad, relaunch: { id, flags, note in calls.made.append((id, flags, note)) })
            #expect(failure?.isEmpty == false, "\(bad)")
        }
        #expect(calls.made.isEmpty)
    }

    @Test func aFailingRelaunchShowsItsError() async {
        struct Boom: LocalizedError { var errorDescription: String? { "boom" } }
        #expect(await TeleportSheet.teleport("abc", relaunch: { _, _, _ in throw Boom() }) == "boom")
    }

    @Test func theVerdictSelectsTheIdFieldPathAndItsUrl() throws {
        let verdict = try SpikeVerdicts.verdict("teleport")
        // "no listing command for cloud sessions found": the id-field path, opening the recorded page.
        #expect(verdict.validated && TeleportSheet.cloudURL.absoluteString == verdict.url)
        #expect(try VerdictFile.command("teleport") == ["claude", "--teleport", "<id>"])
        let recorder = Recorder()
        TeleportSheet.openCloudPage(recorder)
        #expect(recorder.opened.map(\.absoluteString) == [verdict.url])
    }

    @Test func aWorkerShowsTheNoticeAndTheIdFieldSheetDrawsMoreThanOneColour() throws {
        for relaunch in [nil, { _, _, _ in }] as [TeleportSheet.Relaunch?] {
            let sheet = TeleportSheet(relaunch: relaunch, workspace: Recorder(), failure: .constant(nil), progress: .constant(nil), onDone: {}, id: "abc_123")
            let rep = try RenderSupport.render(sheet, .content(width: SheetWidth.medium))
            #expect(RenderSupport.distinctColours(rep) > 1, "\(relaunch == nil)")
        }
    }
}
