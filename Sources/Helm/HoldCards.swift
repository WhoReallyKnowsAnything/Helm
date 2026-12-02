import SwiftUI

/// The gate hold cards of one worker. The tree draws it under the node and the terminal screen draws it above the pane.
/// This is the only view that builds Approve and Deny and the only place that calls `onDecide`, so both surfaces share one decide path.
struct HoldCards: View {
    let holds: [GateHold]
    /// What a hold card shows and whether its buttons work, and the answer to a click. Both come from the hold store (D-06).
    let card: (GateHold) -> HoldStore.Card
    let onDecide: (_ key: String, _ choice: HoldChoice) -> Void
    /// False when the cards are clipped by the canvas or covered by other cards: then Approve stays disabled. The terminal
    /// draws the cards in the normal screen flow, so it leaves this at true.
    var onScreen = true

    /// What a click on Approve or Deny does. A test calls it without a click.
    func press(_ hold: GateHold, _ choice: HoldChoice) { onDecide(hold.key, choice) }

    /// Oldest hold first (D-13). The hold key is the identity, so a card keeps its place when another one goes.
    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ForEach(holds, id: \.key) { hold in
                let state = card(hold)
                let note = hold == holds.first ? queueNote : nil
                ApprovalCard(stateLine: state.stateLine, outcome: state.outcome, text: state.command, title: hold.title) {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        if let note {
                            Text(note).kitType(.meta).foregroundStyle(Ink.muted)
                                .reportFrame(ApprovalCard<EmptyView>.queueNoteID)
                        }
                        if state.showsButtons {
                            // The pair sits side by side when the card is wide enough, else stacked. A label never wraps.
                            KitButtonPair {
                                decideButton("Approve", .allow, hold: hold, enabled: state.enabled && onScreen)
                                decideButton("Deny", .deny, hold: hold, enabled: state.enabled)
                            }
                            .reportFrame(ApprovalCard<EmptyView>.buttonRowID)
                        }
                    }
                }
            }
        }
    }

    /// "1 of N" when this card is the first of a stack (D-19). Drawn inside the card above the decision row, so the
    /// next card's buttons never land under the spot just clicked when the note goes away with the second-to-last card.
    var queueNote: String? = nil

    /// Built from the hold key it is drawn with (D-06). No keyboard shortcut and no default action: with several holds
    /// on screen a shortcut could fire on the wrong one. Focus and the space key are the keyboard path.
    private func decideButton(_ title: String, _ choice: HoldChoice, hold: GateHold, enabled: Bool) -> some View {
        Button { press(hold, choice) } label: { Text(title) }
            .buttonStyle(.kit)
            .disabled(!enabled)
            .accessibilityLabel(Self.decideLabel(title, hold: hold))
    }

    /// With no title this is the label as it always was; a title goes after the hold label.
    static func decideLabel(_ name: String, hold: GateHold) -> String {
        guard let plain = hold.title else { return "\(name) \(hold.label): \(hold.command.prefix(60))" }
        return "\(name) \(hold.label): \(plain): \(hold.command.prefix(60))"
    }
}

/// The op text of one hold card (D-06). It is cut at `Metric.opTextLines` lines until "Show all" is pressed. The card measures the cut text
/// against the whole text to decide whether the button shows.
struct HoldCommandText: View {
    let text: String
    /// A plain-words line above the command, outside the cut. nil draws today's card.
    var title: String? = nil
    /// The whole op when `text` shows only one field of it. Show All draws this, and the button shows when it differs from `text`.
    var fullText: String? = nil
    /// Set by a card that draws Show All itself, below its decision buttons. nil: the button sits under the text, as on the screens.
    var model: CardExpansion?
    @State private var local = CardExpansion()
    private var m: CardExpansion { model ?? local }
    private var expanded: Bool { m.expanded }
    /// The expanded text's frame in the scroll box's space, so the box follows the text height.
    @State private var content: CGRect = .zero

