import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Helm

/// Lays a card out in a hosting view and reads the frames of its title and command text (`CardTextFrames`), in one space.
@MainActor
enum CardFrames {
    private final class Box { var frames: [String: CGRect] = [:] }

    static func frames(_ view: some View) -> [String: CGRect] {
        let box = Box()
        let width = TreeLayout.nodeSize.width
        let root = view.frame(width: width).onPreferenceChange(CardTextFrames.self) { box.frames = $0 }
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 10)
        host.layoutSubtreeIfNeeded()
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return box.frames
    }

    /// SwiftUI's y grows downwards, so "above" is the title's maxY at or over the command's minY.
    static func expectTitleAboveCommand(_ view: some View) throws {
        let found = frames(view)
        let title = try #require(found[HoldCommandText.titleID])
        let command = try #require(found[HoldCommandText.commandID])
        #expect(title.height > 0 && command.height > 0)
        #expect(title.maxY <= command.minY, "title \(title) is not above command \(command)")
    }

    static func expectNoTitleRow(_ view: some View) throws {
        let found = frames(view)
        #expect(found[HoldCommandText.titleID] == nil)
        #expect(found[HoldCommandText.commandID] != nil)
    }
}

/// The hold cards are one shared view: the tree and the terminal screen draw the same Approve and Deny, and both reach
/// `HoldStore.decide` through it (plan 12). What `decide` does is proved by the HoldStore click tests.
@MainActor
struct HoldCardsTests {
    private final class Calls {
        var decided: [String] = []
    }

    private static let hold = GateHold(id: "h1", label: "bravo", hash: String(repeating: "a", count: 64), epoch: 100, state: .live,
                                       command: "Bash: git push origin main")

    @Test func approveAndDenyCallOnDecideOnceEachWithTheHoldKeyAndTheChoice() {
        let calls = Calls()
        let cards = HoldCards(
            holds: [Self.hold],
            card: { HoldStore.Card(command: $0.command, stateLine: nil, outcome: nil, showsButtons: true, enabled: true) },
            onDecide: { key, choice in calls.decided.append("\(key) \(choice.rawValue)") })
        cards.press(Self.hold, .allow)
        #expect(calls.decided == ["\(Self.hold.key) allow"])
        cards.press(Self.hold, .deny)
        #expect(calls.decided == ["\(Self.hold.key) allow", "\(Self.hold.key) deny"])
    }

