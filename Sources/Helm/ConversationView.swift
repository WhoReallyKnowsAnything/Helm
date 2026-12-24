import SwiftUI

/// Draws conversation items: user text, assistant Markdown, a collapsible line per tool call and status lines.
/// All of it is one text view (`TranscriptTextView`), so one selection can cross messages.
/// Items keep the parser's ids, so an expanded tool line stays expanded as new items arrive.
struct ConversationView: View {
    let items: [ConversationItem]
    var sentAt: [String: Date] = [:]
    @Environment(\.kitAccent) private var accent
    @State private var expanded: Set<String> = []
    @AppStorage(ConversationFont.familyKey) private var family = ConversationFont.defaultFamily
    @AppStorage(ConversationFont.sizeKey) private var size = ConversationFont.defaultSize

    var body: some View {
        TranscriptTextView(items: items, accent: accent, expanded: expanded, font: ConversationFont(family: family, size: size), sentAt: sentAt) { id in expanded.formSymmetricDifference([id]) }
    }

    /// What the view draws: one item, or a run of consecutive tool calls under one `tools` label.
    /// A group is keyed by its first tool's id, so an expanded entry stays open as the run grows.
    enum DisplayRow: Identifiable {
        case single(ConversationItem)
        case tools(id: String, [ConversationItem])

        var id: String {
            switch self {
            case .single(let item): return item.id
            case .tools(let id, _): return id
            }
        }
    }

    static func displayRows(_ items: [ConversationItem]) -> [DisplayRow] {
        var rows: [DisplayRow] = []
        for item in items {
            // A pending call that waits on the user stays its own visible line, never inside a collapsed run.
            if case .tool(let id, let name, _, let result) = item, !(name == "AskUserQuestion" && result == nil) {
                if case .tools(let groupId, let run)? = rows.last { rows[rows.count - 1] = .tools(id: groupId, run + [item]) }
                else { rows.append(.tools(id: id, [item])) }
            } else {
                rows.append(.single(item))
            }
        }
        return rows
    }

    /// The collapsed line of a tool run: one entry per group key with its call count, in first-seen order.
    static func toolGroups(_ run: [ConversationItem]) -> [(key: String, count: Int)] {
        var groups: [(key: String, count: Int)] = []
        for case .tool(_, let name, _, _) in run {
            let key = toolGroupKey(name)
            if let index = groups.firstIndex(where: { $0.key == key }) { groups[index].count += 1 } else { groups.append((key, 1)) }
        }
        return groups
    }

    /// `mcp__<server>__<tool>` groups by `<server>`; a native tool keeps its name. A server name may hold `-` or `_`.
    static func toolGroupKey(_ name: String) -> String {
        let parts = name.components(separatedBy: "__")
        return parts.count >= 2 && parts[0] == "mcp" && !parts[1].isEmpty ? parts[1] : name
    }

    /// Display only: the log text, which the effort reader parses, stays as it is.
    static func statusDisplay(_ text: String) -> String {
        for prefix in ["Set model to ", "Set effort level to "] where text.hasPrefix(prefix) {
            let rest = text.dropFirst(prefix.count)
            let tick = rest.hasPrefix("`") ? "`" : ""
            return prefix + tick + ControlPickerModel.label(String(rest.dropFirst(tick.count)))
        }
        return text
    }
}

/// The `✻ working… Ns` line above the prompt box. Draws nothing without a start time (no running turn).
/// Its left edge sits at the row label column: `Space.lg` container padding + `Space.md` row padding.
struct WorkingLine: View {
    let startedAt: Date?
    @Environment(\.kitAccent) private var accent

    static func text(elapsed: TimeInterval) -> String {
        let s = Int(max(0, elapsed))
        let units = [(s / 3600, "Hour"), (s % 3600 / 60, "Min"), (s % 60, "Sec")]
        let first = units.firstIndex { $0.0 > 0 } ?? 2
        return "working… " + units[first...].map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: " ")
    }

    var body: some View {
        if let startedAt {
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                HStack(spacing: Space.sm) {
                    Text("✻").foregroundStyle(accent.text).accessibilityHidden(true)
                    Text(verbatim: Self.text(elapsed: context.date.timeIntervalSince(startedAt))).foregroundStyle(Ink.textSecondary)
                }
                .kitType(.label)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Space.lg + Space.md)
                .padding(.vertical, Space.xs)
            }
        }
    }
}

