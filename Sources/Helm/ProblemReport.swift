import Foundation

/// One problem a worker reported by calling the report tool (D-05). Built from a `tool_use` block the session fold has
/// already parsed, so this file reads no raw line (NFR-03, D-04). The model wrote every field, so each is cut and shown
/// as plain escaped text (D-16); the path is never opened or resolved.
struct ProblemReport: Equatable {
    /// The three kinds the report tool accepts. Plan 1's launch flags and node script carry the same words.
    enum Kind: String, CaseIterable {
        case missingFile = "missing file"
        case badCredential = "bad credential"
        case silentToolFailure = "silent tool failure"
    }

    /// The report tool as Claude Code names it: `mcp__<server>__<tool>`.
    static let toolName = "mcp__helm-report__report_problem"
    /// Detail and path are cut to this many Unicode scalars, as the tool itself cuts them.
    private static let maxScalars = 500

    /// The `tool_use` id: one report per id.
    let id: String
    let kind: Kind
    let detail: String
    let path: String?

    /// nil unless the block is a well-formed call: right tool, an id, a kind from the closed list (case-sensitive) and a
    /// detail that is not blank.
    init?(block: [String: Any]) {
        guard block["type"] as? String == "tool_use", block["name"] as? String == Self.toolName,
              let id = block["id"] as? String, !id.isEmpty,
              let input = block["input"] as? [String: Any],
              let kind = (input["kind"] as? String).flatMap(Kind.init(rawValue:)),
              let detail = input["detail"] as? String,
              !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.id = id
        self.kind = kind
        self.detail = Self.shown(detail)
        self.path = (input["path"] as? String).flatMap { $0.isEmpty ? nil : Self.shown($0) }
    }

    private static func shown(_ raw: String) -> String {
        var text = String.UnicodeScalarView()
        text.append(contentsOf: raw.unicodeScalars.prefix(maxScalars))
        return GateHold.displayText(String(text))
    }

    /// One node's reports in folded order, less the ones the user dismissed. Empty for a node with no entry.
    static func visible(in log: [String: SessionStatusStore.Entry], node: String, dismissed: Set<String>) -> [ProblemReport] {
        (log[node]?.fold.reports ?? []).filter { !dismissed.contains($0.id) }
    }
}
