import SwiftUI

/// One skill of the `/skills` list: the session's name, the SKILL.md description when a file gives one, and where it came from.
struct SkillRow: Equatable, Identifiable {
    var name: String
    var description: String
    /// "project", "user" (a SKILL.md found) or "session" (listed by the session only).
    var source: String
    var id: String { name }
}

/// The `/skills` content (D-62): the session's skills, filterable, each with its SKILL.md description when one exists.
struct SkillsSheet: View {
    static let filesOnlyLine = "From files. The session lists its own after the first message."

    /// The `name` and `description` of a SKILL.md: single-line values between the first two `---` lines.
    /// shortcut: a multi-line YAML description shows its first line, upgrade when a real skill needs more.
    static func frontmatter(_ text: String) -> (name: String?, description: String?) {
        let lines = text.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return (nil, nil) }
        let block = Array(lines[1..<end])
        func value(_ key: String) -> String? {
            guard let at = block.firstIndex(where: { $0.hasPrefix(key + ":") }) else { return nil }
            var text = block[at].dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
            if ["", ">", "|", ">-", "|-"].contains(text) {
                text = block[(at + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
                    .trimmingCharacters(in: .whitespaces) ?? ""
            }
            if text.count >= 2, let quote = text.first, "\"'".contains(quote), text.last == quote { text = String(text.dropFirst().dropLast()) }
            return text.isEmpty ? nil : text
        }
        return (value("name"), value("description"))
    }

    /// The SKILL.md files under `<root>/.claude/skills/<dir>/`, by folder name order.
    private static func files(root: String, source: String) -> [SkillRow] {
        let base = root + "/.claude/skills"
        let dirs = ((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []).sorted()
        return dirs.compactMap { dir in
            guard let data = FileManager.default.contents(atPath: base + "/" + dir + "/SKILL.md") else { return nil }
            let meta = frontmatter(String(decoding: data, as: UTF8.self))
            return SkillRow(name: meta.name ?? dir, description: meta.description ?? "", source: source)
        }
    }

    /// Every name init lists, each with a matching file's description (project before user, by frontmatter name or folder name);
    /// a name with no file is a "session" row. With no init names the rows are the files alone.
    static func rows(initNames: [String], cwd: String, home: String) -> [SkillRow] {
        let found = (cwd.isEmpty ? [] : files(root: cwd, source: "project")) + files(root: home, source: "user")
        if initNames.isEmpty {
            var seen = Set<String>()
            return found.filter { seen.insert($0.name).inserted }
        }
        return initNames.map { name in
            found.first { $0.name == name } ?? SkillRow(name: name, description: "", source: "session")
        }
    }

    /// The names in a `get_skills_dialog` body: `skills` holds names, or objects with a `name`.
    static func sessionNames(_ body: String) -> [String] {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any],
              let list = object["skills"] as? [Any] else { return [] }
        return list.compactMap { ($0 as? String) ?? ($0 as? [String: Any])?["name"] as? String }
    }

    /// The rows, plus the names the session's own dialog lists that init does not. The query is not called when `asks` is false.
    static func load(initNames: [String], cwd: String, home: String, asks: Bool, query: (String) async -> String?) async -> [SkillRow] {
        var rows = await Task.detached { Self.rows(initNames: initNames, cwd: cwd, home: home) }.value
        if asks, let body = await query(ControlLineWriter.Subtype.getSkillsDialog.rawValue) {
            let known = Set(rows.map(\.name))
            rows += sessionNames(body).filter { !known.contains($0) }.map { SkillRow(name: $0, description: "", source: "session") }
        }
        return rows
    }

    /// Rows whose name or description holds `filter`, case-insensitive; all rows when it is empty.
    static func filtered(_ rows: [SkillRow], by filter: String) -> [SkillRow] {
        let wanted = filter.trimmingCharacters(in: .whitespaces)
        return wanted.isEmpty ? rows : rows.filter {
            $0.name.localizedCaseInsensitiveContains(wanted) || $0.description.localizedCaseInsensitiveContains(wanted)
        }
    }

    let initNames: [String]
    let cwd: String
    let home: String
    let asksSession: Bool
    let query: (String) async -> String?
    @Binding var progress: String?
    /// Nil while the list loads; tests pass rows.
    @State var rows: [SkillRow]?
    @State private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let rows {
                if initNames.isEmpty { Text(Self.filesOnlyLine).kitType(.meta).foregroundStyle(Ink.muted) }
                TextField("Filter by name or description", text: $filter).textFieldStyle(.roundedBorder)
                let shown = Self.filtered(rows, by: filter)
                if shown.isEmpty {
                    Text("No skills match.").kitType(.body).foregroundStyle(Ink.muted)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            ForEach(shown) { row in
                                VStack(alignment: .leading, spacing: Space.none) {
                                    HStack(spacing: Space.md) {
                                        Text(verbatim: row.name).kitType(.body).foregroundStyle(Ink.text)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        Text(verbatim: row.source).kitType(.meta).foregroundStyle(Ink.textSecondary)
                                    }
                                    if !row.description.isEmpty {
                                        Text(verbatim: row.description).kitType(.meta).foregroundStyle(Ink.muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxHeight: Metric.outputMaxHeight)
                }
            }
        }
        .task {
            guard rows == nil else { return }
            progress = "Reading the skills"
            rows = await Self.load(initNames: initNames, cwd: cwd, home: home, asks: asksSession, query: query)
            progress = nil
        }
    }
}
