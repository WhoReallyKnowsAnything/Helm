import SwiftUI

/// The `/bug`, `/share` and `/feedback` sheet (D-74, D-75): one report field and one consent box. Nothing is sent on open or close;
/// Submit sends one `submit_feedback` (SPIKE.md rows 69 and 70, validated) carrying the `description` field the verdict names.
/// The verdict holds field names only and no full success answer, so the answer body is shown as text and never parsed.
struct FeedbackSheet: View {
    struct Outcome: Equatable {
        var failure: String?
        /// The success body as text; nil on a failure.
        var answer: String?
    }

    /// States what Submit sends. The verdict's `request` names `description` only, but the binary also knows an
    /// `attach_transcript` field whose default no probe settled, so the label says the transcript may ride along.
    static let consentLabel = "Send this report to Anthropic. Claude Code may attach this session's conversation transcript to it."

    static let refusal = "Write a report and tick the box to send it."

    /// Sends nothing unless `report` holds text and `consent` is on; otherwise one `submit_feedback` with the report as typed.
    static func submit(report: String, consent: Bool, call: AppAction.ControlCall) async -> Outcome {
        guard consent, !report.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return Outcome(failure: refusal) }
        guard let answer = await call(.submitFeedback, ["description": report]) else { return Outcome(failure: AppAction.noAnswerMessage) }
        if let error = answer.error { return Outcome(failure: error) }
        guard let body = answer.body, !body.isEmpty, body != "{}" else { return Outcome(answer: "Report sent") }
        return Outcome(answer: body)
    }

    let call: AppAction.ControlCall
    @Binding var failure: String?
    @Binding var progress: String?
    /// Tests pass a filled-in report.
    @State var report = ""
    @State var consent = false
    @State var answer: String?
    @State private var running = false

    private var canSubmit: Bool {
        consent && !running && !report.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Report").kitType(.meta).foregroundStyle(Ink.muted)
            TextEditor(text: $report)
                .frame(minHeight: Metric.promptFieldMaxHeight, maxHeight: Metric.outputMaxHeight)
                .disabled(running)
            Toggle(Self.consentLabel, isOn: $consent).disabled(running)
            if let answer {
                Text(verbatim: answer).kitType(.meta).foregroundStyle(Ink.textSecondary)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.sm) {
                Spacer()
                Button("Submit") { submit() }.buttonStyle(.kitPrimary).disabled(!canSubmit)
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        running = true
        failure = nil
        answer = nil
        progress = "Sending the report"
        let text = report
        Task {
            defer { running = false; progress = nil }
            let outcome = await Self.submit(report: text, consent: consent, call: call)
            if let reason = outcome.failure { failure = reason; return }
            // A sent report is cleared so a second press cannot send it twice; an error keeps the text.
            report = ""
            consent = false
            answer = outcome.answer
        }
    }
}
