import SwiftUI

/// The `/tasks` and `/bashes` sheet (D-71): the session's background tasks from its `task_*` events, each running one with a Stop button.
/// The sheet never edits the list; a stopped task changes status with the next `task_updated` event.
// `/workflows` is not a mode of this sheet: its verdict is invalidated (SPIKE.md row 68, no `task_type` was recorded for a
// workflow run), so the row is a note and no task is filtered out of this list as a workflow.
struct TasksSheet: View {
    /// One drawn row; `canStop` is true for a running task only.
    struct Row: Equatable, Identifiable {
        let id: String
        let title: String
        let detail: String
        let canStop: Bool
    }

    static func rows(_ tasks: [SessionTask]) -> [Row] {
        tasks.map { Row(id: $0.id, title: $0.title.isEmpty ? $0.id : $0.title,
                        detail: [$0.taskType, $0.status].filter { !$0.isEmpty }.joined(separator: ", "), canStop: $0.isRunning) }
    }

    /// Sends one `stop_task` for `id`; the error text of a failed answer or the no-answer line, nil on success.
    static func stop(_ id: String, call: AppAction.ControlCall) async -> String? {
        guard let answer = await call(.stopTask, ["task_id": id]) else { return AppAction.noAnswerMessage }
        return answer.error
    }

    let tasks: [SessionTask]
    let call: AppAction.ControlCall
    @Binding var failure: String?
    @State private var stopping: Set<String> = []

    var body: some View {
        let rows = Self.rows(tasks)
        VStack(alignment: .leading, spacing: Space.none) {
            if rows.isEmpty {
                KitNotice(text: "No background tasks in this session.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(rows) { row($0) }
                    }
                }
                .frame(maxHeight: Metric.resumeListMaxHeight)
            }
        }
    }

    private func row(_ row: Row) -> some View {
        HStack(spacing: Space.md) {
            Text(verbatim: row.title).kitType(.body).foregroundStyle(Ink.text).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: row.detail).kitType(.meta).foregroundStyle(Ink.muted)
            if row.canStop {
                Button("Stop") { stop(row.id) }.buttonStyle(.kit).disabled(stopping.contains(row.id))
            }
        }
    }

    private func stop(_ id: String) {
        guard !stopping.contains(id) else { return }
        stopping.insert(id)
        failure = nil
        let call = call
        Task {
            defer { stopping.remove(id) }
            if let reason = await Self.stop(id, call: call) { failure = reason }
        }
    }
}
