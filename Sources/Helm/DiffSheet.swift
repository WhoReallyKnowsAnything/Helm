import SwiftUI

/// The `/diff` content (D-46): the session folder's uncommitted changes, per file, read-only. Nothing here changes the repo.
struct DiffSheet: View {
    enum Row: Equatable {
        case header(path: String, added: Int, removed: Int)
        case line(WorkspaceDiff.Kind, String)
        case more(Int)
    }

    /// One header per file, its lines under it in order, and a last row for lines the parser cut.
    static func rows(_ parsed: WorkspaceDiff.Parsed) -> [Row] {
        var rows: [Row] = []
        for section in parsed.sections {
            rows.append(.header(path: section.path, added: section.added, removed: section.removed))
            rows += section.lines.map { .line($0.kind, $0.text) }
        }
        if parsed.more > 0 { rows.append(.more(parsed.more)) }
        return rows
    }

    let folder: String
    let load: () async -> WorkspaceDiff.Result
    @Binding var failure: String?
    @Binding var progress: String?
    /// Nil while the diff loads; tests pass a result.
    @State var result: WorkspaceDiff.Result?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.none) {
            switch result {
            case .clean:
                KitNotice(text: "No changes in \(folder)")
            case .sections(let parsed):
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.none) {
                        ForEach(Array(Self.rows(parsed).enumerated()), id: \.offset) { _, row in view(row) }
                    }
                }
                .frame(maxHeight: Metric.outputMaxHeight)
            case .failure, nil:
                EmptyView()
            }
        }
        .task { await run() }
    }

    @ViewBuilder private func view(_ row: Row) -> some View {
        switch row {
        case .header(let path, let added, let removed):
            HStack(spacing: Space.md) {
                Text(path).kitType(.section).foregroundStyle(Ink.text).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("+\(added)").kitType(.meta).foregroundStyle(Ink.diffAddedText)
                Text("-\(removed)").kitType(.meta).foregroundStyle(Ink.diffRemovedText)
            }
            .padding(.top, Space.md)
        case .line(let kind, let text):
            Text(text).kitType(.meta).foregroundStyle(Self.text(kind))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Self.fill(kind))
        case .more(let count):
            Text("\(count) more lines").kitType(.meta).foregroundStyle(Ink.muted).padding(.top, Space.md)
        }
    }

    private static func text(_ kind: WorkspaceDiff.Kind) -> Color {
        switch kind {
        case .added: Ink.diffAddedText
        case .removed: Ink.diffRemovedText
        case .context: Ink.text
        case .hunk, .meta: Ink.muted
        }
    }

    private static func fill(_ kind: WorkspaceDiff.Kind) -> Color {
        switch kind {
        case .added: Ink.diffAddedFill
        case .removed: Ink.diffRemovedFill
        default: .clear
        }
    }

    private func run() async {
        guard result == nil else { return }
        progress = "Reading diff"
        let loaded = await load()
        progress = nil
        if case .failure(let reason) = loaded { failure = reason }
        result = loaded
    }
}
