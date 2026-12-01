import SwiftUI

/// The `/keybindings` sheet (D-53): Helm's own keyboard shortcuts, and a button that opens Claude Code's `~/.claude/keybindings.json`.
struct KeybindingsSheet: View {
    struct Binding: Equatable {
        let keys: String
        let name: String
        let what: String
    }

    /// The app's whole set today (the only `keyboardShortcut` calls are Back and Save); a future shortcut adds a line.
    static let bindings: [Binding] = [
        Binding(keys: "Return", name: "Send", what: "Sends the message"),
        Binding(keys: "Shift+Return", name: "New line", what: "Starts a new line in the prompt box"),
        Binding(keys: "Esc", name: "Interrupt", what: "Interrupts the running turn, or closes the slash menu"),
        Binding(keys: "Up, Down", name: "Slash menu", what: "Moves through the slash menu"),
        Binding(keys: "Return, Tab", name: "Pick", what: "Picks the highlighted slash command"),
        Binding(keys: "⌘[", name: "Back", what: "Goes back"),
        Binding(keys: "⌘S", name: "Save", what: "Saves the file in the editor"),
    ]

    static func fileURL(home: String) -> URL { URL(fileURLWithPath: home + "/.claude/keybindings.json") }

    /// Opens the file in the plain-text editor, or the default app. False and nothing opened when the file is missing.
    @discardableResult
    static func open(home: String, workspace: WorkspaceOpening) -> Bool {
        let url = fileURL(home: home)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        if let editor = workspace.plainTextEditorURL() { workspace.open(url, withApplicationAt: editor) } else { workspace.open(url) }
        return true
    }

    let home: String
    var workspace: WorkspaceOpening = SystemWorkspace()

    var body: some View {
        let exists = FileManager.default.fileExists(atPath: Self.fileURL(home: home).path)
        VStack(alignment: .leading, spacing: Space.md) {
            ForEach(Self.bindings, id: \.name) { binding in
                HStack(spacing: Space.md) {
                    Text(verbatim: binding.keys).kitType(.section).foregroundStyle(Ink.text).frame(width: SheetWidth.small / 3, alignment: .leading)
                    Text(verbatim: binding.what).kitType(.body).foregroundStyle(Ink.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text(verbatim: Self.fileURL(home: home).path).kitType(.meta).foregroundStyle(Ink.muted)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, Space.md)
            if !exists {
                Text("The file does not exist yet. Claude Code reads it when you create it.").kitType(.meta).foregroundStyle(Ink.muted)
            }
            Button("Open Keybindings File") { Self.open(home: home, workspace: workspace) }.buttonStyle(.kit).disabled(!exists)
        }
    }
}
