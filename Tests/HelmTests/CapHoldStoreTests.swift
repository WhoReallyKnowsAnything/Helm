import Foundation
import Testing
@testable import Helm

/// A cost-cap hold in the hold store (D-07, D-14, D-15): Raise goes to the cap setter with the amount the card states,
/// Stop is a deny followed by one stop notice, and a stale, failed or unhelpful click does neither.
@Suite(.serialized) @MainActor struct CapHoldStoreTests {
    private static let worker = "scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap"
    private static let project = "scope=project spend=5.00 margin=0.08 cap=5.05 why=over-project-cap"
    private static let unknown = "scope=unknown spend=0.00 margin=0.00 cap=none why=no-usage"

    /// Records what the decider, the raiser and the stop notifier were called with.
    private final class Seams: @unchecked Sendable {
        private let lock = NSLock()
        private var _decisions: [HoldChoice] = []
        private var _raises: [String] = []
        private var _stops: [String] = []
        private var _raiseAnswer: CapSetter.Result = .delivered
        private var _decideAnswer: HoldDecision = .delivered

        var decisions: [HoldChoice] { lock.withLock { _decisions } }
        var raises: [String] { lock.withLock { _raises } }
        var stops: [String] { lock.withLock { _stops } }
        func answer(raise: CapSetter.Result) { lock.withLock { _raiseAnswer = raise } }
        func answer(decide: HoldDecision) { lock.withLock { _decideAnswer = decide } }

        @MainActor func store() -> HoldStore {
            HoldStore(
                decider: { _, _, choice, _, _ in self.lock.withLock { self._decisions.append(choice); return self._decideAnswer } },
                raiser: { scope, label, dollars, _ in
                    self.lock.withLock { self._raises.append("\(scope.rawValue) \(label) \(dollars)"); return self._raiseAnswer }
                },
                stopNotifier: { label in self.lock.withLock { self._stops.append(label) } })
        }
    }

    private func start(_ op: String, _ seams: Seams) async throws -> (HoldStore, GateHold, FixtureHolds) {
        let fixture = FixtureHolds(try FixtureProject.make(withDatabase: false))
        try fixture.add(id: "cap-sess-1", tool: "cap", command: op)
        let store = seams.store()
        store.point(at: fixture.project.path)
        await settle { store.holds.count == 1 }
        return (store, try #require(store.holds.first), fixture)
    }

    @Test func raiseOnAWorkerHoldCallsTheRaiserWithTheWorkerScopeLabelAndAmount() async throws {
        let seams = Seams()
        let (store, hold, fixture) = try await start(Self.worker, seams)
        defer { store.point(at: nil); fixture.remove() }
        #expect(store.card(for: hold).command.hasPrefix("Cost cap: worker bravo spent $4.92"))
        store.decide(hold.key, .raise)
        await settle { store.card(for: hold).outcome != nil }
        #expect(seams.raises == ["worker bravo 8"])
        #expect(seams.decisions.isEmpty && seams.stops.isEmpty)
        #expect(store.card(for: hold).outcome == "cap raised to $8")
        #expect(!store.card(for: hold).showsButtons)
    }

    @Test func raiseOnAProjectHoldUsesTheProjectScope() async throws {
        let seams = Seams()
        let (store, hold, fixture) = try await start(Self.project, seams)
        defer { store.point(at: nil); fixture.remove() }
        store.decide(hold.key, .raise)
        await settle { store.card(for: hold).outcome != nil }
        #expect(seams.raises == ["project bravo 8"])
    }

    @Test func raiseOnAnUnknownScopeDoesNothing() async throws {
        let seams = Seams()
        let (store, hold, fixture) = try await start(Self.unknown, seams)
        defer { store.point(at: nil); fixture.remove() }
        store.decide(hold.key, .raise)
        try await Task.sleep(for: .milliseconds(300))
        #expect(seams.raises.isEmpty && seams.decisions.isEmpty && seams.stops.isEmpty)
        #expect(store.card(for: hold).outcome == nil)
        #expect(store.card(for: hold).enabled)
    }

    @Test func aFailedRaiseKeepsTheButtonsAndShowsTheLine() async throws {
        let seams = Seams()
        seams.answer(raise: .failed("database is locked"))
        let (store, hold, fixture) = try await start(Self.worker, seams)
        defer { store.point(at: nil); fixture.remove() }
        store.decide(hold.key, .raise)
        await settle { store.card(for: hold).outcome != nil }
        #expect(store.card(for: hold).outcome == "database is locked")
        #expect(store.card(for: hold).showsButtons)
        #expect(store.card(for: hold).enabled)
        #expect(seams.stops.isEmpty)
    }

    @Test func stopDeniesThenNotifiesOnce() async throws {
        let seams = Seams()
        let (store, hold, fixture) = try await start(Self.worker, seams)
        defer { store.point(at: nil); fixture.remove() }
        store.decide(hold.key, .deny)
        await settle { store.card(for: hold).outcome != nil }
        #expect(seams.decisions == [.deny])
        #expect(seams.stops == ["bravo"])
        #expect(seams.raises.isEmpty)
    }

    @Test func stopOnAnUnknownScopeHoldAlsoStopsTheWorker() async throws {
        let seams = Seams()
        let (store, hold, fixture) = try await start(Self.unknown, seams)
        defer { store.point(at: nil); fixture.remove() }
        store.decide(hold.key, .deny)
        await settle { store.card(for: hold).outcome != nil }
        #expect(seams.stops == ["bravo"])
    }

    @Test func aFailedOrAlreadyDecidedStopNotifiesNobody() async throws {
        for answer in [HoldDecision.failed("boom"), .alreadyDecided] {
            let seams = Seams()
            seams.answer(decide: answer)
            let (store, hold, fixture) = try await start(Self.worker, seams)
            defer { store.point(at: nil); fixture.remove() }
            store.decide(hold.key, .deny)
            await settle { store.card(for: hold).outcome != nil }
            #expect(seams.decisions == [.deny])
            #expect(seams.stops.isEmpty)
        }
    }

    @Test func aDenyOnAnOrdinaryHoldNeverNotifies() async throws {
        let seams = Seams()
        let fixture = FixtureHolds(try FixtureProject.make(withDatabase: false))
        defer { fixture.remove() }
        try fixture.add(id: "toolu_A")
        let store = seams.store()
        defer { store.point(at: nil) }
        store.point(at: fixture.project.path)
        await settle { store.holds.count == 1 }
        let hold = try #require(store.holds.first)
        store.decide(hold.key, .deny)
        await settle { store.card(for: hold).outcome != nil }
        #expect(seams.decisions == [.deny])
        #expect(seams.stops.isEmpty)
    }

    @Test func aStaleHoldGetsNeitherTheRaiseNorTheStop() async throws {
        for choice in [HoldChoice.raise, .deny] {
            let seams = Seams()
            let (store, hold, fixture) = try await start(Self.worker, seams)
            defer { store.point(at: nil); fixture.remove() }
            // Rewritten with another amount before the click is answered: the drawn hash no longer matches.
            try fixture.add(id: "cap-sess-1", tool: "cap", command: Self.project)
            store.decide(hold.key, choice)
            try await Task.sleep(for: .milliseconds(400))
            #expect(seams.raises.isEmpty && seams.decisions.isEmpty && seams.stops.isEmpty)
        }
    }
}
