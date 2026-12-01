import SwiftUI

/// The `/setup-bedrock` and `/setup-vertex` sheets (D-55, D-56): one form driven by a `Spec`, writing the provider's `env` keys together in the
/// user settings file, or none of them. It never asks for a cloud key or secret.
struct ProviderEnvSheet: View {
    struct Field {
        enum Kind { case toggle, text }
        let key: String
        let label: String
        let kind: Kind
        /// The reason a non-empty value is refused; nil when it is good.
        let check: (String) -> String?
    }

    struct Spec {
        let fields: [Field]
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) != nil }

    private static func pattern(_ label: String, _ regex: String) -> (String) -> String? {
        { matches($0, regex) ? nil : "\(label) is not in the form the provider uses." }
    }

    /// No whitespace or control character, at most 200 characters.
    private static func plain(_ label: String) -> (String) -> String? {
        { value in
            let bad = value.count > 200 || value.unicodeScalars.contains { $0.properties.isWhitespace || $0.properties.generalCategory == .control }
            return bad ? "\(label) cannot hold whitespace or a control character, or be over 200 characters." : nil
        }
    }

    private static func pins() -> [Field] {
        [("ANTHROPIC_DEFAULT_OPUS_MODEL", "Opus model"), ("ANTHROPIC_DEFAULT_SONNET_MODEL", "Sonnet model"),
         ("ANTHROPIC_DEFAULT_HAIKU_MODEL", "Haiku model")].map { Field(key: $0.0, label: $0.1, kind: .text, check: plain($0.1)) }
    }

    static let bedrock = Spec(fields: [
        Field(key: "CLAUDE_CODE_USE_BEDROCK", label: "Use Bedrock", kind: .toggle, check: { _ in nil }),
        Field(key: "AWS_REGION", label: "AWS region", kind: .text, check: pattern("AWS region", "^[a-z]{2}(-[a-z]+)+-[0-9]+$")),
        Field(key: "AWS_PROFILE", label: "AWS profile", kind: .text, check: plain("AWS profile")),
    ] + pins())

    static let vertex = Spec(fields: [
        Field(key: "CLAUDE_CODE_USE_VERTEX", label: "Use Vertex", kind: .toggle, check: { _ in nil }),
        Field(key: "ANTHROPIC_VERTEX_PROJECT_ID", label: "Project id", kind: .text, check: pattern("Project id", "^[a-z][a-z0-9-]{4,28}[a-z0-9]$")),
        Field(key: "CLOUD_ML_REGION", label: "Region", kind: .text, check: pattern("Region", "^[a-z0-9-]+$")),
    ] + pins())

    /// The env values of the user settings file, as text.
    static func read(home: String) -> [String: String] {
        let env = SettingsRead(path: home + "/.claude/settings.json").json["env"] as? [String: Any] ?? [:]
        return env.compactMapValues { $0 as? String }
    }

    /// Checks every field first and refuses with the first bad field's reason before any write; then one multi-key write in spec order.
    /// An empty value is not written and leaves an existing key as it is. Returns the refusal reason.
    static func save(_ values: [String: String], spec: Spec, home: String) -> String? {
        let path = home + "/.claude/settings.json"
        if let reason = SettingsRead(path: path).reason { return reason }
        var edits: [(path: [String], value: String)] = []
        for field in spec.fields {
            let value = values[field.key, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { continue }
            if field.kind == .toggle, value != "1", value != "0" { return "\(field.label) must be on or off." }
            if let reason = field.check(value) { return reason }
            edits.append((["env", field.key], SettingsFileWriter.jsonString(value)))
        }
        return edits.isEmpty ? nil : SettingsFileWriter.setAll(edits, in: path)
    }

    let spec: Spec
    let home: String
    @Binding var failure: String?
    @Environment(\.kitAccent) private var accent
    @State private var values: [String: String]

    init(spec: Spec, home: String = NSHomeDirectory(), failure: Binding<String?>) {
        self.spec = spec
        self.home = home
        _failure = failure
        _values = State(initialValue: Self.read(home: home))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text(verbatim: "User settings: " + home + "/.claude/settings.json").kitType(.meta).foregroundStyle(Ink.muted)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            ForEach(spec.fields, id: \.key) { field in
                switch field.kind {
                case .toggle:
                    Toggle(field.label, isOn: Binding(get: { values[field.key] == "1" }, set: { values[field.key] = $0 ? "1" : "0" }))
                case .text:
                    TextField(field.label, text: Binding(get: { values[field.key] ?? "" }, set: { values[field.key] = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
            }
            HStack(spacing: Space.sm) {
                Button { save() } label: { KitLabel("Save", icon: .add) }.buttonStyle(.kit)
                Text("Empty fields are left as they are. No key or secret is asked for.").kitType(.meta).foregroundStyle(Ink.muted)
            }
            Text("A change applies to sessions started after it.").kitType(.meta).foregroundStyle(Ink.muted)
        }
        .kitType(.body)
        .tint(accent.fill)
    }

    /// Writes off the main actor, then reads the file again. A refusal shows in the failure line.
    private func save() {
        let spec = spec, home = home, values = values
        Task {
            failure = await Task.detached { Self.save(values, spec: spec, home: home) }.value
            self.values = Self.read(home: home)
        }
    }
}
