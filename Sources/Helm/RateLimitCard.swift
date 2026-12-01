import SwiftUI

/// The card above the working line when the rate limit was hit (D-47): the ways to keep working, from what the event says.
struct RateLimitCard: View {
    struct Option: Equatable {
        let text: String
        /// Set for a row with a button that opens this page.
        let url: URL?
    }

    /// SPIKE.md row 21 (validated): the `upgrade` route's page.
    static let upgradeURL: URL? = {
        if case .link(let url)? = SlashMenu.routes["upgrade"]?.form { return url }
        return nil
    }()

    /// Empty once the reset time has passed; checked at draw time with no timer (shortcut: the card goes at the next redraw).
    static func options(_ notice: RateLimitNotice, now: Date) -> [Option] {
        if let reset = notice.resetsAt, reset <= now { return [] }
        var rows: [Option] = []
        if let reset = notice.resetsAt {
            rows.append(Option(text: "Limit resets at " + reset.formatted(date: .omitted, time: .shortened), url: nil))
        }
        rows.append(Option(text: "Upgrade plan", url: upgradeURL))
        return rows
    }

    let notice: RateLimitNotice
    var workspace: WorkspaceOpening = SystemWorkspace()
    let onDismiss: () -> Void

    var body: some View {
        let rows = Self.options(notice, now: Date())
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack {
                    Text("Rate limit reached").kitType(.section).foregroundStyle(Ink.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Dismiss", action: onDismiss).buttonStyle(.kit)
                }
                ForEach(rows, id: \.text) { row in
                    if let url = row.url {
                        Button(row.text) { workspace.open(url) }.buttonStyle(.kit)
                    } else {
                        Text(row.text).kitType(.meta).foregroundStyle(Ink.textSecondary)
                    }
                }
            }
            .padding(Space.md)
        }
    }
}
