import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct WorkflowAgileBoardTests {
    private func scripts(_ output: String, exit code: Int = 0) throws -> CadenceLocator.Scripts {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("a.sh").path
        try "echo '\(output)'; exit \(code)".write(toFile: path, atomically: true, encoding: .utf8)
        return CadenceLocator.Scripts(node: "/bin/sh", planning: path, config: path, agile: path)
    }

    @Test func aReleaseBoardHoldsThePanelDataAndTheSeldonChip() throws {
        let board = WorkflowStore.agileBoard(
            try scripts(#"{"ok":true,"release":"Alpha","next":{"id":"E-01","name":"First","step":"refine"}}"#), project: "/tmp")
        #expect(board.milestone == "Alpha")
        #expect(board.rows.isEmpty && board.chips.map(\.label) == ["seldon"] && board.status == nil && board.audit == nil && board.health == nil)
        guard case .success(let agile)? = board.agile else { Issue.record("no agile result"); return }
        #expect(agile.release == "Alpha")
    }

    @Test func noReleaseGivesTheDefaultMilestone() throws {
        let board = WorkflowStore.agileBoard(try scripts(#"{"ok":true,"release":null,"next":null}"#), project: "/tmp")
        #expect(board.milestone == "Agile project")
        guard case .success(let agile)? = board.agile else { Issue.record("no agile result"); return }
        #expect(agile.release == nil)
    }

    @Test func aFailedRunStaysInsideTheBoard() throws {
        let board = WorkflowStore.agileBoard(
            try scripts(#"{"ok":false,"reason":"release-damaged"}"#, exit: 1), project: "/tmp")
        guard case .failure(let failure)? = board.agile else { Issue.record("expected failure"); return }
        #expect(failure.reason.contains("release-damaged"))
        #expect(board.milestone == "Agile project")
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

    @Test func agileAndOldBoardsBothDraw() throws {
        let agile = WorkflowStore.agileBoard(
            try scripts(#"{"ok":true,"release":"Alpha","next":{"id":"E-01","name":"First","step":"refine"}}"#), project: "/tmp")
        for dark in [false, true] {
            #expect(try snap(WorkflowBoardView(board: agile, failure: nil), dark: dark).pixelsWide > 0)
            #expect(try snap(WorkflowBoardView(board: WorkflowBoardFixture.board, failure: nil,
                                               panel: WorkflowBoardFixture.panel), dark: dark).pixelsWide > 0)
        }
    }

    @Test func theFixtureBoardIsOldPath() {
        #expect(WorkflowBoardFixture.board.agile == nil)
    }

    @Test func aStoreFedAnAgileBoardHasAPanel() async throws {
        let board = WorkflowStore.agileBoard(try scripts(#"{"ok":true,"release":null,"next":null}"#), project: "/tmp")
        let store = WorkflowStore(
            source: { _ in .success(board) }, liveness: { _ in nil },
            routing: StageRouting(defaults: UserDefaults(suiteName: "WorkflowAgileBoardTests.\(UUID().uuidString)")!),
            makeDeliver: { _ in { _ in .sent } })
        store.point(at: "/p", base: "base")
        for _ in 0..<300 where store.panel == nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(store.board?.agile != nil)
        #expect(store.panel != nil)
    }
}
