import SwiftUI

/// The `/hooks` sheet (D-49): the hooks of the Local, Project and User settings files, read-only, plus what the running session reports.
/// Nothing here writes a file or sends a control request that changes state.
struct HooksSheet: View {
    struct Row: Equatable {
        let event: String
        let matcher: String
        let type: String
        let text: String
    }

    /// One row per hook of the `hooks` object, events in sorted order. A missing or non-object `hooks` gives none.
    static func rows(_ json: [String: Any]) -> [Row] {
        guard let hooks = json["hooks"] as? [String: Any] else { return [] }
        return hooks.keys.sorted().flatMap { event in
            (hooks[event] as? [[String: Any]] ?? []).flatMap { entry in
                (entry["hooks"] as? [[String: Any]] ?? []).map { row(event: event, matcher: entry["matcher"] as? String, hook: $0) }
            }
        }
    }

    /// The rows of a `get_hooks_listing` body. Nil when the text is not a JSON object.
    /// shortcut: the recorded response lists no hook, so an entry is read as `event`, `matcher` and the hook fields (or a `hook` object); upgrade when a response with hooks is recorded.
    static func sessionRows(_ body: String) -> [Row]? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] else { return nil }
        return (object["hooks"] as? [[String: Any]] ?? []).map { entry in
            row(event: entry["event"] as? String ?? "", matcher: entry["matcher"] as? String, hook: entry["hook"] as? [String: Any] ?? entry)
        }
    }

    private static func row(event: String, matcher: String?, hook: [String: Any]) -> Row {
        Row(event: event, matcher: matcher ?? "all", type: hook["type"] as? String ?? "",
            text: (hook["command"] ?? hook["url"] ?? hook["prompt"]) as? String ?? "")
    }

    /// Asks the session for its hooks; the closure is not called when `asks` is false (an invalidated verdict).
    static func session(asks: Bool, query: (String) async -> String?) async -> [Row]? {
        guard asks, let body = await query(ControlLineWriter.Subtype.getHooksListing.rawValue) else { return nil }
        return sessionRows(body)
    }

    let scopes: [PermissionScope]
    let asksSession: Bool
    let query: (String) async -> String?
    @Binding var failure: String?
    @Binding var progress: String?
    @State private var scope: PermissionScope
    @State private var file: SettingsRead
    @State private var sessionRows: [Row]?
    @State private var sessionAsked = false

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
            ScrollView {
                VStack(alignment: .leading, spacing: Space.sm) {
                    if asksSession && sessionAsked {
                        Text("This session").kitType(.section).foregroundStyle(Ink.text)
                        if let sessionRows { list(sessionRows) } else {
                            Text("Not available for this session").kitType(.meta).foregroundStyle(Ink.muted)
                        }
                        Text(scope.name).kitType(.section).foregroundStyle(Ink.text).padding(.top, Space.md)
                    }
                    if let reason = file.reason {
                        Text(verbatim: reason).kitType(.body).foregroundStyle(Ink.textSecondary)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    } else {
                        list(Self.rows(file.json))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: Metric.ruleListMaxHeight)
            Text("Hooks are read-only here. Edit the settings file to change them.").kitType(.meta).foregroundStyle(Ink.muted)
        }
        .task { await ask() }
    }

    @ViewBuilder private func list(_ rows: [Row]) -> some View {
        if rows.isEmpty { Text("none").kitType(.meta).foregroundStyle(Ink.muted) }
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    Text(verbatim: row.event).kitType(.section).foregroundStyle(Ink.text)
                    Text(verbatim: row.matcher).kitType(.meta).foregroundStyle(Ink.muted)
                }
                Text(verbatim: row.type + " " + row.text).kitType(.body).foregroundStyle(Ink.textSecondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func ask() async {
        guard asksSession, !sessionAsked else { return }
        progress = "Reading the session's hooks"
        sessionRows = await Self.session(asks: asksSession, query: query)
        progress = nil
        sessionAsked = true
    }
}
