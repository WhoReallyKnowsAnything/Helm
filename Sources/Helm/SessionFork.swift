import Foundation

/// `/branch` and `/fork` (D-64, D-65): relaunch on a copy of the conversation under a fresh id, then send the prompt.
enum SessionFork {
    /// Lowercase, because the launcher accepts only `^[0-9a-f-]{36}$`.
    static func newId() -> String { UUID().uuidString.lowercased() }

    /// Relaunches on the fork, and only when that returns delivers a non-blank prompt. A throw delivers nothing.
    static func start(parent: String, newId: String, prompt: String,
                      relaunch: (String, String) async throws -> Void, deliver: (String) async -> Void) async throws {
        try await relaunch(parent, newId)
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { await deliver(text) }
    }
}
