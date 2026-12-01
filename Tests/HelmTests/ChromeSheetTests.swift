import Foundation
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct ChromeSheetTests {
    private final class Calls {
        var made: [(String?, [String], RelaunchNote?)] = []
        var requests: [(ControlLineWriter.Subtype, [String: Any])] = []
    }

    /// The error text of the recorded `get_chrome_browsers` answer in `spike-group-a.jsonl`.
    private func recordedError() throws -> String {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-group-a.jsonl")
        let line = try #require(String(contentsOf: file, encoding: .utf8).split(separator: "\n").first { $0.contains("get_chrome_browsers") })
        let root = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let response = try #require((root["response"] as? [String: Any])?["response"] as? [String: Any])
        return try #require(response["error"] as? String)
    }

    /// The recorded answer holds no browsers (only an error), so the success body is synthetic.
    private let twoBrowsers = AppAction.ControlAnswer(body: #"{"browsers":[{"name":"Browser One","kind":"a"},{"name":"Browser Two","kind":"b"}]}"#)

    @Test func openingSendsExactlyOneGetChromeBrowsersAndDrawsOneRowPerBrowser() async throws {
        #expect(try SpikeVerdicts.verdict("chrome").validated)
        let calls = Calls()
        let listing = await ChromeSheet.load(call: { subtype, fields in calls.requests.append((subtype, fields)); return self.twoBrowsers })
        #expect(calls.requests.count == 1 && calls.requests[0].0 == .getChromeBrowsers && calls.requests[0].1.isEmpty)
        guard case .browsers(let rows) = listing else { Issue.record("no rows: \(listing)"); return }
        #expect(rows.map(\.label) == ["a · Browser One", "b · Browser Two"])
    }

    @Test func aListOfStringsAndNoAnswerAndAnEmptyBodyAreHandled() {
        #expect(ChromeSheet.labels(in: #"["One","Two",""]"#) == ["One", "Two"])
        #expect(ChromeSheet.listing(nil) == .unavailable(AppAction.noAnswerMessage))
        for body in ["{}", "not json", #"{"browsers":[]}"#] {
            #expect(ChromeSheet.listing(AppAction.ControlAnswer(body: body)) == .unavailable("Claude Code reported no browsers"), "\(body)")
        }
        let many = "{\"browsers\":[" + (0..<50).map { "\"b\($0)\"" }.joined(separator: ",") + "]}"
        #expect(ChromeSheet.labels(in: many).count == ChromeSheet.maxRows)
    }

    @Test func theRecordedErrorAnswerDrawsItsReason() async throws {
        let error = try recordedError()
        let listing = await ChromeSheet.load(call: { _, _ in AppAction.ControlAnswer(error: error) })
        #expect(listing == .unavailable(error))
    }

    @Test func connectRelaunchesOnTheSessionIdWithExactlyTheChromeFlag() async throws {
        #expect(ProjectLauncher.chromeFlag == "--chrome")
        let calls = Calls()
        let failure = await ChromeSheet.connect(sessionId: "s1", relaunch: { id, flags, note in calls.made.append((id, flags, note)) })
        #expect(failure == nil)
        #expect(calls.made.count == 1 && calls.made[0].0 == "s1" && calls.made[0].1 == ["--chrome"] && calls.made[0].2?.message.isEmpty == false)
    }

    @Test func connectWithNoSessionIdOrAFailingRelaunchSetsTheFailureLine() async {
        struct Boom: LocalizedError { var errorDescription: String? { "boom" } }
        let calls = Calls()
        for id in [nil, ""] as [String?] {
            #expect(await ChromeSheet.connect(sessionId: id, relaunch: { i, f, n in calls.made.append((i, f, n)) }) != nil)
        }
        #expect(calls.made.isEmpty)
        #expect(await ChromeSheet.connect(sessionId: "s1", relaunch: { _, _, _ in throw Boom() }) == "boom")
    }

    @Test func everyListingDrawsMoreThanOneColourWithAndWithoutRelaunch() throws {
        let listings: [ChromeSheet.Listing] = [.browsers([.init(id: 0, label: "Browser One"), .init(id: 1, label: "Browser Two")]), .unavailable("not connected")]
        for listing in listings {
            for relaunch in [nil, { _, _, _ in }] as [ChromeSheet.Relaunch?] {
                let sheet = ChromeSheet(call: { _, _ in nil }, sessionId: "s1", relaunch: relaunch, failure: .constant(nil), progress: .constant(nil),
                                        onDone: {}, listing: listing)
                let rep = try RenderSupport.render(sheet, .content(width: SheetWidth.medium))
                #expect(RenderSupport.distinctColours(rep) > 1, "\(listing) \(relaunch == nil)")
            }
        }
    }
}
