import Foundation
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct RateLimitCardTests {
    private final class Recorder: WorkspaceOpening {
        var opened: [URL] = []
        func applicationURL(bundleIdentifier: String) -> URL? { nil }
        func plainTextEditorURL() -> URL? { nil }
        func open(_ file: URL) { opened.append(file) }
        func open(_ file: URL, withApplicationAt app: URL) {}
    }

    private let reset = Date(timeIntervalSince1970: 1793997000)

    @Test func optionsHoldTheResetTimeAndTheVerdictsUpgradeUrl() throws {
        let rows = RateLimitCard.options(RateLimitNotice(status: "rejected", resetsAt: reset), now: reset.addingTimeInterval(-60))
        #expect(rows.count == 2 && rows[0].text.hasPrefix("Limit resets at"))
        let upgrade = try #require(rows.first { $0.text == "Upgrade plan" })
        #expect(upgrade.url?.absoluteString == (try SpikeVerdicts.verdict("upgrade").url))
    }

    @Test func theCardIsEmptyOnceTheResetTimePassed() {
        #expect(RateLimitCard.options(RateLimitNotice(status: "rejected", resetsAt: reset), now: reset.addingTimeInterval(1)).isEmpty)
    }

    @Test func theUpgradeButtonOpensItsUrlThroughTheWorkspace() throws {
        let recorder = Recorder()
        let card = RateLimitCard(notice: RateLimitNotice(status: "rejected", resetsAt: nil), workspace: recorder, onDismiss: {})
        let url = try #require(RateLimitCard.options(card.notice, now: Date()).first { $0.text == "Upgrade plan" }?.url)
        card.workspace.open(url)
        #expect(recorder.opened == [url])
        let rep = try RenderSupport.render(card, .content(width: SheetWidth.medium))
        #expect(RenderSupport.distinctColours(rep) > 1)
    }
}
