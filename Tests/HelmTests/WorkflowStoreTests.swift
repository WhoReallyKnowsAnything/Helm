import Foundation
import Combine
import Testing
@testable import Helm

/// Counts source calls and holds the first one open until released.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls = 0
    let release = DispatchSemaphore(value: 0)
    var holdFirst = false
    var calls: Int { lock.lock(); defer { lock.unlock() }; return _calls }
    func enter() -> Int { lock.lock(); defer { lock.unlock() }; _calls += 1; return _calls }
}

/// An agile board at the given step, with the roles read and no config check.
private func agileBoard(step: String = "plan", chips: [CadenceChip] = []) -> WorkflowBoard {
    let roles = Dictionary(uniqueKeysWithValues: CadenceConfig.agents.map { ($0, CadenceConfig.Role(model: "sonnet", effort: "medium")) })
    return WorkflowBoard(title: "Agile project", agile: .success(CadenceAgile(release: nil, step: step, sprint: 1)),
                         config: .success(CadenceConfig(roles: roles)), chips: chips)
}

private let docsVerify = CadenceChip(skill: "/cadence:cad-docs-verify", rule: "board rule: x")

private func workerRow(_ label: String, _ status: String, createdAt: String = "2026-11-11 08:00:00") -> WorkerRow {
    WorkerRow(agentId: label, status: status, taskTitle: nil, lastEvent: nil, createdAt: createdAt)
}

@MainActor @Suite struct WorkflowStoreTests {
    private func settle(_ until: () -> Bool) async {
        for _ in 0..<300 where !until() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func aWriteToTheSettingsFileRefreshesUntilTheStoreIsReleased() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let settings = dir.appendingPathComponent("config.json")
        try "{}".write(to: settings, atomically: true, encoding: .utf8)
        let calls = Gate()
        let store = WorkflowStore(source: { _ in
            _ = calls.enter()
            return .success(WorkflowBoard(title: "m"))
        }, settingsFile: settings.path)
        store.point(at: "/p")
        await settle { store.board != nil }
        let before = calls.calls
        try #"{"projects":{}}"#.write(to: settings, atomically: true, encoding: .utf8)
        await settle { calls.calls > before }
        #expect(calls.calls > before)
        store.point(at: nil)
        let released = calls.calls
        try "{}".write(to: settings, atomically: true, encoding: .utf8)
        try await Task.sleep(for: .milliseconds(600))
        #expect(calls.calls == released)
    }

    @Test func refreshPublishesAndNilClears() async {
        let store = WorkflowStore(source: { _ in .success(WorkflowBoard(title: "m")) })
        store.point(at: "/p")
        await settle { store.board != nil }
        #expect(store.board?.title == "m")
        store.point(at: nil)
        #expect(store.board == nil)
    }

