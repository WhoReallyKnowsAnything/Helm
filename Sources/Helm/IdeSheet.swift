import SwiftUI

/// The `/ide` sheet (D-84), in the style of `ResumeSheet`: the IDE connections `IdeStatus` finds under `<home>/.claude/ide`, and a
/// Connect button that relaunches the session on its own id with `--ide` (SPIKE.md row 79, validated: `--ide` is in `claude --help`).
/// A row shows name, folders and whether the IDE's process lives. The lock file's auth token is not in `IdeConnection`, so it
/// cannot be drawn.
struct IdeSheet: View {
    typealias Relaunch = TeleportSheet.Relaunch

    /// Reads the connections off the main actor, as `ResumeSheet` reads its list.
    static func load(home: String, isAlive: @escaping @Sendable (Int) -> Bool = IdeStatus.processExists) async -> [IdeConnection] {
        await Task.detached { IdeStatus.connections(home: home, isAlive: isAlive) }.value
    }

    /// The failure line for a refused or failed connect; nil once the relaunch went through. The session's own id is kept.
    @MainActor static func connect(sessionId: String?, relaunch: Relaunch) async -> String? {
        guard let sessionId, !sessionId.isEmpty else { return "Send a first message, then run /ide" }
        do {
            let flags = try ProjectLauncher.claudeFlagArguments([ProjectLauncher.ideFlag])
            try await relaunch(sessionId, flags, RelaunchNote(message: "IDE connection is on for this session"))
        } catch {
            return error.localizedDescription
        }
        return nil
    }

    let home: String
    let sessionId: String?
    /// Nil for a session that cannot relaunch (a worker).
    let relaunch: Relaunch?
    @Binding var failure: String?
    @Binding var progress: String?
    let onDone: () -> Void
    /// Nil while the list loads; tests pass rows.
    @State var rows: [IdeConnection]?
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let rows {
                if rows.isEmpty {
                    KitNotice(text: "No IDE connections found. Connect restarts this session so it looks for one.") { connectControl }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.xs) { ForEach(rows) { row($0) } }
                    }
                    .frame(maxHeight: Metric.resumeListMaxHeight)
                    connectControl
                }
            }
        }
        .task { await load() }
    }

    private func row(_ row: IdeConnection) -> some View {
        HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.none) {
                Text(row.name).kitType(.body).foregroundStyle(Ink.text).lineLimit(1)
                Text(row.folders.isEmpty ? "no folders" : row.folders.joined(separator: ", "))
                    .kitType(.meta).foregroundStyle(Ink.muted).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.isAlive ? "running" : "not running").kitType(.meta).foregroundStyle(Ink.textSecondary)
        }
    }

    @ViewBuilder private var connectControl: some View {
        if relaunch == nil {
            Text("Connect is not available for worker sessions.").kitType(.meta).foregroundStyle(Ink.textSecondary)
        } else {
            Button("Connect") { press() }.buttonStyle(.kitPrimary).disabled(running)
        }
    }

    private func load() async {
        guard rows == nil else { return }
        progress = "Looking for IDE connections"
        rows = await Self.load(home: home)
        progress = nil
    }

    private func press() {
        guard let relaunch, !running else { return }
        running = true
        failure = nil
        progress = "Restarting the session"
        let id = sessionId
        Task {
            defer { running = false; progress = nil }
            if let reason = await Self.connect(sessionId: id, relaunch: relaunch) { failure = reason; return }
            onDone()
        }
    }
}
