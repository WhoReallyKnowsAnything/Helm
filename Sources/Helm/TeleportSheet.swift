import SwiftUI

/// The `/teleport` and `/tp` sheet (D-77), in the style of `ResumeSheet`. SPIKE.md row 72 found no command that lists cloud
/// sessions, so this is the verdict's id-field path: the user copies a session id from the claude.ai page this sheet opens,
/// and Teleport relaunches the session with `--teleport <id>`. The id is checked first and a bad one starts nothing.
struct TeleportSheet: View {
    typealias Relaunch = @MainActor (String?, [String], RelaunchNote?) async throws -> Void

    /// The `url` of the `teleport` verdict: where the user finds the cloud session ids.
    static let cloudURL = AppAction.remoteControlURL

    /// What the Open button does: opens the recorded page, so the user can copy a session id from it.
    static func openCloudPage(_ workspace: WorkspaceOpening) { workspace.open(cloudURL) }

    /// The failure line for a refused or failed teleport; nil once the relaunch went through. Nothing starts for a bad id.
    @MainActor static func teleport(_ typed: String, relaunch: Relaunch) async -> String? {
        let id = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let flags: [String]
        do { flags = try ProjectLauncher.claudeFlagArguments([ProjectLauncher.teleportFlag, id]) } catch { return error.localizedDescription }
        do {
            try await relaunch(nil, flags, RelaunchNote(message: "Teleported to cloud session \(id)"))
        } catch {
            return error.localizedDescription
        }
        return nil
    }

    /// Nil for a session that cannot relaunch (a worker).
    let relaunch: Relaunch?
    var workspace: WorkspaceOpening = SystemWorkspace()
    @Binding var failure: String?
    @Binding var progress: String?
    let onDone: () -> Void
    /// Tests pass a typed id.
    @State var id = ""
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if relaunch == nil {
                KitNotice(text: "Teleport is not available for worker sessions.")
            } else {
                Text("Cloud session id").kitType(.meta).foregroundStyle(Ink.muted)
                TextField("", text: $id, prompt: Text("session id").foregroundStyle(Ink.muted)).textFieldStyle(.roundedBorder)
                    .disabled(running)
                Text("Find the id on claude.ai/code. Teleport restarts this session on that cloud session.")
                    .kitType(.meta).foregroundStyle(Ink.textSecondary)
                HStack(spacing: Space.sm) {
                    Button { Self.openCloudPage(workspace) } label: { KitLabel("Open claude.ai/code", icon: .openExternal) }.buttonStyle(.kit)
                    Button("Teleport") { press() }.buttonStyle(.kitPrimary)
                        .disabled(running || id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func press() {
        guard let relaunch, !running else { return }
        running = true
        failure = nil
        progress = "Restarting the session"
        let typed = id
        Task {
            defer { running = false; progress = nil }
            if let reason = await Self.teleport(typed, relaunch: relaunch) { failure = reason; return }
            onDone()
        }
    }
}
