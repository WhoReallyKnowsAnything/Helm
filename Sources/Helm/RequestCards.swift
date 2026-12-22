import SwiftUI

/// The permission cards of one node (D-02). Same card, text and button parts as `HoldCards`, but its own view (D-05).
/// This is the only caller of the request store's `answer`.
struct RequestCards: View {
    let entries: [RequestStore.Entry]
    let card: (RequestStore.Entry) -> RequestStore.Card
    let onAnswer: (_ key: String, _ allow: Bool, _ source: RequestStore.DenySource) -> Void
    /// False when the cards are clipped by the canvas or covered by other cards: then Allow stays disabled.
    var onScreen = true
    /// The question side of the store. With the default, no request is a question and every card is the allow/deny card.
    var question = QuestionBinding.none
    /// `RequestStore.stamp`. A changed value makes SwiftUI run the body again.
    var stamp = 0
    /// "1 of N" when this card is the first of a stack (D-19), drawn above the decision row inside the card.
    var queueNote: String? = nil
    /// Called for Escape on a focused card (D-08): the bar passes the node's interrupt, the tree passes nil.
    var onEscape: (() -> Void)?

    /// What a click on Allow or Deny does. A test calls it without a click.
    func press(_ entry: RequestStore.Entry, allow: Bool) { onAnswer(entry.key, allow, .denyButton) }

    var body: some View {
        let firstKey = entries.first?.key
        return VStack(alignment: .leading, spacing: Space.sm) {
            ForEach(entries) { entry in
                let state = card(entry)
                let note = entry.key == firstKey ? queueNote : nil
                if question.questions(entry).isEmpty {
                    permissionCard(entry, state, note: note)
                } else {
                    QuestionCard(entry: entry, state: state, binding: question,
                                 onDecline: { key in
                                    if let confirm = question.onDecline { confirm(key) } else { onAnswer(key, false, .declineButton) }
                                 }, onScreen: onScreen, onEscape: onEscape, stamp: stamp, queueNote: note)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func permissionCard(_ entry: RequestStore.Entry, _ state: RequestStore.Card, note: String?) -> some View {
        let high = question.highlight(entry.key)
        return ApprovalCard(stateLine: state.stateLine, outcome: state.outcome, text: state.command,
                            title: entry.request.title, fullText: entry.request.text) {
            VStack(alignment: .leading, spacing: Space.sm) {
                if let note {
                    Text(note).kitType(.meta).foregroundStyle(Ink.muted)
                        .reportFrame(ApprovalCard<EmptyView>.queueNoteID)
                }
                if state.showsButtons {
                    KitButtonPair {
                        answerButton(Self.title("Allow", highlighted: high == 0), allow: true, entry: entry, enabled: state.enabled && onScreen)
                        answerButton(Self.title("Deny", highlighted: high == 1), allow: false, entry: entry, enabled: state.enabled)
                    }
                    .reportFrame(ApprovalCard<EmptyView>.buttonRowID)
                }
            }
        }
        .modifier(CardKeys(key: entry.key, binding: question, onEscape: onEscape))
    }

    /// The highlighted button carries a marker in its text, as an option row does.
    static func title(_ name: String, highlighted: Bool) -> String { highlighted ? "> \(name)" : name }

    /// Built from the key it is drawn with. Keys reach the store through `CardKeys`; a click answers as before.
    private func answerButton(_ title: String, allow: Bool, entry: RequestStore.Entry, enabled: Bool) -> some View {
        Button { press(entry, allow: allow) } label: { Text(title) }
            .buttonStyle(.kit)
            .disabled(!enabled)
            .accessibilityLabel(Self.answerLabel(allow: allow, request: entry.request))
    }

    /// With no title this is the label as it always was; a title goes after the tool name.
    static func answerLabel(allow: Bool, request: PermissionRequest) -> String {
        let base = "\(allow ? "Allow" : "Deny") \(request.toolName)"
        return request.title.map { "\(base): \($0)" } ?? base
    }
}
