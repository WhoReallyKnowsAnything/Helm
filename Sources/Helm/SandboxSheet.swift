import SwiftUI

/// The `/sandbox` sheet (D-51): `sandbox.enabled` in the settings file of the scope the user picks.
struct SandboxSheet: View {
    /// An absent key or a non-object `sandbox` reads off.
    static func enabled(_ json: [String: Any]) -> Bool {
        (json["sandbox"] as? [String: Any])?["enabled"] as? Bool ?? false
    }

    /// Writes `sandbox.enabled` through the byte-safe writer. Returns the refusal reason.
    static func set(_ on: Bool, in path: String) -> String? {
        SettingsFileWriter.set(["sandbox", "enabled"], to: on ? "true" : "false", in: path)
    }

    /// "on" or "off" from a `get_sandbox_dialog` body; nil when the text is not a JSON object with `enabled`.
    static func sessionState(_ body: String) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any],
              let enabled = object["enabled"] as? Bool else { return nil }
        return enabled ? "on" : "off"
    }

    /// Asks the session; the query is not called when `asks` is false (an invalidated verdict).
    static func session(asks: Bool, query: (String) async -> String?) async -> String? {
        guard asks, let body = await query(ControlLineWriter.Subtype.getSandboxDialog.rawValue) else { return nil }
        return sessionState(body)
    }

    let scopes: [PermissionScope]
    let asksSession: Bool
    let query: (String) async -> String?
    @Binding var failure: String?
    @Binding var progress: String?
    @Environment(\.kitAccent) private var accent
    @State private var scope: PermissionScope
    @State private var file: SettingsRead
    @State private var sessionState: String?
    @State private var asked = false

    init(cwd: String, home: String = NSHomeDirectory(), asksSession: Bool = true, query: @escaping (String) async -> String?,
         failure: Binding<String?>, progress: Binding<String?>) {
        let scopes = PermissionScope.scopes(cwd: cwd, home: home)
        self.scopes = scopes
        self.asksSession = asksSession
        self.query = query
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
            .onChange(of: scope) { failure = nil; file = SettingsRead(path: scope.path) }
            Text(verbatim: scope.note + ": " + scope.path).kitType(.meta).foregroundStyle(Ink.muted)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let reason = file.reason {
                Text(verbatim: reason).kitType(.body).foregroundStyle(Ink.textSecondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                Toggle("Sandbox", isOn: Binding(get: { Self.enabled(file.json) }, set: { toggle($0) }))
            }
            if let sessionState { Text("This session: " + sessionState).kitType(.meta).foregroundStyle(Ink.muted) }
            Text("A change applies to sessions started after it.").kitType(.meta).foregroundStyle(Ink.muted)
        }
        .kitType(.body)
        .tint(accent.fill)
        .task { await ask() }
    }

    /// Writes off the main actor, then reads the file again. A refusal shows in the failure line.
    private func toggle(_ on: Bool) {
        let path = scope.path
        Task {
            failure = await Task.detached { Self.set(on, in: path) }.value
            file = SettingsRead(path: path)
        }
    }

    private func ask() async {
        guard asksSession, !asked else { return }
        asked = true
        progress = "Reading the session's sandbox"
        sessionState = await Self.session(asks: asksSession, query: query)
        progress = nil
    }
}
