import SwiftUI

/// The `/ultrareview` jobs (D-61), one per session folder. A shared instance holds them because `ConversationHost` rebuilds
/// `Live` on every node switch, so a view-owned job would be lost with it.
@MainActor final class UltrareviewStore: ObservableObject {
    static let shared = UltrareviewStore()

    enum State: Equatable {
        case running(since: Date)
        /// `status` is nil when `claude` could not run at all.
        case finished(text: String, status: Int32?)
    }

    /// SPIKE.md row 56 (validated): the verdict's `command` is `claude ultrareview <text>`; `<text>` is the optional target.
    /// Never `--post` (it posts to a PR) or `--trust-workspace` (trust is the user's call): the target pattern below
    /// refuses anything that starts with `-`.
    static let command = ["ultrareview"]
    /// The CLI's own default is 45 minutes.
    static let timeout: TimeInterval = 50 * 60
    private static let targetPattern = try! Regex("[A-Za-z0-9][A-Za-z0-9._/#-]*")

    @Published private(set) var states: [String: State] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    /// A PR number or a branch name, or nothing.
    static func validTarget(_ target: String) -> Bool { target.isEmpty || target.wholeMatch(of: targetPattern) != nil }

    static func arguments(target: String) -> [String] { command + (target.isEmpty ? [] : [target]) }

    /// What a finished card shows: stdout on success, else the last stderr line, then stdout.
    static func cardText(_ result: ClaudeCLI.Result) -> String {
        if result.status == 0 { return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) }
        let last = result.stderr.split(whereSeparator: \.isNewline).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return [last.map(String.init), result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Starts the job for `folder` off the main actor and returns the message line.
    func start(target: String, folder: String, runner: @escaping ClaudeCLI.Runner = ClaudeCLI.claude) -> String {
        guard !folder.isEmpty else { return "Send a first message, then run /ultrareview" }
        guard Self.validTarget(target) else { return "Not a PR number or branch name" }
        if case .running? = states[folder] { return "Ultrareview is already running for this folder" }
        states[folder] = .running(since: Date())
        let arguments = Self.arguments(target: target)
        tasks[folder] = Task {
            do {
                let result = try await runner(arguments, folder, Self.timeout)
                states[folder] = .finished(text: Self.cardText(result), status: result.status)
            } catch {
                states[folder] = .finished(text: error.localizedDescription, status: nil)
            }
        }
        return "Ultrareview running, the result shows here when it ends"
    }

    /// Returns when the job for `folder` has ended (no job: at once). For tests.
    func finished(_ folder: String) async { await tasks[folder]?.value }

    func dismiss(_ folder: String) {
        if case .finished? = states[folder] { states[folder] = nil }
    }
}

/// The result card above the working line: the review's text, selectable, with a Dismiss button.
struct UltrareviewCard: View {
    let text: String
    let status: Int32?
    let onDismiss: () -> Void

    var title: String {
        switch status {
        case 0?: "Ultrareview finished"
        case let code?: "Ultrareview ended with status \(code)"
        case nil: "Ultrareview could not run"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text(title).kitType(.section).foregroundStyle(Ink.text)
            OutputArea(text: text)
            HStack {
                Spacer()
                Button("Dismiss", action: onDismiss).buttonStyle(.kit)
            }
        }
        .padding(Space.lg)
        .background(Ink.panel)
    }
}
