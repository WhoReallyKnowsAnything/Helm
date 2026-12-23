import SwiftUI

/// The run-record screen: the whole record's counts and review outcomes from `trace render`.
/// Loads on appear, on a project change and on Refresh, and at no other time (D-07).
struct RunRecordView: View {
    let project: String?
    var message: String?

    @StateObject private var store = RunRecordStore()

    /// A line that can hold a file path: a link when a project is open (D-06), else plain text.
    @ViewBuilder private func linked(_ line: String) -> some View {
        if let project {
            FileLinkView(text: line, project: URL(fileURLWithPath: project), worktree: nil)
        } else {
            Text(line)
        }
    }

    var body: some View {
        let text = RunRecordText.make(result: store.result)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text("Run record").kitType(.section).foregroundStyle(Ink.text)
                KitStageActionRow(primaryTitle: "Refresh", onPrimary: { store.refresh() }, secondary: { EmptyView() }, menu: { EmptyView() })
                if store.result == nil { Text("Loading").kitType(.meta).foregroundStyle(Ink.textSecondary) }
                ForEach(text.reasons, id: \.self) { linked($0).kitType(.meta).foregroundStyle(Ink.waiting) }
                if let scope = text.scopeLine { linked(scope).kitType(.meta).foregroundStyle(Ink.textSecondary) }
                if let counts = text.countsLine { Text(counts).kitType(.meta).foregroundStyle(Ink.textSecondary) }
                if let reviews = text.reviewsLine { Text(reviews).kitType(.meta).foregroundStyle(Ink.textSecondary) }
                if let message { Text(message).kitType(.meta).foregroundStyle(Ink.textSecondary) }
            }
            .padding(Space.sm)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { store.open(project: project) }
        .onChange(of: project) { store.open(project: project) }
    }
}
