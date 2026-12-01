import AppKit
import SwiftUI

/// The `/add-dir` sheet (D-54): adds a folder to `permissions.additionalDirectories` of the picked scope, then restarts the session.
struct AddDirSheet: View {
    struct Outcome: Equatable {
        var failure: String?
        var notice: String?
        var restarted = false
    }

    /// Refuses, writing nothing, when `path` is not an existing directory. A folder already listed comes back as the writer's refusal.
    static func add(_ path: String, to file: String) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return "\(path) is not a folder."
        }
        return SettingsFileWriter.addRule(path, to: "additionalDirectories", in: file)
    }

    /// Writes, then relaunches once on the session id. A refusal never relaunches; no relaunch or id saves the file only.
    static func apply(_ path: String, to file: String, sessionId: String?,
                      relaunch: (@MainActor (String) async throws -> Void)?) async -> Outcome {
        if let reason = add(path, to: file) { return Outcome(failure: reason) }
        guard let relaunch, let sessionId else { return Outcome(notice: "Saved. It applies when the session next starts.") }
        do {
            try await relaunch(sessionId)
            return Outcome(restarted: true)
        } catch {
            return Outcome(failure: error.localizedDescription)
        }
    }

    static func directories(_ json: [String: Any]) -> [String] {
        (json["permissions"] as? [String: Any])?["additionalDirectories"] as? [String] ?? []
    }

    let scopes: [PermissionScope]
    let sessionId: String?
    let relaunch: (@MainActor (String) async throws -> Void)?
    let pickFolder: () -> String?
    let onDone: () -> Void
    @Binding var failure: String?
    @Binding var progress: String?
    @State private var scope: PermissionScope
    @State private var file: SettingsRead
    @State private var notice: String?
    @State private var running = false

    init(cwd: String, home: String = NSHomeDirectory(), sessionId: String?, relaunch: (@MainActor (String) async throws -> Void)?,
         pickFolder: @escaping () -> String?, failure: Binding<String?>, progress: Binding<String?>, onDone: @escaping () -> Void) {
        let scopes = PermissionScope.scopes(cwd: cwd, home: home)
        self.scopes = scopes
        self.sessionId = sessionId
        self.relaunch = relaunch
        self.pickFolder = pickFolder
        self.onDone = onDone
        _failure = failure
        _progress = progress
        _scope = State(initialValue: scopes[0])
        _file = State(initialValue: SettingsRead(path: scopes[0].path))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Picker("Scope", selection: $scope) {
                ForEach(scopes, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .onChange(of: scope) { failure = nil; notice = nil; file = SettingsRead(path: scope.path) }
            Text(verbatim: scope.note + ": " + scope.path).kitType(.meta).foregroundStyle(Ink.muted)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let reason = file.reason {
                Text(verbatim: reason).kitType(.body).foregroundStyle(Ink.textSecondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        let folders = Self.directories(file.json)
                        if folders.isEmpty { Text("none").kitType(.meta).foregroundStyle(Ink.muted) }
                        ForEach(folders, id: \.self) { Text(verbatim: $0).kitType(.body).foregroundStyle(Ink.text).textSelection(.enabled) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: Metric.ruleListMaxHeight)
                HStack(spacing: Space.sm) {
                    Button { add() } label: { KitLabel("Add Folder", icon: .add) }.buttonStyle(.kit).disabled(running)
                    Text("Adding a folder restarts this session").kitType(.meta).foregroundStyle(Ink.muted)
                }
            }
            if let notice { Text(verbatim: notice).kitType(.meta).foregroundStyle(Ink.muted) }
        }
    }

    private func add() {
        guard !running, let path = pickFolder() else { return }
        running = true
        failure = nil
        notice = nil
        let file = scope.path, sessionId = sessionId, relaunch = relaunch
        progress = "Restarting the session"
        Task {
            defer { running = false; progress = nil }
            let written = await Task.detached { Self.add(path, to: file) }.value
            if let written { failure = written; self.file = SettingsRead(path: file); return }
            self.file = SettingsRead(path: file)
            guard let relaunch, let sessionId else { notice = "Saved. It applies when the session next starts."; return }
            do {
                try await relaunch(sessionId)
                onDone()
            } catch {
                failure = error.localizedDescription
            }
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
