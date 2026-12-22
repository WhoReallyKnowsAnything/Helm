import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Helm

/// The report card shows on the reporting worker's node, queues behind a hold, and goes when dismissed (AC1, AC4, D-15).
@MainActor
struct ReportTreeTests {
    private static let now = Date(timeIntervalSince1970: 1_700_000_000)
    private static let size = CGSize(width: 1100, height: 720)

    private static var fold: SessionStatusFold {
        get throws {
            var fold = SessionStatusFold()
            fold.feed(Array(try ConversationFixtures.lines("report-problem").prefix(1)))
            return fold
        }
    }

    private static let hold = GateHold(id: "h1", label: "alpha", hash: String(repeating: "a", count: 64), epoch: 100,
                                       state: .live, command: "Bash: git push origin main")

    /// The tree as `ScreenRenderTests.tree` builds it, reduced to one worker row `alpha`. The row is done: a running
    /// row pulses, so two draws of the same tree would differ.
    private static func png(fold: SessionStatusFold, dismissed: Set<String> = [], holds: [GateHold] = []) throws -> Data {
        let row = WorkerRow(agentId: "alpha", status: "done", taskTitle: "Add the export", lastEvent: nil)
        let tree = WorkerTreeView(
            orchestratorTitle: "project-one", session: "orch-7f3a", project: "/fixture/report-tree",
            log: ["alpha": .init(fold: fold, modified: now)], now: now, nodeInfo: [:],
            result: .loaded(WorkerState(rows: [row], dependencies: [], missing: [])), failure: nil,
            holds: holds, blockCover: BlockCover(), holdFailure: nil,
            card: { HoldStore.Card(command: $0.command, stateLine: nil, outcome: nil, showsButtons: true, enabled: true) },
            onDecide: { _, _ in }, retry: {}, onNodeTap: { _ in },
            dismissedReports: dismissed)
        return try #require(RenderSupport.render(tree, .fixed(size)).representation(using: .png, properties: [:]))
    }

    @Test func aReportDrawsACardAndDismissingItRestoresTheEmptyTree() throws {
        let empty = try Self.png(fold: SessionStatusFold())
        #expect(try Self.png(fold: Self.fold) != empty)
        #expect(try Self.png(fold: Self.fold, dismissed: ["toolu_rep_1"]) == empty)
    }

    @Test func aReportQueuesBehindAHoldAndShowsTheNoteUntilDismissed() throws {
        let holdAlone = try Self.png(fold: SessionStatusFold(), holds: [Self.hold])
        #expect(try Self.png(fold: Self.fold, holds: [Self.hold]) != holdAlone)
        #expect(try Self.png(fold: Self.fold, dismissed: ["toolu_rep_1"], holds: [Self.hold]) == holdAlone)
    }
}
