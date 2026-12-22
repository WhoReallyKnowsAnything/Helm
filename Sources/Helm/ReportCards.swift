import SwiftUI

/// The card of one problem report (D-05). It waits on no one, so it has one button, Dismiss, and its border is not the
/// waiting colour. Kind, detail and path are worker-written text, drawn verbatim so none of it reads as markdown, and
/// the path is plain text: nothing here opens or resolves it (D-16).
struct ReportCards: View {
    let report: ProblemReport
    /// Gets the report's id. The caller keeps the dismissed ids for the rest of the app run (D-15).
    let onDismiss: (_ id: String) -> Void
    /// "1 of N" while more cards wait on the same node, as the hold card shows it.
    var queueNote: String? = nil

    /// What a click on Dismiss does. A test calls it without a click.
    func dismiss() { onDismiss(report.id) }

    var body: some View {
        KitHoldCard(border: Ink.borderStrong) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(verbatim: report.kind.rawValue).kitType(.title).foregroundStyle(Ink.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: report.detail).font(KitType.meta.font).foregroundStyle(Ink.text)
                    .lineLimit(Metric.opTextLines).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(report.detail)
                if let path = report.path {
                    Text(verbatim: path).kitType(.meta).foregroundStyle(Ink.muted)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(path)
                }
            }
        } decision: {
            VStack(alignment: .leading, spacing: Space.sm) {
                if let queueNote {
                    Text(queueNote).kitType(.meta).foregroundStyle(Ink.muted)
                }
                Button { dismiss() } label: { Text("Dismiss") }
                    .buttonStyle(.kit)
                    .accessibilityLabel("Dismiss \(report.kind.rawValue) report")
            }
        }
    }
}