    @Test func chipsPublishOnTheBoard() async {
        let shown = agileBoard(chips: CadenceChips.make(release: "v1", seldonFolders: []))
        let store = WorkflowStore(source: { _ in .success(shown) })
        store.point(at: "/p")
        await settle { store.board != nil }
        #expect(store.board?.chips.map(\.skill) == [
            "/cadence:cad-release", "/cadence:cad-land", "/cadence:cad-docs-verify", "/seldon:seldon"])
    }

    @Test func aConfigFailureKeepsTheAgilePanelAndTheCheckPublishesRows() async throws {
        let ok = try CadenceConfigCheck.parse(
            #"{"ok":true,"values":{"workflow.plan_check":true,"review.triggers.plan.gate":"advisory","review.triggers.diff.gate":"blocking"},"warnings":["retired key"]}"#).get()
        #expect(ok.rows.map(\.key) == CadenceConfigCheck.recommended.map(\.key))
        #expect(ok.rows.filter(\.differs).map(\.key) == ["review.triggers.diff.gate"])
        var failed = agileBoard()
        failed.config = .failure(.init(reason: "roles broke"))
        failed.configCheck = .failure(.init(reason: "config broke"))
        let shown = failed
        let store = WorkflowStore(source: { _ in .success(shown) }, liveness: { _ in nil })
        store.point(at: "/p")
        await settle { store.board != nil }
        #expect(store.board?.agile == agileBoard().agile)
        #expect(store.board?.configCheck == .failure(.init(reason: "config broke")))
        #expect(store.panel?.button == .enabled)
    }

    @Test func anUnchangedBoardPublishesNothingAndAFailedRefreshShowsNoBoard() async {
        let calls = Gate()
        let shown = agileBoard()
        let store = WorkflowStore(source: { _ in
            _ = calls.enter()
            return calls.calls < 3 ? .success(shown) : .failure(.init(reason: "node broke"))
        })
        store.point(at: "/p")
        await settle { store.board != nil }
        var published = 0
        let watch = store.$board.dropFirst().sink { _ in published += 1 }
        store.requestRefresh()
        await settle { calls.calls >= 2 }
        await settle { false }
        #expect(published == 0)
        store.requestRefresh()
        await settle { store.failure != nil }
        #expect(store.failure == "node broke")
        #expect(store.board == nil)
        watch.cancel()
    }

    @Test func failureShowsReasonAndNoBoard() async {
        let store = WorkflowStore(source: { _ in .failure(.init(reason: "no node")) })
        store.point(at: "/p")
        await settle { store.failure != nil }
        #expect(store.failure == "no node")
        #expect(store.board == nil)
    }

    @Test func staleGenerationIsDropped() async {
        let gate = Gate()
        let store = WorkflowStore(source: { project in
            if project == "/old" { gate.release.wait() }
            return .success(WorkflowBoard(title: project))
        })
        store.point(at: "/old")
        store.point(at: "/new")
        gate.release.signal()
        await settle { store.board != nil }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(store.board?.title == "/new")
    }

    @Test func requestDuringRefreshGivesExactlyOneMore() async {
        let gate = Gate()
        let store = WorkflowStore(source: { _ in
            if gate.enter() == 1 { gate.release.wait() }
            return .success(WorkflowBoard(title: "m"))
        })
        store.point(at: "/p")
        await settle { gate.calls == 1 }
        store.requestRefresh()
        store.requestRefresh()
        store.requestRefresh()
        gate.release.signal()
        await settle { gate.calls >= 2 }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(gate.calls == 2)
    }

    @Test func liveSourceOnAFolderWithoutPlanningGivesAReason() {
        let dir = NSTemporaryDirectory()
        guard case .failure(let problem) = WorkflowStore.liveSource(dir) else { Issue.record("expected failure"); return }
        #expect(problem.reason.contains(".planning"))
    }
}

/// Records deliveries, source calls and the liveness answer of a stub.
private final class Probe: @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    private var _sourceCalls = 0
    private var _off: String?
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return _lines }
    var sourceCalls: Int { lock.lock(); defer { lock.unlock() }; return _sourceCalls }
    var off: String? {
        get { lock.lock(); defer { lock.unlock() }; return _off }
        set { lock.lock(); _off = newValue; lock.unlock() }
    }
    func add(_ line: String) { lock.lock(); _lines.append(line); lock.unlock() }
    func countSource() { lock.lock(); _sourceCalls += 1; lock.unlock() }
}

@MainActor @Suite struct WorkflowPanelTests {
    private func store(_ board: WorkflowBoard, _ probe: Probe, defaults: UserDefaults? = nil,
                       labels: @escaping WorkflowLabels = WorkflowStore.liveLabels) -> WorkflowStore {
        let suite = defaults ?? UserDefaults(suiteName: "WorkflowPanelTests.\(UUID().uuidString)")!
        return WorkflowStore(
            source: { _ in probe.countSource(); return .success(board) },
            liveness: { _ in probe.off },
            routing: StageRouting(defaults: suite),
            makeDeliver: { _ in { probe.add($0); return .sent } },
            labels: labels)
    }

