import SwiftUI

struct ReleaseNotesFailure: Error, LocalizedError, Equatable {
    let reason: String
    var errorDescription: String? { reason }
}

/// The versions behind `/release-notes` (D-60): the changelog Claude Code caches itself, else the recorded changelog URL.
@MainActor final class ReleaseNotesModel: ObservableObject {
    struct Section: Equatable, Identifiable {
        let version: String
        let lines: [String]
        var id: String { version }
    }

    /// SPIKE.md row 55 (validated: HTTP 200); the same URL is the verdict's `url`.
    static let changelogURL = URL(string: "https://raw.githubusercontent.com/anthropics/claude-code/refs/heads/main/CHANGELOG.md")!
    static let maxVersions = 50
    private static let heading = try! Regex(#"## (\d+(?:\.\d+)*)\s*"#)

    /// `## <version>` sections in file order, up to the newest `maxVersions`. Text before the first heading and a heading that
    /// is not a version are dropped; blank lines are dropped.
    static func parse(_ text: String) -> [Section] {
        var sections: [Section] = []
        var version: String?
        var lines: [String] = []
        func close() {
            if let version { sections.append(Section(version: version, lines: lines)) }
            lines = []
        }
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("## ") {
                close()
                version = line.wholeMatch(of: heading).flatMap { $0.output[1].substring.map(String.init) }
            } else if version != nil, !line.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append(line.trimmingCharacters(in: .whitespaces))
            }
        }
        close()
        return Array(sections.prefix(maxVersions))
    }

    /// The default fetch: 15 s timeout, a non-2xx status is a failure.
    static func fetchChangelog(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw ReleaseNotesFailure(reason: "The changelog server answered HTTP \(status).")
        }
        return String(decoding: data, as: UTF8.self)
    }

    @Published private(set) var sections: [Section]?
    @Published var selected: String?

    /// Reads `<home>/.claude/cache/changelog.md`; fetches `changelogURL` only when that file gives no versions.
    /// Returns the failure line, nil on success.
    func load(home: String, fetch: (URL) async throws -> String) async -> String? {
        let path = home + "/.claude/cache/changelog.md"
        let text = await Task.detached { FileManager.default.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) } }.value
        let cached = text.map { Self.parse($0) } ?? []
        var found = cached
        if cached.isEmpty {
            do { found = Self.parse(try await fetch(Self.changelogURL)) } catch { return error.localizedDescription }
            if found.isEmpty { return "The changelog lists no versions." }
        }
        sections = found
        selected = found.first?.version
        return nil
    }
}

/// The `/release-notes` content: versions on the left, the selected version's notes on the right.
struct ReleaseNotesSheet: View {
    @StateObject private var model: ReleaseNotesModel
    let home: String
    let fetch: (URL) async throws -> String
    let workspace: WorkspaceOpening
    @Binding var failure: String?
    @Binding var progress: String?
    @State private var failed = false

    init(model: ReleaseNotesModel, home: String, fetch: @escaping (URL) async throws -> String, workspace: WorkspaceOpening,
         failure: Binding<String?>, progress: Binding<String?>) {
        _model = StateObject(wrappedValue: model)
        self.home = home
        self.fetch = fetch
        self.workspace = workspace
        _failure = failure
        _progress = progress
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let sections = model.sections {
                HStack(alignment: .top, spacing: Space.md) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(sections) { section in
                                Button(section.version) { model.selected = section.version }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(model.selected == section.version ? Ink.text : Ink.muted)
                            }
                        }
                    }
                    .frame(width: Metric.nodeMinWidth, alignment: .leading)
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(Array((sections.first { $0.version == model.selected }?.lines ?? []).enumerated()), id: \.offset) { _, line in
                                Text(verbatim: line).kitType(.body).foregroundStyle(Ink.text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .textSelection(.enabled)
                    }
                }
                .frame(maxHeight: Metric.outputMaxHeight)
            }
            if failed {
                HStack {
                    Spacer()
                    Button("Open Changelog") { workspace.open(ReleaseNotesModel.changelogURL) }.buttonStyle(.kit)
                }
            }
        }
        .task {
            guard model.sections == nil else { return }
            progress = "Reading the changelog"
            failure = await model.load(home: home, fetch: fetch)
            failed = failure != nil
            progress = nil
        }
    }
}
