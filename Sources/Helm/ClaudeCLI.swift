import Foundation

/// One `claude` run for the sheets that need a working folder or their own timeout (`doctor`, `plugin`,
/// `ultrareview`). The runner is injected, so tests start no process.
enum ClaudeCLI {
    typealias Result = (status: Int32, stdout: String, stderr: String)
    /// Arguments, working folder (nil: the app's), timeout in seconds.
    typealias Runner = @Sendable ([String], String?, TimeInterval) async throws -> Result

    /// `claude` from the PATH of the user's shell environment (or of `environment`, for tests), stdin from
    /// /dev/null, off the main actor. `adding` wins over that environment. A start error or a timeout is thrown with
    /// its reason.
    static func real(environment: [String: String]? = nil, adding: [String: String] = [:]) -> Runner {
        { arguments, folder, timeout in
            try await Task.detached {
                let env = try (environment ?? Dictionary(
                    EnvironmentCapture.capture().map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last }))
                    .merging(adding) { $1 }
                guard let path = (env["PATH"] ?? "").split(separator: ":").map({ "\($0)/claude" })
                    .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                    throw EnvironmentCaptureFailure(reason: "claude is not on the PATH of your shell.")
                }
                let result = ProcessRunner.run(path, arguments, environment: env, workingFolder: folder, timeout: timeout)
                if let reason = result.startError { throw EnvironmentCaptureFailure(reason: reason) }
                if result.timedOut {
                    throw EnvironmentCaptureFailure(reason: "claude \(arguments.joined(separator: " ").prefix(80)) did not finish in time.")
                }
                return (result.status, result.stdout, result.stderr)
            }.value
        }
    }

    static let claude: Runner = real()

    /// The line that says why a run failed.
    static func lastLine(_ stderr: String) -> String? {
        stderr.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
    }
}