    private func start(_ store: WorkflowStore) async {
        store.point(at: "/p", base: "base")
        for _ in 0..<300 where store.panel == nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func nextSendsOneUtilityLine() async {
        let probe = Probe()
        let store = store(agileBoard(), probe)
        await start(store)
        await store.press()
        #expect(probe.lines == ["Cadence stage: skill=/cadence:cad-next model=opus effort=medium"])
        #expect(store.message == "Sent the line for cad-next.")
    }

    @Test func nextIsOffWithItsReasonAndSendsNothing() async {
        var notAgile = agileBoard()
        notAgile.agile = nil
        var broke = agileBoard()
        broke.agile = .failure(.init(reason: "agile broke"))
        let cases: [(WorkflowBoard, String)] = [
            (notAgile, "This project is not on Cadence's agile path."), (broke, "agile broke"),
            (agileBoard(step: "nothing"), "Nothing waits."),
        ]
        for (board, reason) in cases {
            let probe = Probe()
            let store = store(board, probe)
            await start(store)
            #expect(store.panel?.button == .off(reason))
            await store.press()
            #expect(probe.lines.isEmpty)
        }
    }

    @Test func noDashboardWindowTurnsTheButtonOffAndNamesTheBase() async {
        let probe = Probe()
        probe.off = "No orchestrator window to send to for base."
        let store = store(agileBoard(), probe)
        await start(store)
        #expect(store.panel?.button == .off("No orchestrator window to send to for base."))
        await store.press()
        #expect(probe.lines.isEmpty)
    }

    @Test func windowsChangeFlipsTheButtonWithoutASourceRun() async {
        let probe = Probe()
        probe.off = "No orchestrator window to send to for base."
        let store = store(agileBoard(), probe)
        await start(store)
        let before = probe.sourceCalls
        probe.off = nil
        store.recheckLive()
        for _ in 0..<300 where store.panel?.button != .enabled { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(store.panel?.button == .enabled)
        #expect(probe.sourceCalls == before)
    }

    @Test func aLivenessErrorShowsItsText() async {
        let probe = Probe()
        probe.off = "Could not ask tmux about base: boom"
        let store = store(agileBoard(), probe)
        await start(store)
        #expect(store.panel?.button == .off("Could not ask tmux about base: boom"))
    }

    @Test func chipPressDeliversOneUtilityLineFromTheDisplayedEntry() async {
        let probe = Probe()
        let defaults = UserDefaults(suiteName: "WorkflowPanelTests.\(UUID().uuidString)")!
        let store = store(agileBoard(), probe, defaults: defaults)
        await start(store)
        StageRouting(defaults: defaults).setUtility(.init(model: "haiku", effort: "low"))
        await store.pressChip(docsVerify)
        #expect(probe.lines == ["Cadence stage: skill=/cadence:cad-docs-verify model=opus effort=medium"])
    }

    @Test func textChipLineAndSecondPressRefusal() async {
        let probe = Probe()
        let store = store(agileBoard(), probe)
        await start(store)
        await store.pressChip(.init(skill: "/cadence:cad-spike", argument: "Does X work?", rule: "r"))
        await store.pressChip(.init(skill: "/cadence:cad-spike", argument: "--force", rule: "r"))
        #expect(probe.lines == ["Cadence stage: skill=/cadence:cad-spike arg=Does X work? model=opus effort=medium"])

        let heldProbe = Probe()
        let heldStore = self.store(agileBoard(), heldProbe)
        await start(heldStore)
        heldStore.setRows([workerRow("cad-spike", "running")])
        await heldStore.pressChip(.init(skill: "/cadence:cad-spike", argument: "Another?", rule: "r"))
        #expect(heldProbe.lines.isEmpty && heldStore.message?.contains("cad-spike") == true)
    }

    @Test func heldChipLabelAndNoLiveWindowDeliverNothing() async {
        let probe = Probe()
        let store = store(agileBoard(), probe)
        await start(store)
        store.setRows([workerRow("cad-docs-verify", "running")])
        await store.pressChip(docsVerify)
        #expect(probe.lines.isEmpty)
        #expect(store.message?.contains("cad-docs-verify") == true)

        let off = Probe()
        off.off = "No orchestrator window."
        let offStore = self.store(agileBoard(), off)
        await start(offStore)
        await offStore.pressChip(docsVerify)
        #expect(off.lines.isEmpty)
        #expect(offStore.message == "No orchestrator window.")
    }

    @Test func doubleChipPressDeliversOneLine() async {
        let probe = Probe()
        let release = DispatchSemaphore(value: 0)
        let board = agileBoard()
        let store = WorkflowStore(
            source: { _ in .success(board) }, liveness: { _ in nil },
            routing: StageRouting(defaults: UserDefaults(suiteName: UUID().uuidString)!),
            makeDeliver: { _ in { probe.add($0); release.wait(); return .sent } })
        await start(store)
        // The stub holds the first send in flight, so the second press always meets the in-flight guard.
        let first = Task { await store.pressChip(docsVerify) }
        for _ in 0..<300 where probe.lines.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        await store.pressChip(docsVerify)
        release.signal()
        await first.value
        #expect(probe.lines.count == 1)
    }

    private func configBoard(flagged: Set<String>) -> WorkflowBoard {
        var b = agileBoard()
        let rows = CadenceConfigCheck.recommended.map { entry in
            CadenceConfigCheck.Row(key: entry.key, current: flagged.contains(entry.key) ? nil : entry.value,
                                   recommended: entry.value, differs: flagged.contains(entry.key))
        }
        b.configCheck = .success(CadenceConfigCheck(rows: rows, warnings: []))
        return b
    }

    private func check(_ b: WorkflowBoard) -> CadenceConfigCheck? {
        if case .success(let found)? = b.configCheck { return found }
        return nil
    }

    @Test func configFixPressDeliversOnePairLineAndUnflaggedHasNone() async {
        let probe = Probe()
        let b = configBoard(flagged: ["workflow.plan_check", "review.triggers.diff.gate"])
        let store = store(b, probe)
        await start(store)
        let found = check(b)!
        #expect(found.fixChip(key: "review.triggers.plan.gate") == nil)
        await store.pressChip(found.fixChip(key: "workflow.plan_check")!)
        // Both chips share the cad-config label: show then end the first worker so its pending state clears.
        let cfgRow = { (status: String) in WorkerRow(agentId: "cad-config", status: status, taskTitle: nil, lastEvent: nil,
                                                      createdAt: "2026-11-11 08:00:00") }
        store.setRows([cfgRow("running")])
        store.setRows([cfgRow("dead")])
        await store.pressChip(found.fixChip(key: "review.triggers.diff.gate")!)
        #expect(probe.lines == [
            "Cadence stage: skill=/cadence:cad-config arg=workflow.plan_check=true model=opus effort=medium",
            "Cadence stage: skill=/cadence:cad-config arg=review.triggers.diff.gate=off model=opus effort=medium",
        ])
        #expect(probe.lines.allSatisfy { !$0.contains("--global") })
    }

