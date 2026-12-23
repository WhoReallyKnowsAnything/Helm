import SwiftUI

/// The frame of the workflow area (D-01): the tab bar, then one content region. It holds no data and no actions: the caller
/// passes the tab and the content. The editor case (D-02 of phase 6) is an optional view drawn below the tab bar, over the
/// tab body, which stays mounted but hidden so its scroll offset survives.
struct WorkflowShellFrame<Content: View>: View {
    static var boardTabs: [KitStageTab] { [KitStageTab(id: "board", title: "Board")] }
    static var projectTabs: [KitStageTab] { [KitStageTab(id: "run", title: "Run Record")] }

    /// The id of the selected tab: board or run.
    let tab: String
    var onSelectTab: (String) -> Void = { _ in }
    /// The editor of a file link (D-02). When set, it draws below the tab bar and the tab content stays mounted but hidden.
    let editor: AnyView?
    /// The project hold bar (D-03 of phase 6). It draws between the tab bar and the content, outside the content scroll view.
    let holdBar: AnyView?
    let content: Content

    init(tab: String, onSelectTab: @escaping (String) -> Void = { _ in }, editor: AnyView? = nil, holdBar: AnyView? = nil,
         @ViewBuilder content: () -> Content) {
        self.editor = editor
        self.holdBar = holdBar
        self.tab = tab
        self.onSelectTab = onSelectTab
        self.content = content()
    }

    var body: some View {
        VStack(spacing: Space.none) {
            KitStageTabBar(tabs: Self.boardTabs, trailing: Self.projectTabs, selection: tab, onSelect: onSelectTab)
            if let holdBar { holdBar }
            // One ZStack in both cases, so the tab's ScrollView keeps its place in the tree when the editor appears.
            // The editor sits above it with its own scroll region; the tab is hidden by opacity, never removed.
            ZStack {
                ScrollView { content.frame(maxWidth: .infinity, alignment: .topLeading) }
                    .opacity(editor == nil ? 1 : 0)
                    .allowsHitTesting(editor == nil)
                    .accessibilityHidden(editor != nil)
                if let editor { editor }
            }
        }
    }
}
