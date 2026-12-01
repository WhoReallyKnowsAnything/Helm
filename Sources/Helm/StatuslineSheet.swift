import SwiftUI

/// The `/statusline` sheet (D-52): `statusLine.command` in the settings file of the scope the user picks.
struct StatuslineSheet: View {
    /// The command of the file's `statusLine`, or "" when there is none.
    static func command(_ json: [String: Any]) -> String {
        (json["statusLine"] as? [String: Any])?["command"] as? String ?? ""
    }

    /// Writes the command through the byte-safe writer. Returns the refusal reason; nothing is written on a refusal.
    /// A `statusLine` that exists keeps its other members (`padding`); one is created whole when missing.
    static func save(_ text: String, in path: String) -> String? {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if command.isEmpty { return "The command cannot be empty." }
        if command.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return "The command cannot hold a control character."
        }
        let file = SettingsRead(path: path)
        if let reason = file.reason { return reason }
        guard let existing = file.json["statusLine"] else {
            return SettingsFileWriter.set(["statusLine"], to: "{\"type\": \"command\", \"command\": \(SettingsFileWriter.jsonString(command))}", in: path)
        }
        guard (existing as? [String: Any])?["type"] as? String == "command" else {
            return "The statusLine in \(path) is not a command, so it was not changed."
        }
        return SettingsFileWriter.set(["statusLine", "command"], to: SettingsFileWriter.jsonString(command), in: path)
    }

    let scopes: [PermissionScope]
    @Binding var failure: String?
    @Environment(\.kitAccent) private var accent
    @State private var scope: PermissionScope
    @State private var file: SettingsRead
    @State private var command: String

    init(cwd: String, home: String = NSHomeDirectory(), failure: Binding<String?>) {
        let scopes = PermissionScope.scopes(cwd: cwd, home: home)
        let read = SettingsRead(path: scopes[0].path)
        self.scopes = scopes
        _failure = failure
        _scope = State(initialValue: scopes[0])
        _file = State(initialValue: read)
        _command = State(initialValue: Self.command(read.json))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Picker("Scope", selection: $scope) {
                ForEach(scopes, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .onChange(of: scope) { failure = nil; reload() }
            Text(verbatim: scope.note + ": " + scope.path).kitType(.meta).foregroundStyle(Ink.muted)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let reason = file.reason {
                Text(verbatim: reason).kitType(.body).foregroundStyle(Ink.textSecondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: Space.sm) {
                    TextField("Command, for example ~/bin/line.sh", text: $command).textFieldStyle(.roundedBorder)
                    Button { save() } label: { KitLabel("Save", icon: .add) }.buttonStyle(.kit)
                }
            }
            Text("To remove the status line, edit the settings file. A change applies to sessions started after it.")
                .kitType(.meta).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        }
        .kitType(.body)
        .tint(accent.fill)
    }

    /// Writes off the main actor, then reads the file again. A refusal shows in the failure line.
    private func save() {
        let path = scope.path, text = command
        Task {
            failure = await Task.detached { Self.save(text, in: path) }.value
            reload()
        }
    }

    private func reload() {
        file = SettingsRead(path: scope.path)
        command = Self.command(file.json)
    }
}