    @Test func fixAllHoldsEveryFlaggedPairInOneLine() async {
        let probe = Probe()
        let b = configBoard(flagged: ["workflow.plan_check", "review.triggers.diff.gate"])
        let store = store(b, probe)
        await start(store)
        await store.pressChip(check(b)!.fixAllChip()!)
        #expect(probe.lines == ["Cadence stage: skill=/cadence:cad-config arg=workflow.plan_check=true review.triggers.diff.gate=off model=opus effort=medium"])
        #expect(check(configBoard(flagged: ["workflow.plan_check"]))!.fixAllChip() == nil)
        #expect(check(configBoard(flagged: []))!.fixAllChip() == nil)
    }

    @Test func diffGateFixCarriesOff() async {
        let probe = Probe()
        let b = configBoard(flagged: ["review.triggers.diff.gate"])
        let store = store(b, probe)
        await start(store)
        await store.pressChip(check(b)!.fixChip(key: "review.triggers.diff.gate")!)
        #expect(probe.lines == ["Cadence stage: skill=/cadence:cad-config arg=review.triggers.diff.gate=off model=opus effort=medium"])
    }

    @Test func configFixWithNoLiveWindowDeliversNothingAndDoubleDeliversOne() async {
        let off = Probe()
        off.off = "No orchestrator window."
        let b = configBoard(flagged: ["workflow.plan_check"])
        let offStore = store(b, off)
        await start(offStore)
        await offStore.pressChip(check(b)!.fixChip(key: "workflow.plan_check")!)
        #expect(off.lines.isEmpty)

        let probe = Probe()
        // A slow delivery keeps the first press in flight, so the second meets the one-send-at-a-time guard.
        let store = WorkflowStore(
            source: { _ in .success(b) }, liveness: { _ in nil },
            routing: StageRouting(defaults: UserDefaults(suiteName: "WorkflowPanelTests.\(UUID().uuidString)")!),
            makeDeliver: { _ in { Thread.sleep(forTimeInterval: 0.2); probe.add($0); return .sent } })
        await start(store)
        let fix = check(b)!.fixChip(key: "workflow.plan_check")!
        async let first: Void = store.pressChip(fix)
        async let second: Void = store.pressChip(fix)
        _ = await (first, second)
        #expect(probe.lines.count == 1)
    }
}