/// A one-line message, and a link the user may open, that a relaunch carries into the rebuilt conversation view.
struct RelaunchNote: Equatable {
    var message: String
    var link: URL?
}

/// What a relaunch leaves for the view it rebuilds. The count rebuilds `Live`, which drops its own message, so `finish` sets the
/// note first and bumps the count second: the rebuilt view reads the note at start.
@MainActor final class RelaunchCarry: ObservableObject {
    @Published private(set) var relaunches = 0
    private(set) var note: RelaunchNote?

    func finish(_ note: RelaunchNote? = nil) {
        self.note = note
        relaunches += 1
    }
}

/// Owns the store for one out-log path. The caller keys it per node and path, so a switch rebuilds it.
/// The prompt box sits under the conversation. It is disabled when the session ended or the node has no inbox path.
struct ConversationHost: View {
    let path: String?
    var inboxPath: String?
    var ended = false
    /// The node's key in the request store and the store itself: its control state feeds the pickers and the stopper.
    var nodeKey = ""
    @ObservedObject var requests = RequestStore()
    /// What `/resume` restarts for this node; nil (a worker, or no folder) shows the worker note.
    var resume: ResumeTarget?
    /// Runs the project's Close flow for `/exit` and `/quit`; nil for a node with no project row.
    var close: (() -> Void)?
    /// Flips `/focus` and returns whether it is now on; nil shows a note.
    var toggleFocus: (() -> Bool)?
    /// Bumped after a relaunch, so a new store reads the rewritten out log from byte 0; it also carries the relaunch's message.
    @StateObject private var carry = RelaunchCarry()

    /// The box model for one inbox. No inbox path gives a model that fails every send.
    static func makeModel(inboxPath: String?, workspace: WorkspaceOpening = SystemWorkspace()) -> PromptBoxModel {
        PromptBoxModel(deliver: { text in
            guard let inboxPath else { return .failed("No inbox path is stored for this session.") }
            return InboxDelivery.append(text, inbox: inboxPath)
        }, deliverFiles: { text, files in
            guard let inboxPath else { return .failed("No inbox path is stored for this session.") }
            return InboxDelivery.append(text, inbox: inboxPath, files: files)
        }, workspace: workspace)
    }

    var body: some View {
        if let path {
            Live(path: path, inboxPath: inboxPath, ended: ended, nodeKey: nodeKey, requests: requests,
                 relaunch: resume.map { target in { id in try await target.relaunch(id: id); carry.finish() } },
                 relaunchWithFlags: resume.map { target in { id, flags, note in
                     try await target.relaunch(id: id, claudeFlags: flags)
                     carry.finish(note)
                 } },
                 carried: carry.note, close: close, toggleFocus: toggleFocus, fallbackCwd: resume?.cwd(session: "") ?? "",
                 forkAction: resume.map { target in { parent, newId, prompt in
                     try await SessionFork.start(parent: parent, newId: newId, prompt: prompt,
                                                 relaunch: { try await target.relaunch(id: $0, forkId: $1) },
                                                 deliver: { text in
                                                     guard let inbox = inboxPath else { return }
                                                     _ = await Task.detached { InboxDelivery.append(text, inbox: inbox) }.value
                                                 })
                     carry.finish()
                 } })
                .id(path + "#\(carry.relaunches)")
        } else {
            KitNotice(text: "no out log")
        }
    }

    private struct Live: View {
        @StateObject private var store: ConversationStore
        @StateObject private var box: PromptBoxModel
        @State private var effort: String?
        @State private var controlMessage: String?
        /// The page a relaunch says the session can be reached at; opened only by a click on its button.
        @State private var remoteLink: URL?
        @State private var mcpAsked = false
        @State private var reloadGate = AppAction.ReloadGate()
        @State private var restartGate = AppAction.RestartGate()
        @State private var forkGate = AppAction.ForkGate()
        @State private var planGate = AppAction.PlanGate()
        @State private var backgroundGate = AppAction.BackgroundGate()
        @State private var remoteGate = AppAction.RemoteControlGate()
        @ObservedObject private var btw = BtwStore.shared
        @ObservedObject private var ultrareview = UltrareviewStore.shared
        @State private var showSubagents = false
        @State private var chatArea = PromptBoxView.ChatArea()
        @ObservedObject var requests: RequestStore
        let canSend: Bool
        let ended: Bool
        let inboxPath: String?
        let nodeKey: String
        let relaunch: (@MainActor (String) async throws -> Void)?
        /// Relaunches with claude flags and a note the rebuilt view starts with; the id is nil for a teleport. Nil for a worker.
        let relaunchWithFlags: (@MainActor (String?, [String], RelaunchNote?) async throws -> Void)?
        let forkAction: (@MainActor (String, String, String) async throws -> Void)?
        let close: (() -> Void)?
        let toggleFocus: (() -> Bool)?
        /// The sheets' folder until the session's `init` names its own.
        let fallbackCwd: String
        let path: String
        @State private var tint: AccentChoice?
        /// The notice the user dismissed; a different notice shows again.
        @State private var dismissedLimit: RateLimitNotice?

