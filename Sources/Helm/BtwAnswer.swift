import SwiftUI

/// The `/btw` side questions (D-66), one per session folder. A shared instance holds them because `ConversationHost`
/// rebuilds `Live` on every node switch. Nothing here touches the inbox or `ConversationStore`.
@MainActor final class BtwStore: ObservableObject {
    static let shared = BtwStore()

    enum State: Equatable {
        case running(question: String)
        case answered(question: String, text: String)
        case failed(question: String, reason: String)
    }

    static let timeout: TimeInterval = 300
    static let forkUnavailable = "Side questions need claude's fork option, which this claude does not have"

    /// An absent key is idle.
    @Published private(set) var states: [String: State] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    /// SPIKE.md row 59 (validated): `--resume <id> --fork-session`. `--permission-mode plan` keeps a side question from
    /// editing files or running commands even when the user's settings say `defaultMode: auto`. With a `launch` the fork
    /// also gets the chat's own flags, so it reads the chat's prompt cache; a worker, or a chat from an older launcher,
    /// has none. The question is last, and one starting with `-` gets a prefix so it cannot read as a flag.
    static func arguments(parent: String, question: String, launch: ForkLaunch? = nil, model: String? = nil,
                          effort: String? = nil) -> [String] {
        (launch?.arguments(parent: parent, model: model, effort: effort)
            ?? ["-p", "--resume", parent, "--fork-session", "--permission-mode", "plan"])
            + [question.hasPrefix("-") ? "Question: " + question : question]
    }

    /// Starts the run for `folder` off the main actor. Returns the refusal line, or nil when it started.
    func start(question: String, parent: String, folder: String, launch: ForkLaunch? = nil, model: String? = nil,
               effort: String? = nil, forkValidated: Bool = true, runner: ClaudeCLI.Runner? = nil) -> String? {
        let runner = runner ?? ClaudeCLI.real(adding: launch?.environment ?? [:])
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard forkValidated else { return Self.forkUnavailable }
        guard !question.isEmpty else { return "Type a question after /btw" }
        guard !parent.isEmpty, !folder.isEmpty else { return "Send a first message, then run /btw" }
        if case .running? = states[folder] { return "A side question is already running" }
        states[folder] = .running(question: question)
        let arguments = Self.arguments(parent: parent, question: question, launch: launch, model: model, effort: effort)
        tasks[folder] = Task {
            do {
                let result = try await runner(arguments, folder, Self.timeout)
                let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if result.status == 0, !text.isEmpty {
                    states[folder] = .answered(question: question, text: text)
                } else {
                    let last = ClaudeCLI.lastLine(result.stderr)
                    states[folder] = .failed(question: question, reason: last ?? "claude printed no answer")
                }
            } catch {
                states[folder] = .failed(question: question, reason: error.localizedDescription)
            }
        }
        return nil
    }

    /// Returns when the run for `folder` has ended (none: at once). For tests.
    func finished(_ folder: String) async { await tasks[folder]?.value }

    /// Back to idle; a running question stays.
    func dismiss(_ folder: String) {
        if case .running? = states[folder] { return }
        states[folder] = nil
    }
}