private final class OverlayProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var _labels: Result<Set<String>, SessionCheckFailure> = .success([])
    private var _lines: [String] = []
    private var _kills: [String] = []
    private var _gate: DispatchSemaphore?
    /// When set, the labels closure waits on it, so a test sees the state before the tmux answer.
    var gate: DispatchSemaphore? {
        get { lock.lock(); defer { lock.unlock() }; return _gate }
        set { lock.lock(); _gate = newValue; lock.unlock() }
    }
    var labels: Result<Set<String>, SessionCheckFailure> {
        get { lock.lock(); defer { lock.unlock() }; return _labels }
        set { lock.lock(); _labels = newValue; lock.unlock() }
    }
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return _lines }
    var kills: [String] { lock.lock(); defer { lock.unlock() }; return _kills }
    func add(_ line: String) { lock.lock(); _lines.append(line); lock.unlock() }
    func kill(_ label: String) { lock.lock(); _kills.append(label); lock.unlock() }
}

@MainActor @Suite struct WorkflowOverlayStoreTests {
    private func row(_ label: String, _ status: String, age: TimeInterval = 3600) -> WorkerRow {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return workerRow(label, status, createdAt: format.string(from: clock.addingTimeInterval(-age)))
    }

    /// One fixed instant for the row ages and the store, so a slow run cannot age a young row past the starting window.
    private let clock = Date()

    private func store(_ probe: OverlayProbe, kill: WorkflowKill? = nil) -> WorkflowStore {
        let board = agileBoard()
        let clock = clock
        return WorkflowStore(
            source: { _ in .success(board) }, liveness: { _ in nil },
            routing: StageRouting(defaults: UserDefaults(suiteName: UUID().uuidString)!),
            makeDeliver: { _ in { probe.add($0); return .sent } },
            labels: { _ in probe.gate?.wait(); return probe.labels },
            kill: kill ?? { label, _ in
                Thread.sleep(forTimeInterval: 0.2)
                probe.kill(label)
                return MergeReview.Run(output: "", status: 0, failure: nil)
            },
            now: { clock })
    }

