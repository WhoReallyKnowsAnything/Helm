import SwiftUI

/// One installed plugin of `claude plugin list --json`.
struct PluginRow: Equatable, Identifiable {
    var id: String
    var version: String
    var scope: String
    var enabled: Bool
    /// The same plugin can be installed in two scopes.
    var key: String { id + "|" + scope }
}

/// One entry of `claude plugin list --available --json`.
struct AvailablePlugin: Equatable, Identifiable {
    var id: String
    var name: String
    var description: String
    /// Listed in the same output's `installed` array.
    var installed: Bool
}

/// The `claude plugin` calls behind `/plugin` (D-57). The runner is injected, so tests start no process.
@MainActor final class PluginModel: ObservableObject {
    /// SPIKE.md row 52 (validated): the verdict's `command` is `claude plugin list --json`; the runner supplies `claude`.
    static let listArguments = ["plugin", "list", "--json"]
    static let appliesNote = "Applies to new sessions, or run /reload-plugins"
    private static let idPattern = try! Regex("[A-Za-z0-9][A-Za-z0-9._@-]*")
    private static let scopes: Set<String> = ["user", "project", "local"]

    enum Verb: String { case enable, disable, uninstall }

    @Published private(set) var rows: [PluginRow]?
    @Published private(set) var note: String?
    @Published private(set) var running = false
    /// The row whose Uninstall was pressed once; the next press runs it.
    @Published private(set) var confirming: String?
    private let runner: ClaudeCLI.Runner
    private let folder: String

    /// The session folder, the home folder when the session has none yet.
    init(runner: @escaping ClaudeCLI.Runner, cwd: String, home: String) {
        self.runner = runner
        folder = cwd.isEmpty ? home : cwd
    }

    /// The rows of the list text, or the reason it is not a plugin list. A row without `id` is dropped.
    static func parse(_ text: String) -> (rows: [PluginRow], failure: String?) {
        guard let array = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any] else {
            return ([], "claude plugin list did not print a JSON array.")
        }
        let rows = array.compactMap { element -> PluginRow? in
            guard let object = element as? [String: Any], let id = object["id"] as? String else { return nil }
            return PluginRow(id: id, version: object["version"] as? String ?? "", scope: object["scope"] as? String ?? "user",
                             enabled: object["enabled"] as? Bool ?? false)
        }
        return (rows, nil)
    }

    /// A value starting with `-` would be read as a flag, so only these shapes reach the runner.
    static func validId(_ id: String) -> Bool { id.wholeMatch(of: idPattern) != nil }

    /// The last non-empty line of stderr, else of stdout, else the status.
    static func failureLine(_ result: ClaudeCLI.Result) -> String {
        for text in [result.stderr, result.stdout] {
            if let line = text.split(whereSeparator: \.isNewline).last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                return String(line)
            }
        }
        return "claude plugin exited with status \(result.status)."
    }

    /// Reads the installed list. Returns the failure line, nil on success.
    func load() async -> String? {
        do {
            let result = try await runner(Self.listArguments, folder, 30)
            guard result.status == 0 else { return Self.failureLine(result) }
            let parsed = Self.parse(result.stdout)
            if parsed.failure == nil { rows = parsed.rows }
            return parsed.failure
        } catch {
            return error.localizedDescription
        }
    }

    /// Runs one verb on one row, then reads the list again. Uninstall needs a second press on the same row.
    func change(_ verb: Verb, _ row: PluginRow) async -> String? {
        guard !running else { return nil }
        guard Self.validId(row.id), Self.scopes.contains(row.scope) else {
            return "\(row.id) is not a plugin id Helm can pass on, so nothing ran."
        }
        if verb == .uninstall, confirming != row.key { confirming = row.key; return nil }
        confirming = nil
        running = true
        defer { running = false }
        do {
            let result = try await runner(["plugin", verb.rawValue, row.id, "--scope", row.scope], folder, 30)
            guard result.status == 0 else { return Self.failureLine(result) }
        } catch {
            return error.localizedDescription
        }
        note = Self.appliesNote
        return await load()
    }

    func cancelUninstall() { confirming = nil }

    // MARK: Browse available

    static let browseArguments = ["plugin", "list", "--available", "--json"]
    /// The most rows drawn at once: the available list held 4107 entries when this was planned.
    static let shownLimit = 50
    @Published private(set) var available: [AvailablePlugin]?

    /// The entries of the available list, or the reason the text is not one. An entry without `pluginId` is dropped.
    static func parseAvailable(_ text: String) -> (rows: [AvailablePlugin], failure: String?) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let entries = object["available"] as? [Any] else {
            return ([], "claude plugin list --available did not print a plugin list.")
        }
        let installed = Set((object["installed"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["id"] as? String })
        let rows = entries.compactMap { element -> AvailablePlugin? in
            guard let entry = element as? [String: Any], let id = entry["pluginId"] as? String else { return nil }
            return AvailablePlugin(id: id, name: entry["name"] as? String ?? id, description: entry["description"] as? String ?? "",
                                   installed: installed.contains(id))
        }
        return (rows, nil)
    }

    /// The first `limit` entries whose name or description holds `filter` (case-insensitive; all when empty), and how many more match.
    static func matching(_ rows: [AvailablePlugin], filter: String, limit: Int = shownLimit) -> (shown: [AvailablePlugin], more: Int) {
        let wanted = filter.trimmingCharacters(in: .whitespaces)
        let hits = wanted.isEmpty ? rows : rows.filter {
            $0.name.localizedCaseInsensitiveContains(wanted) || $0.description.localizedCaseInsensitiveContains(wanted)
        }
        return (Array(hits.prefix(limit)), max(0, hits.count - limit))
    }

    func isInstalled(_ plugin: AvailablePlugin) -> Bool { plugin.installed || rows?.contains { $0.id == plugin.id } == true }

    /// Reads the marketplaces' plugins; only on a press, because the list is large. Returns the failure line.
    func browse() async -> String? {
        do {
            let result = try await runner(Self.browseArguments, folder, 60)
            guard result.status == 0 else { return Self.failureLine(result) }
            let parsed = Self.parseAvailable(result.stdout)
            if parsed.failure == nil { available = parsed.rows }
            return parsed.failure
        } catch {
            return error.localizedDescription
        }
    }

    /// Installs for the user scope with no `-y` and no `--accept-command`: a plugin that needs approval refuses, and the
    /// refusal text is the failure line. Then reads the installed list again.
    func install(_ plugin: AvailablePlugin) async -> String? {
        guard !running else { return nil }
        guard Self.validId(plugin.id) else { return "\(plugin.id) is not a plugin id Helm can pass on, so nothing ran." }
        running = true
        defer { running = false }
        do {
            let result = try await runner(["plugin", "install", plugin.id, "--scope", "user"], folder, 120)
            guard result.status == 0 else { return Self.failureLine(result) }
        } catch {
            return error.localizedDescription
        }
        note = Self.appliesNote
        return await load()
    }
}

