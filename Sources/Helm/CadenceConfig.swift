import Foundation

/// The Cadence role settings the board shows, read with one batched `config.mjs get`. The app never writes them (D-11).
struct CadenceConfig: Equatable {
    struct Role: Equatable {
        /// Nil is 6.x's "session model".
        var model: String?
        var effort: String?
    }

    static let agents = ["cad-planner", "cad-plan-checker", "cad-executor", "cad-verifier", "cad-reviewer"]

    var roles: [String: Role]

    private static let timeoutSeconds: TimeInterval = 20
    private static var keys: [String] { agents.flatMap { ["roles.\($0).model", "roles.\($0).effort"] } }

    /// One unknown key fails the whole call, so a failure here shows a reason in place of the roles.
    static func run(_ scripts: CadenceLocator.Scripts, project: String) -> Result<CadenceConfig, CadenceLocator.Failure> {
        let result = ProcessRunner.run(
            scripts.node, [scripts.config, "get"] + keys,
            environment: CadenceLocator.environment,
            workingFolder: project, timeout: timeoutSeconds)
        if let startError = result.startError { return .failure(.init(reason: "Cannot run node: \(startError).")) }
        if result.timedOut { return .failure(.init(reason: "Cadence config timed out after \(Int(timeoutSeconds)) seconds.")) }
        if result.status != 0, !result.stdout.contains("\"ok\"") {
            return .failure(.init(reason: "Cadence config failed (exit \(result.status)): \(result.stderr.prefix(200))"))
        }
        return parse(result.stdout)
    }

    static func parse(_ text: String) -> Result<CadenceConfig, CadenceLocator.Failure> {
        guard let root = text.data(using: .utf8).flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) else {
            return .failure(.init(reason: "Cadence config gave output that is not JSON."))
        }
        guard root["ok"] as? Bool == true, let values = root["values"] as? [String: Any] else {
            let parts = ["reason", "detail", "hint"].compactMap { root[$0] as? String }
            return .failure(.init(reason: parts.isEmpty ? "Cadence config reported a failure." : parts.joined(separator: " ")))
        }
        var roles: [String: Role] = [:]
        for agent in agents {
            guard let model = values["roles.\(agent).model"], model is String || model is NSNull, let effort = values["roles.\(agent).effort"], effort is String || effort is NSNull else {
                return .failure(.init(reason: "Cadence config has no model or effort for \(agent)."))
            }
            roles[agent] = Role(model: model as? String, effort: effort as? String)
        }
        return .success(CadenceConfig(roles: roles))
    }
}
