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

    private func project(path: String) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agileboard-\(UUID().uuidString)")
        let records = dir.appendingPathComponent(".planning/records")
        try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
        try #"{"path":"\#(path)"}"#.write(to: records.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        return dir.path
    }

    @Test func aReleaseBoardHoldsThePanelDataAndItsChips() throws {
        let board = WorkflowStore.liveBoard(try scripts(Self.openRelease), project: try project(path: "agile"))
        #expect(board.title == "Agile project")
        #expect(board.chips.map(\.label) == ["cad-release", "cad-land", "cad-docs-verify", "seldon"])
        guard case .success(let agile)? = board.agile else { Issue.record("no agile result"); return }
        #expect(agile.release == "release/v1.2" && agile.step == "build" && agile.sprint == 2)
    }

    @Test func noReleaseGivesTheDefaultTitleAndNoReleaseChip() throws {
        let board = WorkflowStore.liveBoard(try scripts(Self.noRelease), project: try project(path: "agile"))
        #expect(board.title == "Agile project")
        #expect(board.chips.map(\.label) == ["cad-land", "cad-docs-verify", "seldon"])
        guard case .success(let agile)? = board.agile else { Issue.record("no agile result"); return }
        #expect(agile.release == nil)
    }

    @Test func aFailedRunStaysInsideTheBoard() throws {
        let board = WorkflowStore.liveBoard(
            try scripts((next: #"{"ok":false,"reason":"release-damaged"}"#, get: Self.releaseNone), exit: 1),
            project: try project(path: "agile"))
        guard case .failure(let failure)? = board.agile else { Issue.record("expected failure"); return }
        #expect(failure.reason.contains("release-damaged"))
        #expect(board.title == "Agile project")
    }

    /// D-03: a project off the agile path gets no `agile.mjs` answer, only the config reads.
    @Test func aProjectOffTheAgilePathHasNoAgilePanel() throws {
        let board = WorkflowStore.liveBoard(try scripts(Self.openRelease), project: try project(path: "old"))
        #expect(board.agile == nil)
        #expect(board.title == "Cadence project")
        #expect(board.config != nil && board.configCheck != nil)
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

    @Test func agileAndNotAgileBoardsBothDraw() throws {
        var other = WorkflowBoardFixture.board
        other.agile = nil
        for dark in [false, true] {
            for board in [WorkflowBoardFixture.board, other] {
                #expect(try snap(WorkflowBoardView(board: board, failure: nil, panel: WorkflowBoardFixture.panel),
                                 dark: dark).pixelsWide > 0)
            }
        }
    }

    @Test func aStoreFedAnAgileBoardHasAPanel() async throws {
        let board = WorkflowStore.liveBoard(try scripts(Self.noRelease), project: try project(path: "agile"))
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
