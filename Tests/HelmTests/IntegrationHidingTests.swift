import AppKit
import SwiftUI
import Testing
@testable import Helm

@MainActor
@Suite struct IntegrationHidingTests {
    private let base = NavigationState.none.selecting("base")
    private var workflow: NavigationState { base.openingWorkflow(phase: "3", tab: "plan") }
    private var node: WorkerTreeNode { WorkerTreeNode(key: "alpha", kind: .worker, title: "alpha", taskTitle: nil, status: nil) }

    private var terminal: NavigationState { base.openingTerminal(of: node) }

    @Test func theWorkflowButtonNeedsTheTreeAFolderAndCadence() {
        #expect(base.showsWorkflowButton(hasFolder: true, cadencePresent: true))
        #expect(!base.showsWorkflowButton(hasFolder: true, cadencePresent: false))
        #expect(!base.showsWorkflowButton(hasFolder: false, cadencePresent: true))
        let root = NavigationState.none.selecting("r", root: true)
        let others = [terminal, root, workflow, workflow.openingEditor(path: "/p/a.swift", line: 1),
                      base.openingShell(folder: "/p")]
        for nav in others { #expect(!nav.showsWorkflowButton(hasFolder: true, cadencePresent: true)) }
    }

    @Test func leavingWorkflowFallsBackToTheTreeAndLeavesEveryOtherScreen() {
        #expect(workflow.leavingWorkflow() == base)
        #expect(workflow.openingEditor(path: "/p/a.swift", line: 1).leavingWorkflow() == base)
        let root = NavigationState.none.selecting("r", root: true)
        for nav in [base, terminal, root, base.openingEditor(path: "/p/a.swift", line: 1), base.openingShell(folder: "/p")] {
            #expect(nav.leavingWorkflow() == nav)
        }
    }

    @Test func theWorkflowButtonLeavesTheBar() throws {
        func png(_ shown: Bool) throws -> Data {
            let bar = DispatchBar(showsBack: false, showsActions: true, waiting: 0, running: 0, onBack: {},
                                  showsWorkflow: shown, onWorkflow: {}, onClose: {})
            return try #require(RenderSupport.render(bar, .content(width: 760)).representation(using: .png, properties: [:]))
        }
        #expect(try png(false) != png(true))
    }
}
