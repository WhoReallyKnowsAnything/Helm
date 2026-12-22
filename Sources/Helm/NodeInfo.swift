import Foundation

/// The text lines under a node: context %, then `model · effort` (INFO-02), from the node's own out log (D-11).
enum NodeInfo {
    static let noData = "no data"

    /// Lines per node key. The log's model and effort win; a worker row's launch values fill what the log lacks (D-13).
    /// A node with nothing shows `noData`. No staleness rule: a quiet log keeps its last values.
    ///
    /// The meter lines (D-19), each only with the pieces it has: `context % · tokens · cached share`, then
    /// `cost · elapsed`, then `model · effort`. Tokens, cached share and cost show only once the log has usage, so a log
    /// without usage fields gives the lines it always gave. Elapsed runs from the worker row's `created_at`, else from
    /// the log file's creation date; it moves when the caller redraws with a fresh `now`.
    static func lines(log: [String: SessionStatusStore.Entry], nodes: [WorkerTreeNode], rows: [WorkerRow],
                      now: Date = Date()) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for node in nodes {
            let row = node.kind == .worker ? rows.first { $0.agentId == node.key } : nil
            let fold = log[node.key]?.fold
            let context = fold?.contextPercent.map { "\($0)%" }
            let model = fold?.model.flatMap(shortModel) ?? row?.model
            let spend = fold.map(\.spend).flatMap { $0.tokens > 0 ? $0 : nil }
            let age = WorkflowOverlay.age(of: row?.createdAt, now: now) ?? log[node.key]?.started.map { now.timeIntervalSince($0) }
            let lines = [
                joined([context, spend.map { tokenText($0.tokens) }, spend?.cachedShare.map { "\(Int(($0 * 100).rounded()))% cached" }]),
                joined([spend.map { ($0.computable ? "" : "~") + String(format: "$%.2f", $0.totalUsd) }, age.map(elapsedText)]),
                modelLine(model, fold?.effort ?? row?.effort),
            ].compactMap { $0 }
            result[node.key] = lines.isEmpty ? [noData] : lines
        }
        return result
    }

    private static func joined(_ pieces: [String?]) -> String? {
        let text = pieces.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    /// `999 tok`, `12.3k tok`, `1.2M tok`; a whole thousand or million drops its `.0`.
    static func tokenText(_ tokens: Double) -> String {
        if tokens < 1000 { return "\(Int(tokens)) tok" }
        let (value, unit) = tokens < 999_950 ? (tokens / 1e3, "k") : (tokens / 1e6, "M")
        let text = String(format: "%.1f", value)
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + unit + " tok"
    }

    /// `45s`, `14m`, `1h 05m`; a negative age (a clock a little behind the log) reads as 0.
    static func elapsedText(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m" }
        return "\(total / 3600)h " + String(format: "%02d", total % 3600 / 60) + "m"
    }

    /// `claude-haiku-5-5` gives `Haiku 5.5`. A trailing 8-digit date and a `[1m]` suffix are dropped. An id of another
    /// shape shows without `claude-`; an empty id gives nil.
    static func shortModel(_ id: String) -> String? {
        var name = id.hasPrefix("claude-") ? String(id.dropFirst(7)) : id
        if let bracket = name.firstIndex(of: "[") { name = String(name[..<bracket]) }
        var parts = name.split(separator: "-").map(String.init)
        if let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber) { parts.removeLast() }
        guard let family = parts.first, parts.count > 1, family.allSatisfy(\.isLetter),
              parts.dropFirst().allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return name.isEmpty ? nil : name }
        return family.prefix(1).uppercased() + family.dropFirst() + " " + parts.dropFirst().joined(separator: ".")
    }

    private static func modelLine(_ model: String?, _ effort: String?) -> String? {
        let capitalizedEffort = effort.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let text = [model, capitalizedEffort].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }
}
