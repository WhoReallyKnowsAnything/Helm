import Foundation

/// The Cadence role settings the board shows, read with one batched `config.mjs get`. The app never writes them (D-11), except the user-global roles block via CadenceGlobalRoles (Settings).
struct CadenceConfig: Equatable {
    struct Role: Equatable {
        /// Nil is 6.x's "session model".
        var model: String?
        var effort: String?
    }

    static let agents = ["cad-planner", "cad-plan-checker", "cad-executor", "cad-verifier", "cad-reviewer"]

    var roles: [String: Role]

    static let timeoutSeconds: TimeInterval = 20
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

/// The user-global `roles` block of Cadence's config, which Settings shows and edits. Writes go through `config.mjs`.
struct CadenceGlobalRoles {
    var path = defaultPath
    var pluginsFile = CadenceLocator.defaultPluginsFile

    enum Field: String { case model, effort }

    static var defaultPath: String {
        let override = ProcessInfo.processInfo.environment["CADENCE_GLOBAL_CONFIG"] ?? ""
        return override.isEmpty ? NSHomeDirectory() + "/.claude/cadence/config.json" : override
    }

    /// The file itself, not `config.mjs get`, which merges in defaults and would show keys nobody saved.
    func read() -> Result<[String: CadenceConfig.Role], CadenceLocator.Failure> {
        guard let data = FileManager.default.contents(atPath: path) else {
            return .failure(.init(reason: "Cannot read \(path)."))
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.init(reason: "\(path) is not a JSON object."))
        }
        let saved = root["roles"] as? [String: Any]
        return .success(Dictionary(uniqueKeysWithValues: CadenceConfig.agents.map { agent in
            let role = saved?[agent] as? [String: Any]
            return (agent, CadenceConfig.Role(model: role?["model"] as? String, effort: role?["effort"] as? String))
        }))
    }

    /// Nil value removes the key. Returns nil on success, else a one-line reason.
    func write(_ agent: String, _ field: Field, _ value: String?) -> String? {
        let scripts: CadenceLocator.Scripts
        switch CadenceLocator.locate(pluginsFile: pluginsFile) {
        case .failure(let failure): return failure.reason
        case .success(let found): scripts = found
        }
        // An unreadable file is left to config.mjs, which refuses a corrupt one and creates a missing one.
        if var role = (try? read().get())?[agent] {
            switch field {
            case .model: role.model = value
            case .effort: role.effort = value
            }
            // A full model id such as claude-opus-* is refused the same as the alias.
            let model = role.model?.contains("opus") == true ? "opus" : role.model
            // A role with no model is not dispatched, so the no-model refusal does not apply to it.
            if model != nil, let refusal = StageRouting.Entry(model: model, effort: role.effort).refusal { return refusal }
        }
        let key = "roles.\(agent).\(field.rawValue)"
        let change = value.map { ["set", "--global", "\(key)=\($0)"] } ?? ["unset", "--global", key]
        var environment = CadenceLocator.environment
        environment["CADENCE_GLOBAL_CONFIG"] = path
        let result = ProcessRunner.run(
            scripts.node, [scripts.config] + change,
            environment: environment, workingFolder: "/", timeout: CadenceConfig.timeoutSeconds)
        if let startError = result.startError { return "Cannot run node: \(startError)." }
        if result.timedOut { return "Cadence config timed out after \(Int(CadenceConfig.timeoutSeconds)) seconds." }
        let root = (try? JSONSerialization.jsonObject(with: Data(result.stdout.utf8))) as? [String: Any]
        if root?["ok"] as? Bool == true { return nil }
        let rejected = (root?["detail"] as? [[String: Any]])?.map { entry in
            ["key", "error"].compactMap { entry[$0] as? String }.joined(separator: ": ")
        }.joined(separator: "; ")
        let parts = [root?["reason"] as? String, rejected ?? root?["detail"] as? String, root?["hint"] as? String].compactMap { $0 }
        let reason = parts.isEmpty ? "Cadence config failed (exit \(result.status)): \(result.stderr.prefix(200))" : parts.joined(separator: " ")
        return reason.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
