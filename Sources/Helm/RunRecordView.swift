import SwiftUI

/// The run-record screen: scope picker and role rows from `trace render`.
/// Loads on appear, on a project change, on a picker change and on Refresh, and at no other time (D-07).
struct RunRecordView: View {
    let project: String?
    var rows: [WorkflowBoard.Row] = []
    var message: String?

    @StateObject private var store = RunRecordStore()
    @State private var expanded: Set<String> = []

    /// A line that can hold a file path: a link when a project is open (D-06), else plain text.
    @ViewBuilder private func linked(_ line: String) -> some View {
        if let project {
            FileLinkView(text: line, project: URL(fileURLWithPath: project), worktree: nil)
        } else {
            Text(line)
        }
    }

    var body: some View {
        let text = RunRecordText.make(phase: store.phase, result: store.result)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text("Run record").kitType(.section).foregroundStyle(Ink.text)
                KitStageActionRow(primaryTitle: "Refresh", onPrimary: { store.refresh() }, secondary: {
                    Picker("Scope", selection: Binding(get: { store.phase }, set: { store.select(phase: $0) })) {
                        ForEach(RunRecordText.options(rows: rows), id: \.phase) { Text($0.label).tag($0.phase) }
                    }
                    .labelsHidden()
                }, menu: { EmptyView() })
                if store.result == nil { Text("Loading").kitType(.meta).foregroundStyle(Ink.textSecondary) }
                ForEach(text.reasons, id: \.self) { linked($0).kitType(.meta).foregroundStyle(Ink.waiting) }
                if let scope = text.scopeLine { linked(scope).kitType(.meta).foregroundStyle(Ink.textSecondary) }
                if let reviews = text.reviewsLine { Text(reviews).kitType(.meta).foregroundStyle(Ink.textSecondary) }
                ForEach(text.roles, id: \.name) { role in
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.sm) {
                            Text(role.name).kitType(.section).foregroundStyle(Ink.text)
                            Button { toggle(role.name) } label: { Text(expanded.contains(role.name) ? "Hide" : "Show") }
                                .buttonStyle(.kit)
                        }
                        Text(role.figures).kitType(.meta).foregroundStyle(Ink.text)
                        Text(role.wallClock).kitType(.meta).foregroundStyle(Ink.textSecondary)
                        if expanded.contains(role.name) {
                            ForEach(Array(role.dispatchRows.enumerated()), id: \.offset) { _, row in
                                Text(row).kitType(.meta).foregroundStyle(Ink.textSecondary)
                            }
                        }
                    }
                }
                if let message { Text(message).kitType(.meta).foregroundStyle(Ink.textSecondary) }
            }
            .padding(Space.sm)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { store.open(project: project) }
        .onChange(of: project) { store.open(project: project) }
    }

    private func toggle(_ name: String) {
        if expanded.contains(name) { expanded.remove(name) } else { expanded.insert(name) }
    }
}
