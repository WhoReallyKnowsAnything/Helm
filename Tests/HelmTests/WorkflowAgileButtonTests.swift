import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Helm

/// D-03/D-04/D-05: the cad-agile press sends the dispatch line built from the displayed agile routing.
@MainActor
struct WorkflowAgileButtonTests {
    private final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var _lines: [String] = []
        var off: String?
        var lines: [String] { lock.lock(); defer { lock.unlock() }; return _lines }
        func add(_ line: String) { lock.lock(); _lines.append(line); lock.unlock() }
    }

    private func started(_ probe: Probe, defaults: UserDefaults) async -> WorkflowStore {
        let store = WorkflowStore(
            source: { _ in .success(WorkflowBoard(milestone: "Agile project", rows: [])) },
            liveness: { _ in probe.off },
            routing: StageRouting(defaults: defaults),
            makeDeliver: { _ in { probe.add($0); return .sent } },
            labels: { _ in .success(["cad-agile"]) })
        store.point(at: "/p", base: "base")
        for _ in 0..<300 where store.panel == nil { try? await Task.sleep(for: .milliseconds(10)) }
        return store
    }

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "WorkflowAgileButtonTests.\(UUID().uuidString)")! }

    @Test func pressSendsTheNoBriefAndBriefLines() async {
        let d = defaults()
        StageRouting(defaults: d).setAgile(.init(model: "sonnet", effort: "low"))
        let probe = Probe()
        let store = await started(probe, defaults: d)
        await store.pressAgile()
        #expect(probe.lines == ["Cadence stage: skill=/cadence:cad-agile model=sonnet effort=low"])

        let second = Probe()
        let other = await started(second, defaults: d)
        await other.pressAgile(brief: "  ")
        await other.pressAgile(brief: "my-design")
        // The blank text is no brief; the second press waits for a row or window.
        #expect(second.lines == ["Cadence stage: skill=/cadence:cad-agile model=sonnet effort=low"])
        #expect(other.message?.contains("cad-agile") == true)

        let third = Probe()
        let brief = await started(third, defaults: d)
        await brief.pressAgile(brief: "my-design")
        #expect(third.lines == ["Cadence stage: skill=/cadence:cad-agile arg=--brief .planning/seldon/my-design model=sonnet effort=low"])
    }

    @Test func aChangedSettingDoesNotChangeTheDisplayedPress() async {
        let d = defaults()
        let probe = Probe()
        let store = await started(probe, defaults: d)
        StageRouting(defaults: d).setAgile(.init(model: "opus", effort: "high"))
        await store.pressAgile()
        #expect(probe.lines == ["Cadence stage: skill=/cadence:cad-agile model=none effort=none"])
    }

    @Test func aHeldWorkerBlocksThePress() async {
        let probe = Probe()
        let store = await started(probe, defaults: defaults())
        store.setRows([WorkerRow(agentId: "cad-agile", status: "running", taskTitle: nil, lastEvent: nil,
                                 createdAt: "2026-11-11 08:00:00")])
        for _ in 0..<300 where store.agileState == nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(store.agileState != nil)
        await store.pressAgile()
        #expect(probe.lines.isEmpty)
        #expect(store.message?.contains("cad-agile") == true)
    }

    @Test func aHeldSeldonWorkerRefusesASecondSeldonPress() async {
        let probe = Probe()
        let store = await started(probe, defaults: defaults())
        let chip = CadenceChip(skill: "/seldon:seldon", phase: nil, argument: "an idea", rule: "r")
        store.setRows([WorkerRow(agentId: "seldon", status: "running", taskTitle: nil, lastEvent: nil,
                                 createdAt: "2026-11-11 08:00:00")])
        await store.pressChip(chip)
        #expect(probe.lines.isEmpty)
        #expect(store.message?.contains("seldon is already held") == true)
        #expect(store.held == "seldon")
    }

    @Test func aBadSlugSendsNothing() async {
        let probe = Probe()
        let store = await started(probe, defaults: defaults())
        await store.pressAgile(brief: "../x")
        #expect(probe.lines.isEmpty)
        #expect(store.message == WorkflowDispatch.Refusal.badBrief("../x").message)
    }

    private func agileBoard() throws -> WorkflowBoard {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("a.sh").path
        try #"case "$1" in step) echo '{"ok":true,"step":"build","sprint":1}';; get) echo '{"ok":true,"values":{"git.release_branch_name":"release/v1"}}';; esac"#.write(toFile: path, atomically: true, encoding: .utf8)
        return WorkflowStore.agileBoard(CadenceLocator.Scripts(node: "/bin/sh", planning: path, config: path, agile: path), project: "/tmp")
    }

    @Test func theAgileBoardWithTheButtonDraws() throws {
        let board = try agileBoard()
        let size = ScreenRenderTests.windowSize
        for dark in [false, true] {
            for state in [nil, WorkflowOverlay.State.running] {
                let view = WorkflowBoardView(board: board, failure: nil, agileState: state)
                let host = NSHostingView(rootView: AnyView(view.background(Ink.background).frame(width: size.width, height: size.height)))
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                #expect(rep.pixelsWide > 0)
            }
        }
    }

    @Test func aMissingWindowSendsNothing() async {
        let probe = Probe()
        probe.off = "No orchestrator window."
        let store = await started(probe, defaults: defaults())
        await store.pressAgile(brief: "my-design")
        #expect(probe.lines.isEmpty)
        #expect(store.message == store.panel?.chipsOff)
        #expect(store.message != nil)
    }
}
