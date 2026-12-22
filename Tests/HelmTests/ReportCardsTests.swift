import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Helm

/// The report card has one button, Dismiss, and draws worker text as plain text (AC4, D-14, D-16).
@MainActor
struct ReportCardsTests {
    private static let width: CGFloat = 320

    private static func report(path: String? = "/work/app/config.yml") throws -> ProblemReport {
        var input: [String: Any] = ["kind": "missing file", "detail": "config.yml is not in the repo"]
        input["path"] = path
        let block: [String: Any] = ["type": "tool_use", "id": "toolu_card", "name": ProblemReport.toolName, "input": input]
        return try #require(ProblemReport(block: block))
    }

    private static func render<V: View>(_ view: V) throws -> NSBitmapImageRep {
        try RenderSupport.render(view.frame(width: width), .content(width: width))
    }

    @Test func dismissCallsBackOnceWithTheReportId() throws {
        var dismissed: [String] = []
        ReportCards(report: try Self.report(), onDismiss: { dismissed.append($0) }).dismiss()
        #expect(dismissed == ["toolu_card"])
    }

    @Test func theSourceHasOneButtonAndNoAnswerOrOpenPath() throws {
        let text = try String(contentsOfFile: ApprovePathScan.sources + "/ReportCards.swift", encoding: .utf8)
        let buttons = try NSRegularExpression(pattern: #"\bButton\s*[({]"#).numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
        #expect(buttons == 1)
        for token in ["Approve", "Deny", "onDecide", "onAnswer", "Link(", "NSWorkspace", "openURL", "fileURL", "JSONSerialization"] {
            #expect(!text.contains(token), "ReportCards.swift contains \(token)")
        }
    }

    @Test func theCardDrawsAndAPathAddsHeight() throws {
        let withPath = try Self.render(ReportCards(report: try Self.report(), onDismiss: { _ in }))
        let without = try Self.render(ReportCards(report: try Self.report(path: nil), onDismiss: { _ in }))
        #expect(RenderSupport.distinctColours(withPath) > 3)
        #expect(withPath.pixelsHigh > without.pixelsHigh)
    }

    @Test func theBorderIsNotTheWaitingColour() throws {
        let card = try Self.render(ReportCards(report: try Self.report(), onDismiss: { _ in }))
        let waiting = try Self.render(KitHoldCard(command: { Text(verbatim: "x") }, decision: { EmptyView() }))
        // Top edge, middle of the card: the stroke.
        let a = try #require(card.colorAt(x: card.pixelsWide / 2, y: 0))
        let b = try #require(waiting.colorAt(x: waiting.pixelsWide / 2, y: 0))
        #expect(a != b)
    }
}
