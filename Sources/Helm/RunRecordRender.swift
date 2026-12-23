import Foundation

/// Runs one read-only `planning.mjs trace <subcommand>` seam (D-01). Never `route.mjs`, never `trace.jsonl`.
enum RunRecordSeam {
    private static let timeoutSeconds: TimeInterval = 20

    static func run<T>(
        _ subcommand: String, _ scripts: CadenceLocator.Scripts, project: String,
        parse: (String) -> Result<T, CadenceLocator.Failure>
    ) -> Result<T, CadenceLocator.Failure> {
        let args = [scripts.planning, "trace", subcommand]
        let result = ProcessRunner.run(
            scripts.node, args,
            environment: CadenceLocator.environment,
            workingFolder: project, timeout: timeoutSeconds)
        if let startError = result.startError { return .failure(.init(reason: "Cannot run node: \(startError).")) }
        if result.timedOut { return .failure(.init(reason: "Cadence trace \(subcommand) timed out after \(Int(timeoutSeconds)) seconds.")) }
        let parsed = parse(result.stdout)
        if case .success = parsed { return parsed }
        if result.status != 0, !result.stdout.contains("\"ok\"") {
            return .failure(.init(reason: "Cadence trace \(subcommand) failed (exit \(result.status)): \(result.stderr.prefix(200))"))
        }
        return parsed
    }

    /// The JSON object of `text` when `ok` is true, else one plain reason (`reason`, `detail`, `hint` joined).
    static func object(_ text: String, name: String) -> Result<[String: Any], CadenceLocator.Failure> {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.init(reason: "Cadence trace \(name) gave output that is not JSON."))
        }
        guard root["ok"] as? Bool == true else {
            let parts = ["reason", "detail", "hint"].compactMap { root[$0] as? String }
            return .failure(.init(reason: parts.isEmpty ? "Cadence trace \(name) reported a failure." : parts.joined(separator: " ")))
        }
        return .success(root)
    }

    /// A JSON value as plain text: a string stays, a number or boolean becomes its literal, a list joins with "; ",
    /// null or absent is nil. Nothing is converted or recomputed.
    static func text(_ value: Any?) -> String? {
        switch value {
        case let s as String: return s
        case let n as NSNumber: return CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : n.stringValue
        case let list as [Any]: return list.compactMap { text($0) }.joined(separator: "; ")
        default: return nil
        }
    }
}

/// `planning.mjs trace render`: the event counts and the outcome events (D-01, D-04).
struct RunRecordRender: Equatable {
    struct Reviews: Equatable {
        var adjudications = 0, raised = 0, survivors = 0, downgraded = 0, refuted = 0
        var gatePasses = 0, riskChecks = 0
    }

    var file: String
    var capped: String?
    var rotated: String?
    var malformed: String?
    var lifecycle: String?
    var outcome: String?
    var reviews: Reviews?

    static func run(_ scripts: CadenceLocator.Scripts, project: String) -> Result<RunRecordRender, CadenceLocator.Failure> {
        RunRecordSeam.run("render", scripts, project: project, parse: parse)
    }

    static func parse(_ text: String) -> Result<RunRecordRender, CadenceLocator.Failure> {
        switch RunRecordSeam.object(text, name: "render") {
        case .failure(let failure): return .failure(failure)
        case .success(let root):
            let counts = root["counts"] as? [String: Any]
            return .success(RunRecordRender(
                file: RunRecordSeam.text(root["file"]) ?? "", capped: RunRecordSeam.text(root["capped"]),
                rotated: RunRecordSeam.text(root["rotated"]), malformed: RunRecordSeam.text(root["malformed"]),
                lifecycle: RunRecordSeam.text(counts?["lifecycle"]), outcome: RunRecordSeam.text(counts?["outcome"]),
                reviews: reviews(root["outcomes"] as? [[String: Any]] ?? [])))
        }
    }

    private static func reviews(_ outcomes: [[String: Any]]) -> Reviews? {
        var r = Reviews()
        for event in outcomes {
            func n(_ key: String) -> Int { (event[key] as? NSNumber)?.intValue ?? 0 }
            switch event["event"] as? String {
            case "adjudication":
                r.adjudications += 1; r.raised += n("raised"); r.survivors += n("survivors")
                r.downgraded += n("downgraded"); r.refuted += n("refuted")
            case "gate_pass": r.gatePasses += 1
            case "risk_check": r.riskChecks += 1
            default: break
            }
        }
        return r == Reviews() ? nil : r
    }
}