    private func start(_ store: WorkflowStore) async {
        store.point(at: "/p", base: "base")
        for _ in 0..<300 where store.panel == nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func settle(_ until: () -> Bool) async {
        for _ in 0..<300 where !until() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func emptyLivenessTurnsTheAgileWorkerDeadWithNoSourceRun() async {
        let probe = OverlayProbe()
        probe.labels = .success(["cad-agile"])
        let store = store(probe)
        await start(store)
        store.setRows([row("cad-agile", "running")])
        await settle { store.agileState == .running }
        #expect(store.agileState == .running)
        probe.labels = .success([])
        store.recheckWorkers()
        await settle { store.agileState == .dead }
        #expect(store.agileState == .dead)
    }

    @Test func aLivenessErrorGivesAReasonAndAnOffButton() async {
        let probe = OverlayProbe()
        probe.labels = .failure(.init(reason: "tmux timed out"))
        let store = store(probe)
        await start(store)
        store.recheckWorkers()
        await settle { store.panel?.button == .off("tmux timed out") }
        #expect(store.panel?.button == .off("tmux timed out"))
        await store.press()
        #expect(probe.lines.isEmpty)
    }

    @Test func aHeldRowHoldsBeforeTmuxAnswers() async {
        let probe = OverlayProbe()
        let gate = DispatchSemaphore(value: 0)
        probe.gate = gate
        probe.labels = .success(["cad-agile"])
        let store = store(probe)
        store.point(at: "/p", base: "base")
        store.setRows([row("cad-agile", "running")])
        await settle { store.panel != nil }
        #expect(store.agileState == .running)
        await store.pressAgile()
        #expect(probe.lines.isEmpty)
        gate.signal()
    }

    @Test func deadLabelsListsADeadRowOnlyWhileItsWindowIsGone() async {
        let probe = OverlayProbe()
        probe.labels = .success([])
        let store = store(probe)
        await start(store)
        store.setRows([row("cad-agile", "running")])
        await settle { store.deadLabels.contains("cad-agile") }
        #expect(store.deadLabels == ["cad-agile"])
        probe.labels = .success(["cad-agile"])
        store.recheckWorkers()
        await settle { store.deadLabels.isEmpty }
        #expect(store.deadLabels.isEmpty)
    }

    @Test func endedLabelsListsAFinishedRowOnlyWhileItsWindowIsGone() async {
        let probe = OverlayProbe()
        probe.labels = .success([])
        let store = store(probe)
        await start(store)
        store.setRows([row("cad-agile", "done")])
        await settle { store.endedLabels.contains("cad-agile") }
        #expect(store.endedLabels == ["cad-agile"])
        #expect(store.deadLabels.isEmpty)
        probe.labels = .success(["cad-agile"])
        store.recheckWorkers()
        await settle { store.endedLabels.isEmpty }
        #expect(store.endedLabels.isEmpty)
    }

    @Test func waitingAndDeadBlockThePressAndMergedDoesNot() async {
        for (status, expected) in [("done", WorkflowOverlay.State.waitingForMerge), ("running", .dead)] {
            let probe = OverlayProbe()
            let store = store(probe)
            await start(store)
            store.setRows([row("cad-agile", status)])
            await settle { store.agileState == expected }
            #expect(store.agileState == expected)
            await store.pressAgile()
            #expect(probe.lines.isEmpty)
        }
        let probe = OverlayProbe()
        let store = store(probe)
        await start(store)
        store.setRows([row("cad-agile", "merged")])
        store.recheckWorkers()
        await settle { store.agileState == nil }
        await store.pressAgile()
        #expect(probe.lines.count == 1)
    }

    @Test func clearKillsTheLabelOnceAndADoublePressRunsOnce() async {
        let probe = OverlayProbe()
        let store = store(probe)
        await start(store)
        store.setRows([row("cad-agile", "running")])
        await settle { store.agileState == .dead }
        async let first: Void = store.clear("cad-agile")
        async let second: Void = store.clear("cad-agile")
        _ = await (first, second)
        #expect(probe.kills == ["cad-agile"])
        store.setRows([row("cad-agile", "dead")])
        await settle { store.agileState == nil }
        #expect(store.agileState == nil)
    }

    @Test func aFailedClearKeepsTheDeadStateAndShowsTheOutput() async {
        let probe = OverlayProbe()
        let store = store(probe, kill: { _, _ in MergeReview.Run(output: "kill refused", status: 1, failure: nil) })
        await start(store)
        store.setRows([row("cad-agile", "running")])
        await settle { store.agileState == .dead }
        await store.clear("cad-agile")
        #expect(store.agileState == .dead)
        #expect(store.message?.contains("kill refused") == true)
    }

    private let fixChip = CadenceChip(skill: "/cadence:cad-config", argument: "workflow.plan_check=true", rule: "x")

    @Test func configWorkerHoldsTheFixButtonsByStateAndMergedReleasesThem() async {
        let cases: [(WorkerRow, Set<String>, WorkflowOverlay.State?)] = [
            (row("cad-config", "running", age: 2), [], .running),
            (row("cad-config", "running"), ["cad-config"], .running),
            (row("cad-config", "done"), [], .waitingForMerge),
            (row("cad-config", "running"), [], .dead),
            (row("cad-config", "merged"), [], nil),
        ]
        for (workerRow, live, expected) in cases {
            let probe = OverlayProbe()
            probe.labels = .success(live)
            let store = store(probe)
            await start(store)
            store.setRows([workerRow])
            await settle { store.panel?.configHold == expected }
            #expect(store.panel?.configHold == expected)
            await store.pressChip(fixChip)
            if expected == nil {
                #expect(probe.lines.count == 1)
            } else {
                #expect(probe.lines.isEmpty)
                #expect(store.held == "cad-config")
                #expect(store.message?.contains("cad-config") == true)
            }
        }
    }

    @Test func aHeldLabelDeliversNothingOffersClearThenDeliversOnceAfterClear() async {
        let probe = OverlayProbe()
        let store = store(probe)
        await start(store)
        store.setRows([row("cad-agile", "blocked")])
        await store.pressAgile()
        #expect(probe.lines.isEmpty)
        #expect(store.held == "cad-agile")
        #expect(store.message?.contains("cad-agile") == true && store.message?.contains("blocked") == true)
        store.setRows([row("cad-agile", "dead")])
        #expect(store.held == nil)
        await store.pressAgile()
        #expect(probe.lines.count == 1)
    }
}

private final class SendProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    private var _fail = false
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return _lines }
    var fail: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _fail }
        set { lock.lock(); _fail = newValue; lock.unlock() }
    }
    func send(_ line: String) -> InboxDelivery.Outcome {
        lock.lock(); defer { lock.unlock() }
        if _fail { return .failed("boom") }
        _lines.append(line)
        return .sent
    }
}