        init(path: String, inboxPath: String?, ended: Bool, nodeKey: String, requests: RequestStore,
             relaunch: (@MainActor (String) async throws -> Void)?,
             relaunchWithFlags: (@MainActor (String?, [String], RelaunchNote?) async throws -> Void)?, carried: RelaunchNote?,
             close: (() -> Void)?, toggleFocus: (() -> Bool)?, fallbackCwd: String = "",
             forkAction: (@MainActor (String, String, String) async throws -> Void)? = nil) {
            self.fallbackCwd = fallbackCwd
            self.relaunch = relaunch
            self.relaunchWithFlags = relaunchWithFlags
            _controlMessage = State(initialValue: carried?.message)
            _remoteLink = State(initialValue: carried?.link)
            self.forkAction = forkAction
            self.close = close
            self.toggleFocus = toggleFocus
            self.path = path
            _tint = State(initialValue: SessionTint(defaults: .standard).choice(for: path))
            self.inboxPath = inboxPath
            self.nodeKey = nodeKey
            self.requests = requests
            _store = StateObject(wrappedValue: requests.conversationStore(for: path))
            _box = StateObject(wrappedValue: requests.box(for: nodeKey, inboxPath: inboxPath))
            canSend = inboxPath != nil && !ended
            self.ended = ended
        }

        /// Runs one blocking control write off the main actor and shows a failure or refusal in the box's failure line.
        private func send(_ write: @escaping @Sendable (String) -> InboxDelivery.Outcome) {
            guard let inbox = inboxPath else { controlMessage = "No inbox path is stored for this session."; return }
            controlMessage = nil
            Task {
                let outcome = await Task.detached { write(inbox) }.value
                if case .refused(let reason) = outcome { controlMessage = reason }
                if case .failed(let reason) = outcome { controlMessage = reason }
            }
        }

        private func interrupt() {
            let id = "app-" + UUID().uuidString
            requests.noteInterrupt(nodeKey: nodeKey, id: id)
            send { ControlLineWriter.appendInterrupt(id: id, inbox: $0) }
        }

        /// `/export`: asks the session for its own text (validated `export_conversation`), waits up to 10 s, else uses the Helm formatter.
        private func exportConversation() {
            Task {
                let items = store.items
                controlMessage = await AppAction.export(items: items, remote: { await remoteExport() }, panel: { name in
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = name
                    panel.allowedContentTypes = [.plainText]
                    return panel.runModal() == .OK ? panel.url : nil
                })
            }
        }

        private func remoteExport() async -> String? {
            guard let inbox = inboxPath, canSend else { return nil }
            let id = "app-" + UUID().uuidString
            let outcome = await Task.detached { ControlLineWriter.appendRequest(.exportConversation, id: id, inbox: inbox) }.value
            guard outcome == .sent else { return nil }
            let deadline = Date().addingTimeInterval(AppAction.exportWaitSeconds)
            while Date() < deadline {
                if let answer = store.controlResponses.first(where: { $0.id == id }) { return answer.body?["text"]?.string }
                try? await Task.sleep(for: .milliseconds(200))
            }
            return nil
        }

        /// The session-query seam of the settings sheets: sends one closed-enum control request, waits up to 10 s, returns the body as JSON text.
        private func query(_ name: String) async -> String? {
            guard let subtype = ControlLineWriter.Subtype(rawValue: name),
                  let answer = await awaitAnswer(subtype), answer.error == nil else { return nil }
            return answer.body
        }

