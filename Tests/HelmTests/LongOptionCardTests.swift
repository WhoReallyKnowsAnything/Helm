import AppKit
import SwiftUI
import Testing
@testable import Helm

/// A long option on a question card shows whole at the narrowest card width: the text wraps and the button grows.
@MainActor
struct LongOptionCardTests {
    private let width = TreeLayout.nodeSize.width
    private let label = String(repeating: "longlabel ", count: 12)
    private let detail = String(repeating: "longdescription ", count: 14)

    private func fittingHeight(_ view: some View) -> CGFloat {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 10)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    private func card(label: String, detail: String) throws -> some View {
        var fold = ControlRequests()
        fold.feed(#"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[]},"tool_use_id":"t1"}}"#)
        let entry = RequestStore.Entry(key: "k", nodeKey: "a", request: try #require(fold.pending.first), live: true)
        var binding = QuestionBinding()
        binding.questions = { _ in [.init(text: "Pick one", header: nil, options: [.init(label: label, description: detail)], multiSelect: false)] }
        let state = RequestStore.Card(command: "", stateLine: nil, outcome: nil, showsButtons: true, enabled: true)
        return VStack(alignment: .leading) { QuestionCard(entry: entry, state: state, binding: binding, onDecline: { _ in }) }
            .frame(width: width, alignment: .leading)
    }

    @Test func longOptionTextWrapsInFullAtTreeWidth() throws {
        let text = QuestionCard.optionText(.init(label: label, description: detail), selected: false)
        // The room the text has: the card padding and the button padding come off both sides.
        let inner = width - 4 * Space.sm
        let whole = fittingHeight(Text(text).kitType(.label).frame(width: inner, alignment: .leading).fixedSize(horizontal: false, vertical: true))
        let short = try fittingHeight(card(label: "Yes", detail: ""))
        let long = try fittingHeight(card(label: label, detail: detail))
        #expect(whole > 100)
        #expect(long - short >= whole - Metric.control - 1, "the card grows by the whole wrapped text: grew \(long - short), text \(whole)")
    }
}
