import AppKit
import SwiftUI

/// The `/cd` sheet (D-68): moves the session to another folder with the validated `set_cwd` request. Helm's own record of the
/// project folder is not touched; the move is the session's.
struct CwdSheet: View {
    struct Outcome: Equatable {
        var failure: String?
        var message: String?
    }

    /// Refuses, sending nothing, when `path` is not an existing directory; otherwise sends one `set_cwd` and words the answer.
    static func apply(_ path: String, call: AppAction.ControlCall) async -> Outcome {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return Outcome(failure: "\(path) is not a folder.")
        }
        guard let answer = await call(.setCwd, ["path": path]) else { return Outcome(failure: AppAction.noAnswerMessage) }
        if let error = answer.error { return Outcome(failure: error) }
        return Outcome(message: "Session folder is now \(path)")
    }

    let cwd: String
    let call: AppAction.ControlCall
    let pickFolder: () -> String?
    @Binding var failure: String?
    @Binding var progress: String?
    let onDone: (String) -> Void
    /// The folder picked and not yet applied; tests pass one.
    @State var chosen: String?
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Session folder").kitType(.meta).foregroundStyle(Ink.muted)
            Text(verbatim: cwd.isEmpty ? "unknown until the first message" : cwd).kitType(.body).foregroundStyle(Ink.text)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let chosen {
                Text("Move to").kitType(.meta).foregroundStyle(Ink.muted)
                Text(verbatim: chosen).kitType(.body).foregroundStyle(Ink.text)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.sm) {
                Button { chosen = pickFolder() ?? chosen } label: { KitLabel("Choose Folder", icon: .folder) }
                    .buttonStyle(.kit).disabled(running)
                Button { apply() } label: { KitLabel("Apply", icon: .done) }
                    .buttonStyle(.kit).disabled(running || chosen == nil)
            }
        }
    }

    private func apply() {
        guard !running, let path = chosen else { return }
        running = true
        failure = nil
        progress = "Moving the session"
        Task {
            defer { running = false; progress = nil }
            let outcome = await Self.apply(path, call: call)
            if let reason = outcome.failure { failure = reason; return }
            onDone(outcome.message ?? "")
        }
    }

    /// A folder-only open panel; a render never calls it.
    static func choose() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