        /// Sends one closed-enum control request and waits up to 10 s for its answer by request id; nil when it cannot be sent or times out.
        private func awaitAnswer(_ subtype: ControlLineWriter.Subtype, fields: [String: Any] = [:]) async -> AppAction.ControlAnswer? {
            guard let inbox = inboxPath, canSend else { return nil }
            let id = "app-" + UUID().uuidString
            let outcome = await Task.detached { ControlLineWriter.appendRequest(subtype, fields: fields, id: id, inbox: inbox) }.value
            guard outcome == .sent else { return nil }
            let deadline = Date().addingTimeInterval(AppAction.exportWaitSeconds)
            while Date() < deadline {
                if let answer = store.controlResponses.first(where: { $0.id == id }) {
                    return AppAction.ControlAnswer(body: answer.body?.jsonText, error: answer.error)
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            return nil
        }

        /// `/reload-plugins`: the message arrives in a task, after the handler's own return value is set.
        private func reloadPlugins() {
            Task {
                guard inboxPath != nil else { controlMessage = "No inbox path is stored for this session."; return }
                if let message = await reloadGate.run(send: { await awaitAnswer(.reloadPlugins) }) { controlMessage = message }
            }
        }

        /// `/restart`: success rebuilds this view through `relaunches`, so only a failure shows a message.
        private func restart() {
            Task {
                if let message = await restartGate.run(sessionId: store.sessionId, relaunch: relaunch) { controlMessage = message }
            }
        }

        /// `/plan [description]`: the description goes through the ordinary send path, only after the mode switch succeeded.
        private func plan(_ description: String) {
            Task {
                guard inboxPath != nil else { controlMessage = "No inbox path is stored for this session."; return }
                let message = await planGate.run(description: description,
                                                 send: { await awaitAnswer(.setPermissionMode, fields: ["mode": "plan"]) },
                                                 deliver: { text in
                    let rows = store.userRows
                    await box.send(text, terminalCommands: store.terminalSlashCommands, slashCommands: store.slashCommands)
                    if box.sent { store.echo(text, after: rows); return nil }
                    return box.message ?? "Plan mode is on, but the description was not sent."
                })
                if let message { controlMessage = message }
            }
        }

        /// `/background`: the message arrives in a task, after the handler's own return value is set.
        private func background() {
            Task {
                if let message = await backgroundGate.run(sessionId: store.sessionId, folder: store.cwd, runner: ClaudeCLI.claude) { controlMessage = message }
            }
        }

        /// `/remote-control`: success rebuilds this view carrying the note, so only a refusal or failure shows a message here.
        private func remoteControl() {
            Task {
                if let message = await remoteGate.run(sessionId: store.sessionId, relaunch: relaunchWithFlags) { controlMessage = message }
            }
        }

        private func fork(_ command: String, _ prompt: String) {
            Task {
                if let message = await forkGate.run(command: command, sessionId: store.sessionId, prompt: prompt, fork: forkAction) { controlMessage = message }
            }
        }

        private var pickers: ControlPickerModel {
            ControlPickerModel(
                currentModel: requests.control(for: nodeKey).model, currentEffort: effort, disabled: !canSend,
                onModel: { name in send { ControlLineWriter.appendSetModel(name, inbox: $0) } },
                onEffort: { level in effort = level; send { ControlLineWriter.appendEffort(level, inbox: $0) } },
            subagentCount: store.subagents.running.count, onSubagents: { showSubagents.toggle() })
        }

        var body: some View {
            VStack(spacing: Space.none) {
                ConversationView(items: store.items + store.pending, sentAt: store.sentAt)
                .overlay {
                    if SubagentPanel.isOpen(showSubagents, running: store.subagents.running.count) {
                        SubagentPanel(subagents: store.subagents.running, onClose: { showSubagents = false })
                    }
                }
                .onChange(of: store.subagents.running.count) { _, count in
                    showSubagents = SubagentPanel.isOpen(showSubagents, running: count)
                }
                VStack(spacing: Space.sm) {
                    if let limit = store.rateLimit, limit != dismissedLimit {
                        RateLimitCard(notice: limit, onDismiss: { dismissedLimit = limit })
                    }
                    if case .finished(let text, let status)? = ultrareview.states[store.cwd] {
                        UltrareviewCard(text: text, status: status, onDismiss: { ultrareview.dismiss(store.cwd) })
                    }
                    BtwCard(state: btw.states[store.cwd], onDismiss: { btw.dismiss(store.cwd) })
                }
                if let remoteLink {
                    HStack(spacing: Space.sm) {
                        Button("Open \(remoteLink.host() ?? remoteLink.absoluteString)") { SystemWorkspace().open(remoteLink) }.buttonStyle(.kit)
                        Button("Dismiss") { self.remoteLink = nil }.buttonStyle(.kit)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.md)
                }
                WorkingLine(startedAt: store.turnRunning ? store.turnStartedAt : nil)
                ControlPickers(model: pickers)
                PromptBoxView(
                    text: $box.draft,
                    entries: SlashMenu.entries(slashCommands: store.slashCommands, terminalCommands: store.terminalSlashCommands, text: box.draft),
                    enabled: canSend, message: controlMessage ?? box.message,
                    onSend: { let text = box.draft; let rows = store.userRows; Task { await box.send(text, terminalCommands: store.terminalSlashCommands, slashCommands: store.slashCommands); if box.sent { store.echo(text, after: rows) } } },
                    onEscape: interrupt,
                    terminalCommands: store.terminalSlashCommands, slashCommands: store.slashCommands,
                    onIntercept: { text in Task { await box.send(text, terminalCommands: store.terminalSlashCommands, slashCommands: store.slashCommands) } },
                    yieldsFocus: !requests.entries(for: nodeKey).isEmpty, shown: nodeKey + "|" + (inboxPath ?? ""),
                    attachments: box.attachments, onAttach: box.attach, onDetach: box.detach, chatArea: chatArea)
            }
            .background(PromptBoxView.ChatAreaView(area: chatArea))
            .onChange(of: ended, initial: true) { _, value in store.setEnded(value) }
            .onChange(of: requests.control(for: nodeKey).interrupt) {
                // D-14: once per interrupt, off the main actor, for this node's own inbox.
                guard requests.control(for: nodeKey).interrupt == .ended, let inbox = inboxPath else { return }
                Task.detached { ShellToolStopper.stop(inbox: inbox) }
            }
            .onChange(of: box.command) {
                // The list comes from init, which claude writes only on the first message, so ask the session now.
                if box.command == .mcp, canSend { mcpAsked = true; send { ControlLineWriter.appendMcpStatus(inbox: $0) } }
            }
            .onChange(of: box.appAction) {
                guard let request = box.appAction else { return }
                box.appAction = nil
                controlMessage = AppAction.run(request, seams: AppAction.Seams(
                    interrupt: interrupt, close: close, items: { store.items },
                    copy: { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) },
                    export: exportConversation, sessionId: { store.sessionId }, open: { SystemWorkspace().open($0) },
                    toggleFocus: toggleFocus,
                    setTint: { tint = $0; SessionTint(defaults: .standard).set($0, for: path) },
                    startDictation: { NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil) },
                    showRateLimit: { dismissedLimit = nil; return store.rateLimit != nil },
                    reloadPlugins: reloadPlugins,
                    ultrareview: { ultrareview.start(target: $0, folder: store.cwd) },
                    restart: restart, fork: fork,
                    btw: {
                        btw.start(question: $0, parent: store.sessionId ?? "", folder: store.cwd, launch: ForkLaunch(outLog: path),
                                  model: requests.control(for: nodeKey).model, effort: effort) ?? "Asking, answer shows above the prompt"
                    },
                    plan: plan, background: background, remoteControl: remoteControl))
            }
            .sheet(item: $box.command) { command in
                CommandSheet(command: command, cwd: store.cwd.isEmpty ? fallbackCwd : store.cwd, sessionId: store.sessionId, mcpServers: store.mcpServers, slashCommands: store.slashCommands,
                             skills: store.skills, mcpLoading: mcpAsked, relaunch: relaunch, query: query, tasks: store.tasks, userMarks: store.userMarks,
                             control: { await awaitAnswer($0, fields: $1) }, relaunchWithFlags: relaunchWithFlags, notify: { controlMessage = $0 }, onClose: { box.command = nil })
            }
            .sessionTint(tint)
        }
    }
}

extension JSONValue {
    /// The value as JSON text, for the session-query seam; nil when it holds no serializable object.
    var jsonText: String? {
        func any(_ value: JSONValue) -> Any {
            switch value {
            case .null: NSNull()
            case .bool(let flag): flag
            case .number(let number): number
            case .string(let text): text
            case .array(let items): items.map(any)
            case .object(let fields): fields.mapValues(any)
            }
        }
        guard JSONSerialization.isValidJSONObject(any(self)),
              let data = try? JSONSerialization.data(withJSONObject: any(self)) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
