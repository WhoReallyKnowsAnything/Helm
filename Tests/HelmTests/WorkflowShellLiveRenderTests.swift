import AppKit
import SwiftUI
import Testing
@testable import Helm

/// Renders the live shell with the real Run record view and the editor over a fixture project folder.
@MainActor
struct WorkflowShellLiveRenderTests {
    /// A temp project with one source file, written here.
    private func fixture() throws -> (project: String, file: String) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("gui-test-live-\(UUID().uuidString)")
        let source = dir.appendingPathComponent("Sources/Demo.swift")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "struct Demo {\n    let value = 1\n}\n".write(to: source, atomically: true, encoding: .utf8)
        return (dir.path, source.path)
    }

    /// True when the top `points` rows of both images hold the same pixels.
    private static func sameTop(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, points: CGFloat) -> Bool {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh, let da = a.bitmapData, let db = b.bitmapData else { return false }
        let rows = Int(points * CGFloat(a.pixelsWide) / ScreenRenderTests.windowSize.width)
        return memcmp(da, db, rows * a.bytesPerRow) == 0
    }

    @Test func realTabsAndTheEditorAreDrawnInLightAndDark() async throws {
        let (project, file) = try fixture()
        defer { try? FileManager.default.removeItem(atPath: project) }
        let size = ScreenRenderTests.windowSize
        var runShots: [Bool: NSBitmapImageRep] = [:]
        for tab in ["run", "editor"] {
            for dark in [false, true] {
                let editor: AnyView? = tab == "editor"
                    ? AnyView(EditorView(path: file, line: 2, project: project)) : nil
                let holdBar: AnyView? = tab == "editor"
                    ? ProjectHoldBar(holds: [GateHold(id: "h1", label: "cad-agile", hash: String(repeating: "a", count: 64), epoch: 100,
                                                      state: .live, command: "Bash: git push")], root: false).map {
                        AnyView(ProjectHoldBarView(bar: $0, card: { hold in
                            HoldStore.Card(command: hold.command, stateLine: nil, outcome: nil, showsButtons: true, enabled: true)
                        }, onDecide: { _, _ in }))
                    } : nil
                let view = WorkflowShellFrame(tab: "run", editor: editor, holdBar: holdBar) { RunRecordView(project: project) }
                let host = NSHostingView(rootView: AnyView(view.background(Ink.background).frame(width: size.width, height: size.height)))
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                // A window makes onAppear fire, so the stores load the fixture files.
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(600))
                host.layoutSubtreeIfNeeded()
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try FileManager.default.createDirectory(at: RenderSupport.out, withIntermediateDirectories: true)
                try #require(rep.representation(using: .png, properties: [:])).write(
                    to: RenderSupport.out.appendingPathComponent("phase6-shell-\(tab)-\(dark ? "dark" : "light").png"))
                #expect(rep.pixelsWide > 0 && RenderSupport.distinctColours(rep) > 1, "\(tab) \(dark ? "dark" : "light") is blank")
                if tab == "run" { runShots[dark] = rep }
                if tab == "editor" {
                    // The tab bar sits above the hold bar and the editor, so they match the Run record shot's.
                    let run = try #require(runShots[dark])
                    #expect(Self.sameTop(rep, run, points: Metric.headerBar), "the tab bar is not shown with the editor open")
                }
                window.contentView = nil
            }
        }
    }
}
