import SwiftUI

/// The `/memory` sheet (D-50): the CLAUDE.md files and auto-memory entries with an Open button each, and the `autoMemoryEnabled` toggle.
struct MemorySheet: View {
    struct Entry: Equatable {
        let path: String
        let present: Bool
    }

    struct Listing: Equatable {
        var files: [Entry]
        var memories: [Entry]
        var note: String?
    }

    /// The four CLAUDE.md candidates and the `.md` files of the auto-memory folder, `MEMORY.md` first.
    /// shortcut: ancestor-folder CLAUDE.md files are not listed, because that needs the walk Claude Code does; upgrade if a validated response lists them (the sheet then shows it).
    static func listing(cwd: String, home: String) -> Listing {
        let fm = FileManager.default
        let user = home + "/.claude/CLAUDE.md"
        let candidates = cwd.isEmpty ? [user] : [cwd + "/CLAUDE.md", cwd + "/.claude/CLAUDE.md", cwd + "/CLAUDE.local.md", user]
        var memories: [Entry] = []
        if !cwd.isEmpty {
            let folder = home + "/.claude/projects/" + ResumeList.slug(cwd) + "/memory"
            let names = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".md") }
            memories = (names.filter { $0 == "MEMORY.md" } + names.filter { $0 != "MEMORY.md" }.sorted())
                .map { Entry(path: folder + "/" + $0, present: true) }
        }
        return Listing(files: candidates.map { Entry(path: $0, present: fm.fileExists(atPath: $0)) }, memories: memories,
                       note: cwd.isEmpty ? "This session has no folder yet." : nil)
    }

    /// The files a `get_memory_dialog` body names; nil when the text is not a JSON object.
    static func sessionFiles(_ body: String) -> [Entry]? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] else { return nil }
        return (object["files"] as? [[String: Any]] ?? []).compactMap { file in
            (file["path"] as? String).map { Entry(path: $0, present: file["exists"] as? Bool ?? false) }
        }
    }

    /// Asks the session for its loaded files; the query is not called when `asks` is false (an invalidated verdict).
    static func session(asks: Bool, query: (String) async -> String?) async -> [Entry]? {
        guard asks, let body = await query(ControlLineWriter.Subtype.getMemoryDialog.rawValue) else { return nil }
        return sessionFiles(body)
    }

    /// Opens `url` in the plain-text editor, or with the default app when there is none.
    static func open(_ url: URL, workspace: WorkspaceOpening) {
        if let editor = workspace.plainTextEditorURL() { workspace.open(url, withApplicationAt: editor) } else { workspace.open(url) }
    }

    /// Writes `autoMemoryEnabled` in the user settings file. Returns the refusal reason.
    static func setAutoMemory(_ on: Bool, home: String) -> String? {
        SettingsFileWriter.set(["autoMemoryEnabled"], to: on ? "true" : "false", in: home + "/.claude/settings.json")
    }

    private static func readAutoMemory(_ home: String) -> Bool? {
        SettingsRead(path: home + "/.claude/settings.json").json["autoMemoryEnabled"] as? Bool
    }

    let home: String
    let workspace: WorkspaceOpening
    let asksSession: Bool
    let query: (String) async -> String?
    @Binding var failure: String?
    @Binding var progress: String?
    @Environment(\.kitAccent) private var accent
    @State private var listing: Listing
    @State private var sessionFiles: [Entry]?
    @State private var autoMemory: Bool?
    @State private var asked = false

    init(cwd: String, home: String = NSHomeDirectory(), workspace: WorkspaceOpening = SystemWorkspace(), asksSession: Bool = true,
         query: @escaping (String) async -> String?, failure: Binding<String?>, progress: Binding<String?>) {
        self.home = home
        self.workspace = workspace
        self.asksSession = asksSession
        self.query = query
        _failure = failure
        _progress = progress
        _listing = State(initialValue: Self.listing(cwd: cwd, home: home))
        _autoMemory = State(initialValue: Self.readAutoMemory(home))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Toggle("Auto-memory", isOn: Binding(get: { autoMemory ?? false }, set: { toggle($0) }))
            if autoMemory == nil { Text("not set").kitType(.meta).foregroundStyle(Ink.muted) }
            if let note = listing.note { Text(verbatim: note).kitType(.meta).foregroundStyle(Ink.muted) }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(sessionFiles == nil ? "CLAUDE.md files" : "Loaded in this session").kitType(.section).foregroundStyle(Ink.text)
                    ForEach(sessionFiles ?? listing.files, id: \.path) { row($0) }
                    Text("Auto-memory").kitType(.section).foregroundStyle(Ink.text).padding(.top, Space.md)
                    if listing.memories.isEmpty { Text("none").kitType(.meta).foregroundStyle(Ink.muted) }
                    ForEach(listing.memories, id: \.path) { row($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: Metric.ruleListMaxHeight)
            Text("A change applies to sessions started after it.").kitType(.meta).foregroundStyle(Ink.muted)
        }
        .kitType(.body)
        .tint(accent.fill)
        .task { await ask() }
    }

    private func row(_ entry: Entry) -> some View {
        HStack(spacing: Space.sm) {
            Text(verbatim: entry.path).kitType(.body).foregroundStyle(entry.present ? Ink.text : Ink.muted)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            if entry.present {
                Button("Open") { Self.open(URL(fileURLWithPath: entry.path), workspace: workspace) }.buttonStyle(.kit)
            } else {
                Text("missing").kitType(.meta).foregroundStyle(Ink.muted)
            }
        }
    }

    /// Writes off the main actor, then reads the file again. A refusal shows in the failure line.
    private func toggle(_ on: Bool) {
        let home = home
        Task {
            failure = await Task.detached { Self.setAutoMemory(on, home: home) }.value
            autoMemory = Self.readAutoMemory(home)
        }
    }

    private func ask() async {
        guard asksSession, !asked else { return }
        asked = true
        progress = "Reading the session's memory files"
        sessionFiles = await Self.session(asks: asksSession, query: query)
        progress = nil
    }
}