    /// One synchronous render of a card at the default node width, as PNG bytes, to compare two draws.
    private func cardPNG(onScreen: Bool) throws -> Data {
        let cards = HoldCards(
            holds: [Self.hold],
            card: { HoldStore.Card(command: $0.command, stateLine: nil, outcome: nil, showsButtons: true, enabled: true) },
            onDecide: { _, _ in }, onScreen: onScreen)
        let size = TreeLayout.nodeSize
        let rep = try RenderSupport.render(cards.frame(width: size.width), .content(width: size.width))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func aCardThatIsNotOnScreenDrawsApproveDimmed() throws {
        #expect(try cardPNG(onScreen: false) != cardPNG(onScreen: true))
    }

    @Test func anEnabledCardOnScreenDrawsTheSameTwice() throws {
        #expect(try cardPNG(onScreen: true) == cardPNG(onScreen: true))
    }

    private static let titled = GateHold(id: "h2", label: "bravo", hash: String(repeating: "a", count: 64), epoch: 100, state: .live,
                                         command: "Bash: gh pr create --title x")

    @Test func theLabelCarriesTheTitleAndIsTodaysStringWithout() {
        #expect(HoldCards.decideLabel("Approve", hold: Self.titled).contains("PR: x"))
        #expect(HoldCards.decideLabel("Deny", hold: Self.titled).contains("PR: x"))
        let plain = GateHold(id: "h3", label: "bravo", hash: String(repeating: "a", count: 64), epoch: 100, state: .live,
                             command: "Bash: ls -la")
        #expect(plain.title == nil)
        #expect(HoldCards.decideLabel("Approve", hold: plain) == "Approve bravo: Bash: ls -la")
    }

    private func textPNG(title: String?) throws -> Data {
        let view = HoldCommandText(text: "Bash: x", title: title)
        let rep = try RenderSupport.render(view.frame(width: TreeLayout.nodeSize.width), .content(width: TreeLayout.nodeSize.width))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func aTitleChangesTheDrawAndNoTitleDrawsTheSameTwice() throws {
        #expect(try textPNG(title: "PR: x") != textPNG(title: nil))
        #expect(try textPNG(title: nil) == textPNG(title: nil))
    }

    @Test func aHoldCardsTitleSitsAboveItsCommandAndAnUntitledCardHasNoTitleRow() throws {
        let titled = HoldCards(holds: [Self.titled], card: { HoldStore.Card(command: $0.command, stateLine: nil, outcome: nil, showsButtons: true, enabled: true) },
                               onDecide: { _, _ in })
        try CardFrames.expectTitleAboveCommand(titled)
        let plain = GateHold(id: "h4", label: "bravo", hash: String(repeating: "a", count: 64), epoch: 100, state: .live, command: "Bash: ls -la")
        let untitled = HoldCards(holds: [plain], card: { HoldStore.Card(command: $0.command, stateLine: nil, outcome: nil, showsButtons: true, enabled: true) },
                                 onDecide: { _, _ in })
        try CardFrames.expectNoTitleRow(untitled)
    }

    private static let longOp = "Bash: " + String(repeating: "git push origin main --force-with-lease ", count: 30)

    @Test func noShowAllOrShowLessControlRemains() throws {
        let text = try source("HoldCards.swift")
        #expect(!text.contains("ShowAllButton"))
        #expect(!text.contains("Show All"))
        #expect(!text.contains("Show Less"))
        #expect(!text.contains("showAllID"))
        #expect(!text.contains("card-showall"))
    }

    @Test func aTapOnTheCommandLineExpandsAndCollapsesIt() throws {
        let model = CardExpansion()
        #expect(!model.expanded)
        HoldCommandText.toggle(model)
        #expect(model.expanded)
        HoldCommandText.toggle(model)
        #expect(!model.expanded)
    }

    @Test func theCommandLineIsTheToggleButtonForVoiceOverAndThePointer() throws {
        let text = try source("HoldCards.swift")
        #expect(text.contains(".pointerStyle(.link)"))
        #expect(text.contains(#".accessibilityLabel(expanded ? "Collapse command" : "Expand command")"#))
    }

    @Test func aCutLineShowsTheShortTextAndTheExpandedLineShowsTheWholeOp() throws {
        let model = CardExpansion()
        let short = HoldCommandText(text: "Bash: git push", fullText: Self.longOp, model: model)
        let closed = CardFrames.frames(short)
        #expect(closed[HoldCommandText.commandID] != nil)
        model.expanded = true
        let open = CardFrames.frames(short)
        #expect(open[HoldCommandText.commandID] == nil)
    }

    @Test func aLineThatFitsStaysPlainTextAndTakesNoTap() throws {
        let model = CardExpansion()
        let text = try source("HoldCards.swift")
        #expect(text.contains("if isCut {"))
        let frames = CardFrames.frames(HoldCommandText(text: "Bash: ls", model: model))
        #expect(frames[HoldCommandText.commandID] != nil)
        #expect(!model.expanded)
    }

    /// Source scan, in the style of `NoApprovePathTests`: one view builds the buttons and calls `onDecide`.
    private func source(_ name: String) throws -> String {
        try String(contentsOfFile: ApprovePathScan.sources + "/" + name, encoding: .utf8)
    }

    private func count(_ token: String, in text: String) -> Int { text.components(separatedBy: token).count - 1 }

    @Test func onlyHoldCardsCallsOnDecide() throws {
        let walker = try #require(FileManager.default.enumerator(atPath: ApprovePathScan.sources))
        var files: [String] = []
        for case let relative as String in walker where relative.hasSuffix(".swift") {
            if try String(contentsOfFile: ApprovePathScan.sources + "/" + relative, encoding: .utf8).contains("onDecide(") {
                files.append((relative as NSString).lastPathComponent)
            }
        }
        #expect(files == ["HoldCards.swift"])
    }

    @Test func theTreeAndTheTerminalUseTheSharedViewAndBuildNoDecisionButton() throws {
        for name in ["WorkerTreeView.swift", "ProjectHoldBar.swift"] {
            let text = try source(name)
            #expect(text.contains("HoldCards"), "\(name) does not use the shared view")
            for token in ["\"Approve\"", "\"Deny\"", ", .allow", ", .deny"] {
                #expect(!text.contains(token), "\(name) builds a decision button itself: \(token)")
            }
        }
    }

    @Test func contentViewPassesHoldsDecideWhereItBuildsTheTreeAndTheTerminalOnly() throws {
        let content = try source("ContentView.swift")
        #expect(count("onDecide: holds.decide", in: content) == 2)
        #expect(count("holds.decide", in: content) == 2)
        #expect(count("HoldCards(", in: content) == 0)
        let walker = try #require(FileManager.default.enumerator(atPath: ApprovePathScan.sources))
        for case let relative as String in walker where relative.hasSuffix(".swift") && !relative.hasSuffix("ContentView.swift") {
            let text = try String(contentsOfFile: ApprovePathScan.sources + "/" + relative, encoding: .utf8)
            #expect(!text.contains("holds.decide"), "\(relative) reaches HoldStore.decide")
        }
    }
}
