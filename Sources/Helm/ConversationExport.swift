import Foundation

/// The plain-text form of a conversation for `/export` (D-40): the fallback when the session's own `export_conversation` does not answer.
enum ConversationExport {
    /// `you:` / `claude:` labels, one `tool <name>` line per call, status text as is; items split by a blank line. No Markdown rendering.
    static func text(_ items: [ConversationItem]) -> String {
        items.map { item in
            switch item {
            case .user(_, let text): "you: \(text)"
            case .assistant(_, let text, _): "claude: \(text)"
            case .tool(_, let name, _, _): "tool \(name)"
            case .status(_, let text): text
            }
        }.joined(separator: "\n\n")
    }

    /// `helm-conversation-2026-12-01.txt`
    static func defaultName(_ date: Date = Date()) -> String {
        "helm-conversation-" + date.formatted(.iso8601.year().month().day()) + ".txt"
    }
}
