import SwiftUI

/// The `/help` list (D-38): every routed name, every native sheet, and every command the session's init offers, each with what it does.
struct HelpSheet: View {
    struct Row: Equatable {
        let name: String
        let detail: String
    }

    static let typedAsIs = "sent to Claude as typed"

    /// One line per native sheet, which are not table rows.
    private static let nativeSummaries: [SlashMenu.Native: String] = [
        .permissions: "Manage allow/ask/deny rules",
        .resume: "Resume a past session",
        .login: "Sign in to your Claude account",
        .logout: "Sign out of your Claude account",
        .status: "Show version, model and account",
        .config: "Open Claude Code settings",
        .mcp: "List the session's MCP servers",
        .mobile: "QR code for the Claude mobile app",
        .help: "List every command and what it does",
    ]

    /// Sorted rows, one per name: a native sheet or table row keeps its summary, a note-only or terminal-only name its reason,
    /// any other init name is sent as typed. No per-command text is invented for init names (init carries none).
    static func rows(slashCommands: [String]) -> [Row] {
        var details: [String: String] = [:]
        for name in slashCommands { details[name] = typedAsIs }
        for name in SlashMenu.noteOnly { details[name] = "not available in headless sessions" }
        for (name, route) in SlashMenu.routes { details[name] = route.summary }
        for (native, summary) in nativeSummaries { details[native.rawValue] = summary }
        return details.map { Row(name: $0.key, detail: $0.value) }.sorted { $0.name < $1.name }
    }

    static func filtered(_ rows: [Row], by query: String) -> [Row] {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty ? rows : rows.filter { $0.name.lowercased().contains(query) || $0.detail.lowercased().contains(query) }
    }

    var slashCommands: [String] = []
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            TextField("Filter commands", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(Self.filtered(Self.rows(slashCommands: slashCommands), by: query), id: \.name) { row in
                        HStack(spacing: Space.md) {
                            Text("/" + row.name).kitType(.body).foregroundStyle(Ink.text)
                            Text(row.detail).kitType(.meta).foregroundStyle(Ink.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .textSelection(.enabled)
                    }
                }
            }
            .frame(maxHeight: Metric.resumeListMaxHeight)
        }
    }
}
