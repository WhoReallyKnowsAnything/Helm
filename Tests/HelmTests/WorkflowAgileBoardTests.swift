import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct WorkflowAgileBoardTests {
    private static let nextBuild = #"{"ok":true,"step":"build","sprint":2,"warnings":[]}"#
    private static let releaseOpen = #"{"ok":true,"values":{"git.release_branch_name":"release/v1.2"}}"#
    private static let releaseNone = #"{"ok":true,"values":{"git.release_branch_name":null}}"#
    private static let openRelease = (next: nextBuild, get: releaseOpen)
    private static let noRelease = (next: #"{"ok":true,"step":"nothing","warnings":[]}"#, get: releaseNone)

    /// One stub for both scripts: `next` answers the agile step, `get` the release name.
    private func scripts(_ answers: (next: String, get: String), exit code: Int = 0) throws -> CadenceLocator.Scripts {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("a.sh").path
        try "case \"$1\" in step) echo '\(answers.next)';; get) echo '\(answers.get)';; esac; exit \(code)"
            .write(toFile: path, atomically: true, encoding: .utf8)
        return CadenceLocator.Scripts(node: "/bin/sh", planning: path, config: path, agile: path)
    }

    @Test func aReleaseBoardHoldsThePanelDataAndTheSeldonChip() throws {
        let board = WorkflowStore.agileBoard(try scripts(Self.openRelease), project: "/tmp")
        #expect(board.milestone == "release/v1.2")
        #expect(board.rows.isEmpty && board.chips.map(\.label) == ["seldon"] && board.status == nil && board.audit == nil && board.health == nil)
        guard case .success(let agile)? = board.agile else { Issue.record("no agile result"); return }
        #expect(agile.release == "release/v1.2" && agile.step == "build" && agile.sprint == 2)
    }

    @Test func noReleaseGivesTheDefaultMilestone() throws {
        let board = WorkflowStore.agileBoard(try scripts(Self.noRelease), project: "/tmp")
        #expect(board.milestone == "Agile project")
        guard case .success(let agile)? = board.agile else { Issue.record("no agile result"); return }
        #expect(agile.release == nil)
    }

    @Test func aFailedRunStaysInsideTheBoard() throws {
        let board = WorkflowStore.agileBoard(
            try scripts((next: #"{"ok":false,"reason":"release-damaged"}"#, get: Self.releaseNone), exit: 1), project: "/tmp")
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
        let agile = WorkflowStore.agileBoard(try scripts(Self.openRelease), project: "/tmp")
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
        let board = WorkflowStore.agileBoard(try scripts(Self.noRelease), project: "/tmp")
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
