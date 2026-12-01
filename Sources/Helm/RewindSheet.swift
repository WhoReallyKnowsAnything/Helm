import SwiftUI

/// The `/rewind`, `/checkpoint` and `/undo` sheet (D-69): pick an earlier user message and rewind the session's files, its
/// conversation or both from it. The code rewind changes files, so it asks twice: the first press sends the dry run the verdict's
/// `request` names and shows its answer, the second press sends the real request.
enum RewindScope: String, CaseIterable, Identifiable {
    case code = "Code"
    case conversation = "Conversation"
    case both = "Both"
    var id: String { rawValue }
}

/// Which parts of row 64 the spike validated. `recorded` is copied from Tests/HelmTests/Fixtures/spike-verdicts.json (`rewind`
/// and `--resume-session-at`); RewindSheetTests fails when it and the file disagree.
struct RewindVerdicts: Equatable {
    var rewindFiles = true
    var resumeSessionAt = false

    static let recorded = RewindVerdicts()

    /// The scopes the sheet offers: one whose verdict is invalidated is left out; Both needs the two.
    var scopes: [RewindScope] {
        (rewindFiles ? [.code] : []) + (resumeSessionAt ? [.conversation] : []) + (rewindFiles && resumeSessionAt ? [.both] : [])
    }
}

/// What one press of the sheet's action button did.
@MainActor final class RewindModel: ObservableObject {
    @Published var picked: String? { didSet { if picked != oldValue { preview = nil; armed = nil } } }
    @Published var scope: RewindScope = .code { didSet { if scope != oldValue { preview = nil; armed = nil } } }
    /// The dry run's answer in words, once the first press got one.
    @Published private(set) var preview: String?
    @Published private(set) var failure: String?
    @Published private(set) var running = false
    private var armed: String?

    /// Where the button stands: the first press of a code rewind checks, the second rewinds.
    var armedForRewind: Bool { armed != nil && armed == picked }

    /// The dry run's answer in words: the changed files and line counts, or that nothing can be rewound.
    static func previewText(_ body: String?) -> String? {
        guard let body, let object = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] else { return "No details came back." }
        if object["canRewind"] as? Bool == false { return nil }
        let files = (object["filesChanged"] as? [Any])?.count ?? 0
        let added = object["insertions"] as? Int ?? 0, removed = object["deletions"] as? Int ?? 0
        return "\(files) file\(files == 1 ? "" : "s") would change (+\(added), -\(removed)). Press again to rewind."
    }

    /// One press. Returns the message to show once the rewind is done, nil while it still waits for a second press or failed.
    /// `relaunchAt` is nil for a session that cannot relaunch (a worker): the Conversation part then refuses.
    func press(sessionId: String?, call: AppAction.ControlCall, relaunchAt: (@MainActor (String, String) async throws -> Void)?) async -> String? {
        guard !running, let uuid = picked else { return nil }
        running = true
        failure = nil
        defer { running = false }
        if scope != .conversation {
            if armed != uuid {
                guard let answer = await call(.rewindFiles, ["user_message_id": uuid, "dry_run": true]) else { failure = AppAction.noAnswerMessage; return nil }
                if let error = answer.error { failure = error; return nil }
                guard let text = Self.previewText(answer.body) else { failure = "Nothing to rewind from this message."; return nil }
                preview = text
                armed = uuid
                return nil
            }
            guard let answer = await call(.rewindFiles, ["user_message_id": uuid, "dry_run": false]) else { failure = AppAction.noAnswerMessage; return nil }
            if let error = answer.error { failure = error; return nil }
            armed = nil
            preview = nil
            if scope == .code { return "Rewound files to the picked message" }
        }
        guard let sessionId, !sessionId.isEmpty, let relaunchAt else {
            failure = "Rewinding the conversation is not available for this session."
            return nil
        }
        do { try await relaunchAt(sessionId, uuid) } catch { failure = error.localizedDescription; return nil }
        return scope == .both ? "Rewound files and conversation" : "Rewound conversation to the picked message"
    }
}

struct RewindSheet: View {
    struct Row: Equatable, Identifiable {
        let id: String
        let title: String
    }

    /// Newest first, each with the first line of its text.
    static func rows(_ marks: [UserMark]) -> [Row] {
        marks.reversed().map { mark in
            let line = mark.text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return Row(id: mark.id, title: line.isEmpty ? "(empty message)" : line)
        }
    }

    let marks: [UserMark]
    let sessionId: String?
    let verdicts: RewindVerdicts
    let call: AppAction.ControlCall
    /// Restarts the session on the conversation up to a message (session id, message uuid); nil for a worker.
    let relaunchAt: (@MainActor (String, String) async throws -> Void)?
    @Binding var failure: String?
    @Binding var progress: String?
    let onDone: (String) -> Void
    @StateObject private var model = RewindModel()

    var body: some View {
        let rows = Self.rows(marks)
        let scopes = verdicts.scopes
        VStack(alignment: .leading, spacing: Space.md) {
            if rows.isEmpty {
                KitNotice(text: "No earlier messages with an id in this session.")
            } else if scopes.isEmpty {
                KitNotice(text: "Rewind is not available in this version of Claude Code.")
            } else {
                if scopes.count > 1 {
                    Picker("Rewind", selection: $model.scope) {
                        ForEach(scopes) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    if model.scope != .code && relaunchAt == nil {
                        Text("Rewinding the conversation is not available for worker sessions.").kitType(.meta).foregroundStyle(Ink.muted)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(rows) { row in
                            Button { model.picked = row.id } label: {
                                Text(verbatim: row.title).kitType(.body).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.kit).disabled(model.picked == row.id)
                        }
                    }
                }
                .frame(maxHeight: Metric.resumeListMaxHeight)
                if let preview = model.preview { Text(verbatim: preview).kitType(.body).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true) }
                Button { press() } label: { KitLabel(model.scope != .conversation && model.armedForRewind ? "Rewind Files" : "Rewind", icon: .reset) }
                    .buttonStyle(.kit).disabled(model.picked == nil || model.running)
            }
        }
        .onChange(of: model.failure) { failure = model.failure }
    }

    private func press() {
        progress = "Rewinding"
        Task {
            defer { progress = nil }
            if let message = await model.press(sessionId: sessionId, call: call, relaunchAt: relaunchAt) { onDone(message) }
        }
    }
}
