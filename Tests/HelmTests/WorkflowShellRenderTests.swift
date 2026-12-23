import AppKit
import SwiftUI
import Testing
@testable import Helm

/// Renders the live shell with no project: the empty state of the real Run record view, and an empty Board.
@MainActor
struct WorkflowShellRenderTests {
    private func snap<V: View>(_ view: V, dark: Bool, name: String) throws -> NSBitmapImageRep {
        let size = ScreenRenderTests.windowSize
        let host = NSHostingView(rootView: AnyView(view.background(Ink.background).frame(width: size.width, height: size.height)))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try FileManager.default.createDirectory(at: RenderSupport.out, withIntermediateDirectories: true)
        try #require(rep.representation(using: .png, properties: [:])).write(to: RenderSupport.out.appendingPathComponent("\(name).png"))
        return rep
    }

    @Test func theTabsAreBoardAndRunRecord() {
        #expect(WorkflowShellFrame<EmptyView>.boardTabs.map(\.title) == ["Board"])
        #expect(WorkflowShellFrame<EmptyView>.projectTabs.map(\.title) == ["Run Record"])
    }

    @Test func emptyStatesOfTheRealTabAndTheEmptyBoardAreDrawn() throws {
        for (name, tab) in [("run", "run"), ("board-empty", "board")] {
            for dark in [false, true] {
                let view = WorkflowShellFrame(tab: tab) {
                    if tab == "run" { RunRecordView(project: nil) } else { WorkflowBoardView(board: nil, failure: nil) }
                }
                let rep = try snap(view, dark: dark, name: "phase6-shell-empty-\(name)-\(dark ? "dark" : "light")")
                #expect(rep.pixelsWide > 0 && RenderSupport.distinctColours(rep) > 1)
            }
        }
    }
}
