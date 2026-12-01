import Foundation
import Testing

/// Reads `Fixtures/spike-verdicts.json` (plan 1): command name to its recorded verdict. Later plans' tests reuse it.
enum SpikeVerdicts {
    struct Fallback {
        let kind: String
        let text: String?
        let url: String?
    }

    struct Verdict {
        let name: String
        let validated: Bool
        let url: String?
        let gate: String?
        let fallback: Fallback?
    }

    static func load() throws -> [String: Verdict] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-verdicts.json")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [String: Any]])
        return root.reduce(into: [:]) { result, entry in
            let row = entry.value
            let fallback = (row["fallback"] as? [String: Any]).map {
                Fallback(kind: $0["kind"] as? String ?? "", text: $0["text"] as? String, url: $0["url"] as? String)
            }
            result[entry.key] = Verdict(name: entry.key, validated: row["verdict"] as? String == "validated",
                                        url: row["url"] as? String, gate: row["gate"] as? String, fallback: fallback)
        }
    }

    static func verdict(_ name: String) throws -> Verdict {
        try #require(try load()[name], "no verdict for \(name)")
    }
}
