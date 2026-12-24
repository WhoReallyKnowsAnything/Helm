import Foundation

/// What a cap applies to: one worker's session label, or the whole project.
enum CapScope: Equatable {
    case worker(String)
    case project
}

/// The one place that sets or removes a cost cap (D-07, D-14). The app never writes the database itself: it runs
/// `session-cap.sh` as a direct child, with an argv array and never a shell, the way `HoldDecider` runs `--gate-decide`.
enum CapSetter {
    static let defaultScript = OrchestratorPaths.orchestratorRepo + "/orchestration/lib/session-cap.sh"
    static let timeout: TimeInterval = 10

    enum Result: Equatable {
        case delivered
        /// The script's last stderr line, or a short reason when it printed none.
        case failed(String)
    }

    /// Two decimals, always a dot: `String(format:)` without a locale never uses the user's decimal comma.
    static func amountText(_ amount: Double) -> String {
        String(format: "%.2f", amount)
    }

    /// Blocks by design; callers run it off the main actor. `script` and `timeout` are parameters for tests.
    static func set(
        _ scope: CapScope, amount: Double, folder: String,
        script: String = defaultScript, timeout: TimeInterval = CapSetter.timeout
    ) -> Result {
        let arguments: [String]
        switch scope {
        case .worker(let label): arguments = ["worker", label, amountText(amount)]
        case .project: arguments = ["project", amountText(amount)]
        }
        return run(arguments, folder: folder, script: script, timeout: timeout)
    }

    /// Removes the project cap. Blocks like `set`.
    static func clearProject(
        folder: String, script: String = defaultScript, timeout: TimeInterval = CapSetter.timeout
    ) -> Result {
        run(["clear", "project"], folder: folder, script: script, timeout: timeout)
    }

    private static func run(_ arguments: [String], folder: String, script: String, timeout: TimeInterval) -> Result {
        let result = ProcessRunner.run(
            script, arguments,
            environment: HoldDecider.environment(folder: folder), workingFolder: folder, timeout: timeout)
        if let error = result.startError { return .failed(error) }
        if result.timedOut { return .failed("Changing the cap took more than \(Int(timeout.rounded(.up))) seconds.") }
        if result.status == 0 { return .delivered }
        return .failed(lastLine(result.stderr) ?? lastLine(result.stdout) ?? "exit code \(result.status)")
    }

    private static func lastLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
    }
}
