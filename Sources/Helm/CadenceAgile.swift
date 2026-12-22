import Foundation

/// The answer of `agile.mjs step` (Cadence 5.x: `{step, sprint?}`) plus the open release, and the one home of
/// agile reading. The open release is `git.release_branch_name` from `config.mjs get`, nil when none is open.
/// A project is agile when `.planning/records/state.json` holds `"path":"agile"` (D-01).
struct CadenceAgile: Equatable {
    var release: String?
    /// An unknown step word is kept as text, never refused.
    var step: String
    var sprint: Int?

    /// Read on every call, no cache. Missing file, bad JSON or any other `path` is false.
    static func isAgile(project: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: project + "/.planning/records/state.json"),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return root["path"] as? String == "agile"
    }

    private static let timeoutSeconds: TimeInterval = 20
    static let releaseKey = "git.release_branch_name"

    static func run(_ scripts: CadenceLocator.Scripts, project: String) -> Result<CadenceAgile, CadenceLocator.Failure> {
        guard CadenceLocator.isFile(scripts.agile) else {
            return .failure(.init(reason: "This Cadence install has no agile.mjs: \(scripts.agile)."))
        }
        let planning = project + "/.planning"
        let step = call(scripts, scripts.agile, ["step", "--dir", planning], project: project, what: "agile")
        let release = call(scripts, scripts.config, ["get", "--file", planning + "/config.json", releaseKey], project: project, what: "config")
        switch (step.flatMap(parse), release.flatMap(parseRelease)) {
        case (.failure(let problem), _), (_, .failure(let problem)): return .failure(problem)
        case (.success(var found), .success(let name)):
            found.release = name
            return .success(found)
        }
    }

    /// The stdout of one script run. ok:false answers exit 1, so stdout is judged before the exit code.
    private static func call(_ scripts: CadenceLocator.Scripts, _ script: String, _ arguments: [String], project: String, what: String)
        -> Result<String, CadenceLocator.Failure> {
        let result = ProcessRunner.run(
            scripts.node, [script] + arguments,
            environment: ["PATH": OrchestratorPaths.searchPath, "HOME": NSHomeDirectory()],
            workingFolder: project, timeout: timeoutSeconds)
        if let startError = result.startError { return .failure(.init(reason: "Cannot run node: \(startError).")) }
        if result.timedOut { return .failure(.init(reason: "Cadence \(what) timed out after \(Int(timeoutSeconds)) seconds.")) }
        if result.status != 0, !result.stdout.contains("\"ok\"") {
            return .failure(.init(reason: "Cadence \(what) failed (exit \(result.status)): \(result.stderr.prefix(200))"))
        }
        return .success(result.stdout)
    }

    private static func okObject(_ text: String, what: String) -> Result<[String: Any], CadenceLocator.Failure> {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.init(reason: "Cadence \(what) gave output that is not JSON."))
        }
        guard root["ok"] as? Bool == true else {
            let parts = ["reason", "detail", "hint"].compactMap { root[$0] as? String }
            return .failure(.init(reason: parts.isEmpty ? "Cadence \(what) reported a failure." : parts.joined(separator: " ")))
        }
        return .success(root)
    }

    /// The `agile.mjs step` answer: `step` is required, `sprint` is optional. The release is read apart.
    static func parse(_ text: String) -> Result<CadenceAgile, CadenceLocator.Failure> {
        okObject(text, what: "agile").flatMap { root in
            guard let step = root["step"] as? String else { return .failure(.init(reason: "Cadence agile has no step word.")) }
            let sprint = root["sprint"] as? Int
            if sprint == nil, let raw = root["sprint"], !(raw is NSNull) {
                return .failure(.init(reason: "Cadence agile has a sprint that is not a number."))
            }
            return .success(CadenceAgile(release: nil, step: step, sprint: sprint))
        }
    }

    /// The `config.mjs get git.release_branch_name` answer: the release name, or nil when none is open.
    static func parseRelease(_ text: String) -> Result<String?, CadenceLocator.Failure> {
        okObject(text, what: "config").flatMap { root in
            let raw = (root["values"] as? [String: Any])?[releaseKey]
            if let name = raw as? String { return .success(name) }
            if raw is NSNull { return .success(nil) }
            return .failure(.init(reason: "Cadence agile has a release that is not text."))
        }
    }

    /// Release name (or "no release open"), then "sprint N" when one is named, then the step word.
    var display: [String] {
        [release ?? "no release open"] + (sprint.map { ["sprint \($0)"] } ?? []) + [step]
    }
}