/// The `/plugin` content: installed plugins with Enable or Disable and Uninstall.
struct PluginSheet: View {
    @StateObject private var model: PluginModel
    @Binding var failure: String?
    @Binding var progress: String?
    @State private var filter = ""

    init(model: PluginModel, failure: Binding<String?>, progress: Binding<String?>) {
        _model = StateObject(wrappedValue: model)
        _failure = failure
        _progress = progress
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let rows = model.rows {
                if rows.isEmpty {
                    Text("No plugins installed.").kitType(.body).foregroundStyle(Ink.muted)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(rows) { row($0) }
                        }
                    }
                    .frame(maxHeight: Metric.outputMaxHeight)
                }
            }
            if let note = model.note { Text(note).kitType(.meta).foregroundStyle(Ink.muted) }
            browse
        }
        .task { if model.rows == nil { await work("Reading the plugin list") { await model.load() } } }
    }

    @ViewBuilder private var browse: some View {
        if let available = model.available {
            let hits = PluginModel.matching(available, filter: filter)
            TextField("Filter by name or description", text: $filter).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(hits.shown) { plugin in
                        HStack(spacing: Space.md) {
                            VStack(alignment: .leading, spacing: Space.none) {
                                Text(verbatim: plugin.id).kitType(.body).foregroundStyle(Ink.text).lineLimit(1)
                                Text(verbatim: plugin.description).kitType(.meta).foregroundStyle(Ink.muted).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            if model.isInstalled(plugin) {
                                Text("installed").kitType(.meta).foregroundStyle(Ink.textSecondary)
                            } else {
                                Button("Install") { Task { await work("Installing \(plugin.id)") { await model.install(plugin) } } }
                                    .buttonStyle(.kit).disabled(model.running)
                            }
                        }
                    }
                    if hits.more > 0 {
                        Text("\(hits.more) more, narrow the filter").kitType(.meta).foregroundStyle(Ink.muted)
                    }
                }
            }
            .frame(maxHeight: Metric.outputMaxHeight)
        } else {
            HStack {
                Spacer()
                Button("Browse Available") { Task { await work("Reading the marketplaces") { await model.browse() } } }
                    .buttonStyle(.kit).disabled(model.running)
            }
        }
    }

    private func row(_ row: PluginRow) -> some View {
        HStack(spacing: Space.md) {
            Text(verbatim: row.id).kitType(.body).foregroundStyle(Ink.text).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            Text(verbatim: row.version).kitType(.meta).foregroundStyle(Ink.muted)
            Text(verbatim: row.scope).kitType(.meta).foregroundStyle(Ink.muted)
            Text(row.enabled ? "enabled" : "disabled").kitType(.meta).foregroundStyle(Ink.textSecondary)
            Button(row.enabled ? "Disable" : "Enable") {
                let verb: PluginModel.Verb = row.enabled ? .disable : .enable
                Task { await work("Updating \(row.id)") { await model.change(verb, row) } }
            }
            .buttonStyle(.kit).disabled(model.running)
            if model.confirming == row.key {
                Button("Confirm Uninstall") { Task { await work("Uninstalling \(row.id)") { await model.change(.uninstall, row) } } }
                    .buttonStyle(.kit).disabled(model.running)
                Button("Cancel") { model.cancelUninstall() }.buttonStyle(.kit)
            } else {
                Button("Uninstall") { Task { _ = await model.change(.uninstall, row) } }.buttonStyle(.kit).disabled(model.running)
            }
        }
    }

    /// Runs one model call under the progress line and shows its failure line.
    private func work(_ label: String, _ call: () async -> String?) async {
        failure = nil
        progress = label
        failure = await call()
        progress = nil
    }
}
