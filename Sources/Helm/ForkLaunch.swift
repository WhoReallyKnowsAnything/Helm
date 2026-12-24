import CryptoKit
import Foundation

/// How a main chat's claude was started, for a fork of it: `launch-claude.sh` writes it to Helm's `fork-launch` folder,
/// named after the out log's path. The same flags and environment give the fork the chat's tools and prompt, so it
/// reads the chat's prompt cache. It is not beside the log: workers can write the project folder, and a planted `PATH`
/// there would make Helm run their program.
struct ForkLaunch: Equatable {
    let environment: [String: String]
    let flags: [String]

    static let defaultFolder = OrchestratorPaths.realApplicationSupport().appendingPathComponent("Helm/fork-launch").path

    init?(outLog: String, folder: String = ForkLaunch.defaultFolder) {
        let file = folder + "/" + SHA256.hash(data: Data(outLog.utf8)).map { String(format: "%02x", $0) }.joined()
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return nil }
        // Every word ends in a NUL, so the last piece is empty.
        let words = text.split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
        guard let claude = words.firstIndex(of: "claude") else { return nil }
        environment = Dictionary(words[..<claude].compactMap { word -> (String, String)? in
            word.firstIndex(of: "=").map { (String(word[..<$0]), String(word[word.index(after: $0)...])) }
        }, uniquingKeysWith: { _, last in last })
        flags = Array(words[(claude + 1)...])
    }

    /// The model and effort come last because the last value wins: the user may have switched since the launch, and
    /// another model has another cache. Nobody can answer a prompt in a fork, so claude denies it instead of waiting.
    func arguments(parent: String, model: String?, effort: String?) -> [String] {
        flags + (model.map { ["--model", $0] } ?? []) + (effort.map { ["--effort", $0] } ?? [])
            + ["-p", "--resume", parent, "--fork-session", "--permission-mode", "plan", "--permission-prompts", "none",
               "--no-session-persistence"]
    }
}
