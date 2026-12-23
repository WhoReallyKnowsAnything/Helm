import AppKit
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct ProjectCapControlTests {
    @Test(arguments: [
        ("20", 20.0), ("20.5", 20.5), ("20,50", 20.5), ("0.01", 0.01), (" 7 ", 7.0), ("1000000", 1_000_000.0),
    ])
    func aPositiveAmountWithAtMostTwoDecimalsParses(text: String, amount: Double) {
        #expect(ProjectCapControl.parse(text) == amount)
    }

    @Test(arguments: ["", "0", "0.00", "-5", "1e3", "1.234", "1,234", "abc", "5.", ".5", "1 2", "$5", "5;x"])
    func anythingElseIsNil(text: String) {
        #expect(ProjectCapControl.parse(text) == nil)
    }

    @Test func theButtonReadsCapOrCapWithTheAmount() {
        #expect(ProjectCapControl.title(for: nil) == "Cap")
        #expect(ProjectCapControl.title(for: 20) == "Cap $20.00")
    }

    private func png<V: View>(_ view: V) throws -> Data {
        try #require(RenderSupport.render(view, .content(width: 760)).representation(using: .png, properties: [:]))
    }

    private func bar(cap: Double?, action: ((Double) -> Void)?, failure: String? = nil) -> DispatchBar {
        DispatchBar(showsBack: true, showsActions: true, waiting: 2, running: 3,
                    onBack: {}, projectCapUsd: cap, onSetProjectCap: action, projectCapFailure: failure, onClose: {})
    }

    @Test func theBarRendersDifferentlyWithACapFailure() throws {
        #expect(try png(bar(cap: 20, action: { _ in }, failure: "database is locked")) != (try png(bar(cap: 20, action: { _ in }))))
    }

    @Test func theControlIsHiddenByDefaultAndDrawnWhenTheActionIsGiven() throws {
        let before = try png(DispatchBar(showsBack: true, showsActions: true, waiting: 2, running: 3, onBack: {}, onClose: {}))
        // A cap with no action to set one draws the same bar as no cap at all.
        #expect(try png(bar(cap: 20, action: nil)) == before)
        #expect(try png(bar(cap: nil, action: { _ in })) != before)
    }

    @Test func withTheControlOnTheBarRendersTheLabelAndTheButtonIsReachableByItsAccessibilityLabel() throws {
        try RenderSupport.write(bar(cap: 20, action: { _ in }), .content(width: 760), name: "project-cap-control")
        // The label is drawn: the amount in the title changes the bar.
        #expect(try png(bar(cap: 20, action: { _ in })) != (try png(bar(cap: nil, action: { _ in }))))
        // An offscreen hosting view builds no accessibility tree, so the label is checked in the source, as HoldCardsTests does.
        let text = try String(contentsOfFile: ApprovePathScan.sources + "/ProjectCapControl.swift", encoding: .utf8)
        #expect(text.contains(#".accessibilityLabel("Project cost cap")"#))
    }
}