    /// Identifiers the render tests use to find the title and the command text.
    static let titleID = "card-title"
    static let commandID = "card-command"
    private static let font = KitType.meta.font
    private static let space = "opScroll"
    private var isCut: Bool { m.heightsCut || (fullText.map { $0 != text } ?? false) }
    private var expandedText: String { fullText ?? text }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if let title {
                // Three lines at most, so a long title cannot push the buttons off the card.
                Text(title).kitType(.title).foregroundStyle(Ink.text)
                    .lineLimit(3).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .reportFrame(Self.titleID)
            }
            if expanded {
                ScrollView {
                    Text(expandedText).font(Self.font).foregroundStyle(Ink.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            GeometryReader { geo in
                                Color.clear.onChange(of: geo.frame(in: .named(Self.space)), initial: true) { _, frame in content = frame }
                            }
                        }
                }
                .coordinateSpace(name: Self.space)
                // Follows the text height up to the cap, so a short text leaves no blank space under it.
                .frame(height: content.height > 0 ? min(content.height, Metric.opTextMaxHeight) : Metric.opTextMaxHeight)
            } else {
                Text(text).font(Self.font).foregroundStyle(Ink.text)
                    .lineLimit(Metric.opTextLines).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .reportFrame(Self.commandID)
                    .help(text)
                    .heightReader { m.cutHeight = $0 }
                    .background(alignment: .topLeading) {
                        Text(text).font(Self.font).fixedSize(horizontal: false, vertical: true).hidden()
                            .heightReader { m.fullHeight = $0 }
                    }
            }
            if model == nil, isCut || expanded { ShowAllButton(model: m) }
        }
        .coordinateSpace(name: CardTextFrames.space)
        .onChange(of: expanded) { if !expanded { content = .zero } }
    }
}

/// Whether a hold card shows the whole op, and the two text heights that tell if the cut hides anything.
@Observable final class CardExpansion {
    var expanded = false
    var cutHeight: CGFloat = 0
    var fullHeight: CGFloat = 0
    var heightsCut: Bool { fullHeight > cutHeight + 0.5 }
}

/// Show All / Show Less: plain text in the font and ink of the card's state line, no chrome, and the swap does not animate.
struct ShowAllButton: View {
    let model: CardExpansion
    var body: some View {
        Button {
            var snap = Transaction()
            snap.disablesAnimations = true
            withTransaction(snap) { model.expanded.toggle() }
        } label: {
            Text(model.expanded ? "Show Less" : "Show All").kitType(.meta).foregroundStyle(Ink.muted)
        }
        .buttonStyle(.plain)
            .accessibilityLabel(model.expanded ? "Show less of the command" : "Show all of the command")
    }
}

/// The card of a gate hold or a permission request: title and op text, the caller's decision buttons, then Show All under them.
struct ApprovalCard<Decision: View>: View {
    var stateLine: String?
    var outcome: String?
    let text: String
    var title: String?
    /// The whole op when `text` shows only one field of it.
    var fullText: String?
    @ViewBuilder let decision: Decision
    @State private var model = CardExpansion()

    var body: some View {
        KitHoldCard(stateLine: stateLine, outcome: outcome) {
            HoldCommandText(text: text, title: title, fullText: fullText, model: model)
        } decision: {
            VStack(alignment: .leading, spacing: Space.md) {
                decision.reportFrame(Self.decisionID)
                if model.heightsCut || (fullText.map { $0 != text } ?? false) || model.expanded {
                    ShowAllButton(model: model).reportFrame(Self.showAllID)
                }
            }
        }
        .coordinateSpace(name: CardTextFrames.space)
    }

    /// Identifiers the render tests use to check Show All sits below the decision buttons.
    static var decisionID: String { "card-decision" }
    static var showAllID: String { "card-showall" }
    /// The decision buttons alone, without a queue note above them.
    static var buttonRowID: String { "card-buttons" }
    /// The "1 of N" note above the decision buttons.
    static var queueNoteID: String { "card-queue-note" }
}

/// The frames of the title and the command text in the card text's space. Nothing in the app reads it; a render test
/// reads it with `onPreferenceChange` to check the title sits above the command.
struct CardTextFrames: PreferenceKey {
    static let space = "cardText"
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

extension View {
    func reportFrame(_ id: String) -> some View {
        background { GeometryReader { geo in Color.clear.preference(key: CardTextFrames.self, value: [id: geo.frame(in: .named(CardTextFrames.space))]) } }
    }
}

extension View {
    func heightReader(_ report: @escaping (CGFloat) -> Void) -> some View {
        background { GeometryReader { geo in Color.clear.onChange(of: geo.size.height, initial: true) { _, height in report(height) } } }
    }
}
