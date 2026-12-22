import AppKit
import SwiftUI
import Testing
@testable import Helm

/// On a wide card a label that wraps to 2 lines grows its button, and a long question wraps whole (no ellipsis).
@MainActor
struct WideQuestionCardTests {
    private let width: CGFloat = 1300

    private func fittingHeight(_ view: some View, width: CGFloat) -> CGFloat {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 10)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    private func card(question: String, label: String, detail: String = "") throws -> some View {
        var fold = ControlRequests()
        fold.feed(#"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[]},"tool_use_id":"t1"}}"#)
        let entry = RequestStore.Entry(key: "k", nodeKey: "a", request: try #require(fold.pending.first), live: true)
        var binding = QuestionBinding()
        binding.questions = { _ in [.init(text: question, header: nil, options: [.init(label: label, description: detail)], multiSelect: false)] }
        let state = RequestStore.Card(command: "", stateLine: nil, outcome: nil, showsButtons: true, enabled: true)
        return RequestCards(entries: [entry], card: { _ in state }, onAnswer: { _, _, _ in }, question: binding)
            .frame(width: width, alignment: .leading)
    }

    /// Words sized so the text takes about 2 lines at the card's inner width.
    private func words(_ n: Int) -> String { (0..<n).map { _ in "word" }.joined(separator: " ") }

    @Test func twoLineLabelAndLongQuestionGrowTheCard() throws {
        let shortQ = "Pick one?"
        let longQ = words(300)
        let base = try fittingHeight(card(question: shortQ, label: "Yes"), width: width)
        let wrapped = try fittingHeight(card(question: shortQ, label: words(300)), width: width)
        let wholeLabel = fittingHeight(
            Text(QuestionCard.optionText(.init(label: words(300), description: ""), selected: false))
                .kitType(.label).frame(width: width - 4 * Space.sm, alignment: .leading).fixedSize(horizontal: false, vertical: true),
            width: width)
        #expect(wholeLabel > 2 * Metric.control - 2 * Space.xs)
        #expect(wrapped - base >= wholeLabel - Metric.control - 1, "label clipped: grew \(wrapped - base), text \(wholeLabel)")

        let longQuestion = try fittingHeight(card(question: longQ, label: "Yes"), width: width)
        let wholeQ = fittingHeight(
            Text(longQ).kitType(.meta).frame(width: width - 2 * Space.sm, alignment: .leading).fixedSize(horizontal: false, vertical: true),
            width: width)
        let shortText = fittingHeight(
            Text(shortQ).kitType(.meta).frame(width: width - 2 * Space.sm, alignment: .leading).fixedSize(horizontal: false, vertical: true),
            width: width)
        #expect(longQuestion - base >= wholeQ - shortText - 1, "question cut: grew \(longQuestion - base), text \(wholeQ - shortText)")
    }
}

/// The bar sits in a column with a greedy conversation (SessionScreen). A short window must not squeeze the card's text.
@MainActor
struct HoldBarSqueezeTests {
    final class Box { var height: CGFloat = 0 }

    private func bar() throws -> ProjectHoldBarView {
        var fold = ControlRequests()
        fold.feed(#"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[]},"tool_use_id":"t1"}}"#)
        let entry = RequestStore.Entry(key: "k", nodeKey: "a", request: try #require(fold.pending.first), live: true)
        var binding = QuestionBinding()
        let long = (0..<300).map { _ in "word" }.joined(separator: " ")
        binding.questions = { _ in [.init(text: long, header: nil, options: [.init(label: long, description: "")], multiSelect: false)] }
        let state = RequestStore.Card(command: "", stateLine: nil, outcome: nil, showsButtons: true, enabled: true)
        let model = try #require(ProjectHoldBar(holds: [], requests: [entry], root: false))
        return ProjectHoldBarView(bar: model, card: { _ in fatalError() }, onDecide: { _, _ in },
                                  requestCard: { _ in state }, questionBinding: binding)
    }

    private func barHeight(inWindowHeight h: CGFloat) throws -> CGFloat {
        let box = Box()
        let view = VStack(spacing: Space.none) {
            try! bar().background(GeometryReader { g in Color.clear.onAppear { box.height = g.size.height }.onChange(of: g.size.height) { box.height = $1 } })
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 1300, height: h)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        return box.height
    }

    @Test func shortWindowDoesNotSqueezeTheBar() throws {
        let roomy = try barHeight(inWindowHeight: 5000)
        let short = try barHeight(inWindowHeight: 250)
        #expect(roomy > 100)
        #expect(short >= roomy - 1, "bar squeezed: \(short) of \(roomy)")
    }
}
