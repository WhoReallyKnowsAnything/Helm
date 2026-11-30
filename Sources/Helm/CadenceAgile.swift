import Foundation

/// The answer of `agile.mjs next`, and the one home of agile reading. A project is agile when
/// `.planning/records/state.json` holds `"path":"agile"` (D-01).
struct CadenceAgile: Equatable {
    struct Next: Equatable {
        /// An unknown step word is kept as text, never refused.
        var step: String
        var id: String?
        var name: String?
        var status: String?
        var storyId: String?
        var storyTitle: String?
    }

    var release: String?
    var next: Next?

    /// Read on every call, no cache. Missing file, bad JSON or any other `path` is false.
    static func isAgile(project: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: project + "/.planning/records/state.json"),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return root["path"] as? String == "agile"
    }

    private static let timeoutSeconds: TimeInterval = 20

    static func run(_ scripts: CadenceLocator.Scripts, project: String) -> Result<CadenceAgile, CadenceLocator.Failure> {
        guard CadenceLocator.isFile(scripts.agile) else {
            return .failure(.init(reason: "This Cadence install has no agile.mjs: \(scripts.agile)."))
        }
        let result = ProcessRunner.run(
            scripts.node, [scripts.agile, "next", "--dir", project + "/.planning"],
            environment: ["PATH": OrchestratorPaths.searchPath, "HOME": NSHomeDirectory()],
            workingFolder: project, timeout: timeoutSeconds)
        if let startError = result.startError { return .failure(.init(reason: "Cannot run node: \(startError).")) }
        if result.timedOut { return .failure(.init(reason: "Cadence agile timed out after \(Int(timeoutSeconds)) seconds.")) }
        // ok:false answers exit 1, so parse before judging the exit code.
        let parsed = parse(result.stdout)
        if case .success = parsed { return parsed }
        if result.status != 0, !result.stdout.contains("\"ok\"") {
            return .failure(.init(reason: "Cadence agile failed (exit \(result.status)): \(result.stderr.prefix(200))"))
        }
        return parsed
    }

    static func parse(_ text: String) -> Result<CadenceAgile, CadenceLocator.Failure> {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.init(reason: "Cadence agile gave output that is not JSON."))
        }
        guard root["ok"] as? Bool == true else {
            let parts = ["reason", "detail", "hint"].compactMap { root[$0] as? String }
            return .failure(.init(reason: parts.isEmpty ? "Cadence agile reported a failure." : parts.joined(separator: " ")))
        }
        let release = root["release"] as? String
        if release == nil, !(root["release"] is NSNull) {
            return .failure(.init(reason: "Cadence agile has a release that is not text."))
        }
        var next: Next?
        if let raw = root["next"], !(raw is NSNull) {
            guard let object = raw as? [String: Any], let step = object["step"] as? String else {
                return .failure(.init(reason: "Cadence agile has a next step with no step word."))
            }
            let story = object["story"] as? [String: Any]
            next = Next(
                step: step, id: object["id"] as? String, name: object["name"] as? String,
                status: object["status"] as? String,
                storyId: story?["id"] as? String, storyTitle: story?["title"] as? String)
        }
        return .success(CadenceAgile(release: release, next: next))
    }

    /// Release title, current item, step word. Only "no release open" when nothing is open.
    var display: [String] {
        guard let release else { return ["no release open"] }
        var lines = [release]
        if let next {
            if let item = Self.item(next.storyId, next.storyTitle) ?? Self.item(next.id, next.name) { lines.append(item) }
            lines.append(next.step)
        }
        return lines
    }

    private static func item(_ id: String?, _ title: String?) -> String? {
        guard let id else { return nil }
        return [id, title].compactMap { $0 }.joined(separator: " ")
    }
}