private final class MovableClock { var date = Date() }

/// FIX-01: a sent stage line counts as pending until its worker row or window shows, so a second press sends nothing.
@MainActor @Suite struct WorkflowPendingSendTests {
    private let clock = MovableClock()

    private func row(_ label: String, _ status: String) -> WorkerRow {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return workerRow(label, status, createdAt: format.string(from: clock.date.addingTimeInterval(-3600)))
    }

    private func store(_ probe: SendProbe) -> WorkflowStore {
        let shown = agileBoard(), clock = clock
        return WorkflowStore(
            source: { _ in .success(shown) }, liveness: { _ in nil },
            routing: StageRouting(defaults: UserDefaults(suiteName: UUID().uuidString)!),
            makeDeliver: { _ in { probe.send($0) } },
            labels: { _ in .success([]) }, now: { clock.date })
    }

    private func start(_ store: WorkflowStore, folder: String = "/p", base: String = "base") async {
        store.point(at: folder, base: base)
        for _ in 0..<300 where store.panel == nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func oneNextPressSendsOnceAndTwoMoreSendNothing() async {
        let probe = SendProbe()
        let store = store(probe)
        await start(store)
        await store.press()
        #expect(probe.lines.count == 1)
        #expect(store.message?.contains("cad-next") == true)
        await store.press()
        await store.press()
        #expect(probe.lines.count == 1)
    }

    @Test func aHeldRowEndsThePendingState() async {
        let probe = SendProbe()
        let store = store(probe)
        await start(store)
        await store.press()
        store.setRows([row("cad-next", "running")])
        store.setRows([row("cad-next", "dead")])
        for _ in 0..<300 where store.panel?.button != .enabled { try? await Task.sleep(for: .milliseconds(10)) }
        await store.press()
        #expect(probe.lines.count == 2)
    }

    @Test func nextButtonIsOffWhilePendingAndReturnsWithTheHeldRow() async {
        let probe = SendProbe()
        let store = store(probe)
        await start(store)
        #expect(store.panel?.button == .enabled)
        await store.press()
        #expect(store.panel?.button == .off("Sent the line for cad-next."))
        #expect(store.message == "Sent the line for cad-next.")
        store.setRows([row("cad-next", "running")])
        store.setRows([row("cad-next", "dead")])
        for _ in 0..<300 where store.panel?.button != .enabled { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(store.panel?.button == .enabled)
    }

    @Test func aFailedDeliveryLeavesNothingPending() async {
        let probe = SendProbe()
        probe.fail = true
        let store = store(probe)
        await start(store)
        await store.press()
        #expect(probe.lines.isEmpty)
        probe.fail = false
        await store.press()
        #expect(probe.lines.count == 1)
    }

    @Test func chipsAreGuardedAndThePendingStateEndsAfterTheTimeout() async {
        let probe = SendProbe()
        let store = store(probe)
        await start(store)
        await store.pressChip(docsVerify)
        await store.pressChip(docsVerify)
        #expect(probe.lines.count == 1)
        #expect(store.message?.contains("already sent") == true)
        clock.date = clock.date.addingTimeInterval(61)
        await store.pressChip(docsVerify)
        #expect(probe.lines.count == 2)
    }

    @Test func pointingAtAnotherProjectDropsThePendingState() async {
        let probe = SendProbe()
        let store = store(probe)
        await start(store)
        await store.press()
        await start(store, folder: "/q", base: "other")
        await store.press()
        #expect(probe.lines.count == 2)
    }
}
