import AppKit
import SwiftUI
import Testing
@testable import Helm

/// The board over a real WorkflowStore (D-02, D-11, D-13): the worker state comes from the store.
@MainActor
struct WorkflowBoardLiveTests {
    private let clock = Date()
    private static let reason = "no planning folder"

    private func row(_ label: String, _ status: String, worktree: String = "/p/.claude/worktrees/w") -> WorkerRow {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return WorkerRow(agentId: label, status: status, taskTitle: nil, lastEvent: nil,
                         worktreePath: worktree, createdAt: format.string(from: clock.addingTimeInterval(-3600)))
    }

    private func store(source: @escaping WorkflowSource, live: Set<String> = []) -> WorkflowStore {
        let clock = clock
        return WorkflowStore(
            source: source, liveness: { _ in nil },
            routing: StageRouting(defaults: UserDefaults(suiteName: UUID().uuidString)!),
            labels: { _ in .success(live) }, now: { clock })
    }

    private func wait(_ done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func snap<V: View>(_ view: V, dark: Bool) throws -> NSBitmapImageRep {
        let size = ScreenRenderTests.windowSize
        let host = NSHostingView(rootView: AnyView(view.background(Ink.background).frame(width: size.width, height: size.height)))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    private func png(_ rep: NSBitmapImageRep) throws -> Data {
        try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func aRealStoreAndALiveWorkerDrawOnTheBoard() async throws {
        let shown = WorkflowBoardFixture.board
        let store = store(source: { _ in .success(shown) }, live: ["cad-agile"])
        store.point(at: "/p", base: "base")
        await wait { store.panel != nil }
        store.setRows([row("cad-agile", "running")])
        await wait { store.agileState == .running }
        #expect(store.agileState == .running)

        try FileManager.default.createDirectory(at: RenderSupport.out, withIntermediateDirectories: true)
        for dark in [false, true] {
            let view = WorkflowBoardView(board: store.board, failure: store.failure, panel: store.panel,
                                         agileState: store.agileState)
            let rep = try snap(view, dark: dark)
            let url = RenderSupport.out.appendingPathComponent("phase2-live-board-\(dark ? "dark" : "light").png")
            try png(rep).write(to: url)
            #expect(FileManager.default.fileExists(atPath: url.path))
            #expect(rep.pixelsWide > 0 && RenderSupport.distinctColours(rep) > 1, "\(dark ? "dark" : "light") blank")
        }
    }

    @Test func aFailedRefreshGivesTheBoardOnlyTheReason() async throws {
        let store = store(source: { _ in .failure(.init(reason: Self.reason)) })
        store.point(at: "/p", base: "base")
        await wait { store.failure != nil }
        #expect(store.failure == Self.reason)
        #expect(store.board == nil)
        for dark in [false, true] {
            let fromStore = WorkflowBoardView(board: store.board, failure: store.failure)
            let nilBoard = WorkflowBoardView(board: nil, failure: Self.reason)
            #expect(try png(snap(fromStore, dark: dark)) == png(snap(nilBoard, dark: dark)))
        }
    }

    // D-10: progress comes from the store, so the board source runs no Cadence call and reads no disk.
    @Test func structuralBoardSourceRunsNoProcessAndReadsNoDisk() throws {
        let text = try String(contentsOfFile: "Sources/Helm/WorkflowBoardView.swift", encoding: .utf8)
        for word in ["ProcessRunner", "CadenceAgile.run", "FileManager", "contentsOfFile"] {
            #expect(!text.contains(word), "the board view contains \(word)")
        }
    }
}
