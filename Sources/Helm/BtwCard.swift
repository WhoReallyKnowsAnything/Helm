import SwiftUI

/// The `/btw` answer card above the working line (D-66). It draws nothing when the folder's state is idle.
struct BtwCard: View {
    let state: BtwStore.State?
    let onDismiss: () -> Void

    /// The question line and the body under it; nil when idle. `isAnswer` marks the selectable answer area.
    static func rows(_ state: BtwStore.State?) -> (question: String, body: String, isAnswer: Bool)? {
        switch state {
        case nil: nil
        case .running(let question)?: (question, "asking…", false)
        case .answered(let question, let text)?: (question, text, true)
        case .failed(let question, let reason)?: (question, reason, false)
        }
    }

    var body: some View {
        if let rows = Self.rows(state) {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(verbatim: rows.question).kitType(.section).foregroundStyle(Ink.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if rows.isAnswer {
                    OutputArea(text: rows.body)
                } else {
                    Text(verbatim: rows.body).kitType(.meta).foregroundStyle(Ink.textSecondary)
                }
                if case .running? = state {} else {
                    HStack {
                        Spacer()
                        Button("Dismiss", action: onDismiss).buttonStyle(.kit)
                    }
                }
            }
            .padding(Space.md)
            .background(Ink.panel)
        }
    }
}
