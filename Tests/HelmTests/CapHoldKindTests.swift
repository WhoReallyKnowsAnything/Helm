import CryptoKit
import Foundation
import Testing
@testable import Helm

/// The cost-cap hold kind (D-09, D-15): what the hook really writes parses to the same kind, scope and reason its
/// scenario name says, a forged line stays an ordinary hold, and the buttons follow the scope.
@MainActor @Suite struct CapHoldKindTests {
    private func hex(_ op: String) -> String {
        SHA256.hash(data: Data(op.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// A live hold whose op line is `op`, as `gate_hold_pending_write` lays it out.
    private func hold(_ op: String, id: String = "cap-sess-1-42-7-1700000000") -> GateHold? {
        let header = ["alpha", hex(op), "4242", "100", "/fx", "Thu Jan 1 00:00:00 2026"].map { $0 + "\n" }.joined()
        return GateHold.parse(id: id, pending: Data((header + op).utf8), decision: nil, isHookLive: { _, _ in true })
    }

    /// Written by hand before the hook existed; the shell test checks the hook against it, this checks Swift against it.
    private func rows() throws -> [(name: String, op: String)] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/cap-hold-ops.tsv")
        let text = try String(contentsOf: file, encoding: .utf8)
        return text.split(separator: "\n").map { line in
            let cells = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            return (String(cells[0]), String(cells[1]))
        }
    }

    private let expected: [String: (CapHold.Scope, CapHold.Why)] = [
        "over-worker-cap": (.worker, .overWorkerCap), "over-project-cap": (.project, .overProjectCap),
        "no-usage": (.unknown, .noUsage), "unpriced-model": (.unknown, .unpricedModel),
        "unreadable-log": (.unknown, .unreadableLog), "no-database": (.unknown, .noDatabase),
        "check-failed": (.unknown, .checkFailed), "node-missing": (.unknown, .checkFailed),
    ]

    @Test func everyLineTheHookWritesParsesToItsScenariosKindScopeAndReason() throws {
        let all = try rows()
        #expect(Set(all.map(\.name)) == Set(expected.keys))
        for (name, op) in all {
            let found = try #require(hold(op), "\(name): not a hold")
            let cap = try #require(found.cap, "\(name): not a cap hold")
            #expect(cap.scope == expected[name]?.0, "\(name) scope")
            #expect(cap.why == expected[name]?.1, "\(name) why")
        }
    }

    @Test func theNumbersAreTheHandWorkedOnesAndOnlyAKnownCostCanBeRaised() throws {
        let worker = try #require(hold("cap: scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap")?.cap)
        #expect([worker.spendCents, worker.marginCents, worker.capCents] == [492, 8, 500])
        #expect(worker.raiseAmount == 8) // 1.5 x 5.00 = 7.50 beats 4.92 + 0.08 + 1 = 6.00; rounded up
        let project = try #require(hold("cap: scope=project spend=5.00 margin=0.08 cap=5.05 why=over-project-cap")?.cap)
        #expect(project.raiseAmount == 8) // 7.575 rounded up
        let spendBound = try #require(hold("cap: scope=worker spend=8.00 margin=0.50 cap=5.00 why=over-worker-cap")?.cap)
        #expect(spendBound.raiseAmount == 10) // 8.00 + 0.50 + 1 = 9.50 beats 7.50
        let unknown = try #require(hold("cap: scope=unknown spend=0.00 margin=0.08 cap=none why=no-usage")?.cap)
        #expect(unknown.raiseAmount == nil)
    }

    @Test func theSentenceIsBuiltFromTheNumbersAndNamesTheReasonInWords() throws {
        let worker = try #require(hold("cap: scope=worker spend=4.80 margin=0.45 cap=5.00 why=over-worker-cap")?.cap)
        #expect(worker.sentence(label: "alpha") == "Cost cap: worker alpha spent $4.80, one more call could cost $0.45, and passes its cap $5.00.")
        let project = try #require(hold("cap: scope=project spend=5.00 margin=0.08 cap=5.05 why=over-project-cap")?.cap)
        #expect(project.sentence(label: "alpha").contains("the project has spent $5.00"))
        #expect(project.sentence(label: "alpha").contains("project cap $5.05"))
        let unknown = try #require(hold("cap: scope=unknown spend=0.00 margin=0.00 cap=none why=unpriced-model")?.cap)
        #expect(unknown.sentence(label: "alpha").contains("its model has no price"))
        #expect(unknown.sentence(label: "alpha").contains("Raising a cap cannot help"))
    }

    @Test func aForgedLineStaysAnOrdinaryHold() throws {
        let forged = [
            "cap: scope=worker spend=4.9 margin=0.08 cap=5.00 why=over-worker-cap",      // a number without two decimals
            "cap: scope=worker spend=-4.92 margin=0.08 cap=5.00 why=over-worker-cap",    // a sign
            "cap: scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-everything",     // a code outside the list
            "cap: scope=galaxy spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap",     // a scope outside the list
            "cap: scope=worker spend=4.92 cap=5.00 why=over-worker-cap",                  // a missing field
            "cap: scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap now",  // an extra field
            "cap: scope=worker spend=4.92 margin=0.08 cap=none why=over-worker-cap",     // a worker scope with no cap
            "cap: scope=worker spend=4.92 margin=0.08 cap=5.00 why=no-usage",            // a scope that disagrees with its code
            "cap: scope=unknown spend=0.00 margin=0.00 cap=5.00 why=no-usage",           // unknown with a cap to raise
            "cap: scope=worker  spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap",    // a double space
            "Bash: scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap",    // another tool
        ]
        for op in forged {
            let found = try #require(hold(op), "\(op): not parsed as a hold at all")
            #expect(found.cap == nil, "\(op) was read as a cap hold")
            #expect(HoldCards.buttons(for: found).map(\.title) == ["Approve", "Deny"], "\(op) got cap buttons")
        }
        let real = "cap: scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap"
        #expect(try #require(hold(real, id: "toolu_A")).cap == nil) // an id without the prefix
        #expect(try #require(hold(real, id: "perm-cap-1")).cap == nil)
    }

    @Test func theButtonsFollowTheScopeAndTheAmountIsStated() throws {
        func buttons(_ op: String) throws -> [(title: String, choice: HoldChoice)] { HoldCards.buttons(for: try #require(hold(op))) }
        let worker = try buttons("cap: scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap")
        #expect(worker.map(\.title) == ["Raise cap $8", "Stop"])
        #expect(worker.map(\.choice) == [.raise, .deny])
        #expect(try buttons("cap: scope=project spend=5.00 margin=0.08 cap=5.05 why=over-project-cap").map(\.title) == ["Raise cap $8", "Stop"])
        let unknown = try buttons("cap: scope=unknown spend=0.00 margin=0.00 cap=none why=check-failed")
        #expect(unknown.map(\.title) == ["Stop"])
        #expect(unknown.map(\.choice) == [.deny])
    }

    @Test func aPressSendsTheChoiceItsButtonCarries() throws {
        var sent: [(String, HoldChoice)] = []
        let held = try #require(hold("cap: scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap"))
        let cards = HoldCards(holds: [held], card: { HoldStore().card(for: $0) }, onDecide: { sent.append(($0, $1)) })
        for button in HoldCards.buttons(for: held) { cards.press(held, button.choice) }
        #expect(sent.map(\.1) == [.raise, .deny])
        #expect(sent.allSatisfy { $0.0 == held.key })
    }

    @Test func theTitleNamesTheWorkerAndAnOrdinaryHoldKeepsItsTitle() throws {
        #expect(try #require(hold("cap: scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap")).title == "Cost cap: alpha is held")
        #expect(try #require(hold("cap: scope=unknown spend=0.00 margin=0.00 cap=none why=no-usage")).title == "Cost cap: alpha is held, cost unknown")
        #expect(try #require(hold("Bash: git push origin main", id: "toolu_A")).title == CardTitle.hold("Bash: git push origin main"))
    }

    @Test func theGateDeciderCannotSendARaise() {
        let result = HoldDecider.decide(label: "alpha", id: "cap-x", choice: .raise, hash: "0", folder: "/nonexistent", script: "/nonexistent/script")
        #expect(result == .failed("A raise is not a gate decision."))
    }
}
