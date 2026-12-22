import Foundation
import Testing
@testable import Helm

/// The node module and the Swift fold read the same price table and must give the same spend on the same log, to the
/// cent, including across a session-id change (D-04). This runs the real node script, never a stub.
@Suite struct SpendParityTests {
    private static let script = OrchestratorPaths.orchestratorRepo + "/orchestration/lib/session-spend.js"

    @Test(.enabled(if: OrchestratorPaths.nodePath() != nil, "node is not in the app's search path, so the node side cannot run"),
          arguments: SpendFixtures.names)
    func nodeAndSwiftAgree(name: String) throws { try expectAgreement(name) }

    /// The `helm_cost` fixtures (D-15) priced by the node script and by the Swift fold agree to the cent.
    @Test(.enabled(if: OrchestratorPaths.nodePath() != nil, "node is not in the app's search path, so the node side cannot run"),
          arguments: SpendFixtures.helmCostNames)
    func nodeAndSwiftAgreeOnHelmCostLines(name: String) throws { try expectAgreement(name) }

    private func expectAgreement(_ name: String) throws {
        let node = try #require(OrchestratorPaths.nodePath())
        let log = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name).jsonl").path
        let run = ProcessRunner.run(
            node, [Self.script, "totals", log, "--table", SpendFixtures.tablePath],
            environment: ["PATH": OrchestratorPaths.searchPath], timeout: 30)
        #expect(run.status == 0, "node failed: \(run.stderr)")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(run.stdout.utf8)) as? [String: Any])
        let fold = try SpendFixtures.fold(name)

        for (key, swift) in [("resultsUsd", fold.resultsUsd), ("inTurnUsd", fold.inTurnUsd), ("totalUsd", fold.totalUsd)] {
            let node = try #require(json[key] as? Double, "\(name) \(key)")
            #expect(abs(node - swift) < 0.005, "\(name) \(key): node \(node), swift \(swift)")
        }
        #expect(json["tokens"] as? Double == fold.tokens, "\(name) tokens")
        #expect(json["lastPromptTokens"] as? Double == fold.lastPromptTokens, "\(name) lastPromptTokens")
        #expect(json["results"] as? Int == fold.results, "\(name) results")
        #expect(json["sinceMissing"] as? Int == fold.sinceMissing, "\(name) sinceMissing")
        #expect(json["unpricedModels"] as? [String] == fold.unpricedModels, "\(name) unpricedModels")
        #expect(json["computable"] as? Bool == fold.computable, "\(name) computable")
        #expect(json["model"] as? String == fold.model, "\(name) model")
        // cachedShare and marginUsd can be null; a null on one side only is a disagreement.
        for (key, swift) in [("cachedShare", fold.cachedShare), ("marginUsd", fold.marginUsd)] {
            if let swift { #expect(abs((json[key] as? Double ?? .nan) - swift) < 1e-6, "\(name) \(key)") }
            else { #expect(json[key] is NSNull, "\(name) \(key) should be null") }
        }
    }
}
