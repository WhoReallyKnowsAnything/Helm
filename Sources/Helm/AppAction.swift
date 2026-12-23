import Foundation

/// The one place slash commands that act on app state run (D-02). `SlashMenu` routes a name to a `Request`, `PromptBoxModel`
/// publishes it, and `run` does the job through the closures in `Seams`, so a test passes recorders and touches no system service.
enum AppAction {
    enum Name: String, CaseIterable {
        case stop
        /// `/exit` and `/quit`: the project's Close flow, which asks the user first.
        case close
        /// `/copy [N]`: the Nth-latest finished assistant reply to the pasteboard.
        case copy
        /// `/export`: the conversation as plain text through a save panel.
        case export
        /// `/desktop` and `/app`: hand the session to Claude Desktop.
        case desktop
        /// `/focus`: toggle the conversation-only layout.
        case focus
        /// `/color <name>`: tint this session's accent; `default` clears it.
        case color
        /// `/voice`: ask macOS to start dictation in the prompt box.
        case voice
        /// `/rate-limit-options`: show the rate-limit card again.
        case rateLimitOptions
        /// `/reload-plugins`: the session's `reload_plugins` control request, its result in the message line.
        case reloadPlugins
        /// `/ultrareview [target]`: `claude ultrareview` as a job; the typed target is the argument.
        case ultrareview
        /// `/restart`: relaunch the session on its own conversation id.
        case restart
        /// `/branch` and `/fork <prompt>`: restart on a copy of the conversation under a fresh id; `fork` then sends the prompt.
        case branch, fork
        /// `/btw <question>`: a one-off forked `claude -p` run whose answer shows in a card.
        case btw
        /// `/plan [description]`: switch the session to plan mode, then send the description.
        case plan
        /// `/background` and `/bg`: hand the session to a background agent with `claude --bg --resume <id>`.
        case background
        /// `/remote-control`: relaunch the session on its own id with `--remote-control`, then say where to find it.
        case remoteControl
    }

    struct Request: Equatable {
        let name: Name
        /// What was typed after the command name, trimmed.
        let arguments: String
    }

    /// What an action may do. Later plans add a closure per case; each defaults to doing nothing.
    struct Seams {
        var interrupt: () -> Void = {}
        /// Nil for a node with no project row to close (a worker view).
        var close: (() -> Void)?
        var items: () -> [ConversationItem] = { [] }
        /// Puts text on the pasteboard; the real one is set in `Live`.
        var copy: (String) -> Void = { _ in }
        /// Starts `/export`; `Live` runs `AppAction.export` in a task and shows its message.
        var export: () -> Void = {}
        var sessionId: () -> String? = { nil }
        /// Opens a URL in the browser or app; `Live` passes `WorkspaceOpening.open`.
        var open: (URL) -> Void = { _ in }
        /// Flips focus mode and returns whether it is now on; nil when the host has no layout to change.
        var toggleFocus: (() -> Bool)?
        /// Stores this session's tint, nil clears it.
        var setTint: (AccentChoice?) -> Void = { _ in }
        /// Asks macOS to start dictation in the focused field; false when nothing took the action.
        var startDictation: () -> Bool = { false }
        /// Un-dismisses the rate-limit card; false when the session holds no hit limit.
        var showRateLimit: () -> Bool = { false }
        /// Starts `/reload-plugins`; `Live` runs `ReloadGate` in a task and shows its message.
        var reloadPlugins: () -> Void = {}
        /// Starts `/ultrareview` for the typed target and returns the message line.
        var ultrareview: (String) -> String? = { _ in nil }
        /// Starts `/restart`; `Live` runs `RestartGate` in a task and shows its message.
        var restart: () -> Void = {}
        /// Starts `/branch` or `/fork` (the command name without the slash) with the typed prompt.
        var fork: (String, String) -> Void = { _, _ in }
        /// Starts `/btw` for the typed question and returns the message line.
        var btw: (String) -> String? = { _ in nil }
        /// Starts `/plan` with the typed description; `Live` runs `PlanGate` in a task and shows its message.
        var plan: (String) -> Void = { _ in }
        /// Starts `/background`; `Live` runs `BackgroundGate` in a task and shows its message.
        var background: () -> Void = {}
        /// Starts `/remote-control`; `Live` runs `RemoteControlGate` in a task and shows its message.
        var remoteControl: () -> Void = {}
    }

    /// The answer to one control request: the success body as JSON text, or the error text.
    struct ControlAnswer: Equatable {
        var body: String?
        var error: String?
    }

    /// One control request with its recorded fields, awaited by request id (10 s); nil when it cannot be sent or times out.
    typealias ControlCall = (ControlLineWriter.Subtype, [String: Any]) async -> ControlAnswer?

    static let noAnswerMessage = "No answer from the session. Is a turn running?"

    /// The message for a `reload_plugins` answer (SPIKE.md row 54, validated). The recorded success body carries `agents`,
    /// `commands`, `mcpServers` and `plugins` lists and `error_count`: each shows as its own field name and count.
    static func reloadMessage(_ answer: ControlAnswer?) -> String {
        guard let answer else { return noAnswerMessage }
        if let error = answer.error { return error }
        guard let body = answer.body, let object = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] else {
            return "Reloaded plugins"
        }
        let counts = object.sorted { $0.key < $1.key }.compactMap { key, value -> String? in
            if let list = value as? [Any] { return "\(key) \(list.count)" }
            if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return "\(key) \(number)" }
            return nil
        }
        return counts.isEmpty ? "Reloaded plugins" : "Reloaded plugins: " + counts.joined(separator: ", ")
    }

    /// Keeps one `/reload-plugins` request out at a time.
    @MainActor final class ReloadGate {
        private(set) var pending = false

        /// The message for the answer; nil, with nothing sent, while an earlier request is still out.
        func run(send: () async -> ControlAnswer?) async -> String? {
            guard !pending else { return nil }
            pending = true
            defer { pending = false }
            return reloadMessage(await send())
        }
    }

    /// Keeps one `/restart` out at a time and words the refusals.
    @MainActor final class RestartGate {
        private(set) var pending = false

        /// The message to show; nil on success (the rebuilt view is the result) and, with nothing called, while a restart runs.
        func run(sessionId: String?, relaunch: (@MainActor (String) async throws -> Void)?) async -> String? {
            guard !pending else { return nil }
            guard let sessionId, !sessionId.isEmpty else { return "Send a first message, then run /restart" }
            guard let relaunch else { return "Restart is not available for worker sessions." }
            pending = true
            defer { pending = false }
            do { try await relaunch(sessionId) } catch { return error.localizedDescription }
            return nil
        }
    }

    /// Keeps one `/branch` or `/fork` out at a time and words the refusals.
    @MainActor final class ForkGate {
        private(set) var pending = false

        /// The message to show; nil on success and, with nothing called, while a fork runs.
        func run(command: String, sessionId: String?, prompt: String,
                 fork: (@MainActor (_ parent: String, _ newId: String, _ prompt: String) async throws -> Void)?,
                 newId: () -> String = SessionFork.newId) async -> String? {
            guard !pending else { return nil }
            guard let sessionId, !sessionId.isEmpty else { return "Send a first message, then run /\(command)" }
            guard let fork else { return "Branch is not available for worker sessions." }
            pending = true
            defer { pending = false }
            do { try await fork(sessionId, newId(), prompt) } catch { return error.localizedDescription }
            return nil
        }
    }

    /// Keeps one `/plan` out at a time. The description is delivered only after a success answer, so it never runs in the old mode.
    @MainActor final class PlanGate {
        private(set) var pending = false

        /// The message to show; nil, with nothing sent, while an earlier `/plan` is still out. `deliver` returns a failure reason or nil.
        func run(description: String, send: () async -> ControlAnswer?, deliver: (String) async -> String?) async -> String? {
            guard !pending else { return nil }
            pending = true
            defer { pending = false }
            guard let answer = await send() else { return noAnswerMessage }
            if let error = answer.error { return error }
            guard !description.isEmpty else { return "Plan mode on" }
            return await deliver(description) ?? "Plan mode on"
        }
    }

    /// The arguments after `claude` for row 62: the verdict's `--bg` plus `--resume <id>`, which `claude --help` documents as the
    /// form that continues that session in the background. The verdict's `<text>` slot is left out: `/background` takes no text.
    /// The Code Mode setting is always passed: a resume without it drops a Code Mode conversation out for good, and an ordinary
    /// conversation stays ordinary with it.
    static func backgroundArguments(sessionId: String) -> [String] {
        ["--bg", "--resume", sessionId, "--settings", #"{"env":{"CLAUDE_CODE_EXPERIMENTAL_CODE_MODE":"1"}}"#]
    }

    /// Seconds the `claude --bg` call may take; it returns as soon as the agent is started.
    static let backgroundTimeoutSeconds = 30.0

    /// Keeps one `/background` out at a time and words the result. The running Helm session is left as it is: stopping it is
    /// `/stop` and `/exit`, and a handoff that failed half way must not also kill the session.
    @MainActor final class BackgroundGate {
        private(set) var pending = false

        /// The message to show; nil, with nothing run, while an earlier handoff is still out.
        func run(sessionId: String?, folder: String, runner: ClaudeCLI.Runner) async -> String? {
            guard !pending else { return nil }
            guard let sessionId, !sessionId.isEmpty else { return "Send first message, then run /background" }
            pending = true
            defer { pending = false }
            do {
                let result = try await runner(backgroundArguments(sessionId: sessionId), folder.isEmpty ? nil : folder, backgroundTimeoutSeconds)
                if result.status == 0 {
                    let line = lastLine(result.stdout)
                    return line.map { "Handed to a background agent: " + $0 } ?? "Handed to a background agent"
                }
                return lastLine(result.stderr) ?? "claude --bg exited with status \(result.status)"
            } catch {
                return error.localizedDescription
            }
        }

        private func lastLine(_ text: String) -> String? {
            text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
        }
    }

    /// Where a remote-controlled session is reached. SPIKE.md row 71 records no page of its own, so this is the `url` of row 72
    /// (the `teleport` verdict). Helm shows this text and never builds a link.
    static let remoteControlURL = URL(string: "https://claude.ai/code")!

    /// Keeps one `/remote-control` out at a time and words the refusals. The relaunch keeps the session's own history, so it
    /// resumes the session's id; the note travels into the rebuilt view and its link opens only on a click.
    @MainActor final class RemoteControlGate {
        private(set) var pending = false

        /// The message to show; nil on success (the rebuilt view starts with the note) and, with nothing called, while one runs.
        func run(sessionId: String?, relaunch: (@MainActor (String?, [String], RelaunchNote?) async throws -> Void)?) async -> String? {
            guard !pending else { return nil }
            guard let sessionId, !sessionId.isEmpty else { return "Send first message, then run /remote-control" }
            guard let relaunch else { return "Remote control is not available for worker sessions." }
            pending = true
            defer { pending = false }
            let note = RelaunchNote(message: "Remote control is on. Find this session at \(remoteControlURL.absoluteString)", link: remoteControlURL)
            do { try await relaunch(sessionId, ["--remote-control"], note) } catch { return error.localizedDescription }
            return nil
        }
    }

    /// SPIKE.md row 29 (validated): the binary has no per-session handoff scheme, so the page itself opens; the id gates the action only.
    static let desktopURL = URL(string: "https://clau.de/desktop")!

    /// Seconds to wait for the session's `export_conversation` answer before the Helm formatter takes over.
    static let exportWaitSeconds = 10.0

    /// Saves the conversation as text: the session's own export when `remote` answers in time, else `ConversationExport`.
    /// `panel` gets the default file name and returns the chosen URL, nil on cancel (nothing is written).
    @MainActor static func export(items: [ConversationItem], remote: () async -> String?, panel: (String) -> URL?,
                                  write: (String, URL) throws -> Void = { try $0.write(to: $1, atomically: true, encoding: .utf8) }) async -> String? {
        let text = await remote() ?? ConversationExport.text(items)
        guard let url = panel(ConversationExport.defaultName()) else { return nil }
        do { try write(text, url) } catch { return "Could not export: \(error.localizedDescription)" }
        return "Exported to \(url.lastPathComponent)"
    }

    /// Text of the `n`th-latest assistant item that is finished, counting from the end. Nil for `n` < 1 or beyond the replies.
    static func reply(_ items: [ConversationItem], n: Int) -> String? {
        let replies = items.compactMap { item -> String? in
            if case .assistant(_, let text, false) = item { return text }
            return nil
        }
        return n >= 1 && n <= replies.count ? replies[replies.count - n] : nil
    }

    /// Runs one request and returns the one-line message to show, or nil.
    @MainActor static func run(_ request: Request, seams: Seams) -> String? {
        switch request.name {
        case .stop:
            seams.interrupt()
            return "Stop sent"
        case .close:
            guard let close = seams.close else { return "Close the project from the sidebar" }
            close()
            return nil
        case .copy:
            let n = request.arguments.isEmpty ? 1 : Int(request.arguments)
            guard let n, let text = reply(seams.items(), n: n) else { return "No reply number \(request.arguments) to copy" }
            seams.copy(text)
            return "Copied reply \(n)"
        case .export:
            seams.export()
            return nil
        case .desktop:
            guard seams.sessionId() != nil else { return "Send a first message, then run /desktop" }
            seams.open(desktopURL)
            return "Opened Claude Desktop page in your browser"
        case .focus:
            guard let toggle = seams.toggleFocus else { return "Focus is not available here" }
            return FocusMode.message(on: toggle())
        case .color:
            let parsed = SessionTint.parse(request.arguments)
            guard parsed.valid else { return "Pick one of: " + SessionTint.names }
            seams.setTint(parsed.choice)
            return parsed.choice.map { "Accent set to \($0.rawValue)" } ?? "Accent cleared"
        case .voice:
            return seams.startDictation() ? nil : "Dictation did not start. Turn on Dictation in System Settings > Keyboard."
        case .rateLimitOptions:
            return seams.showRateLimit() ? nil : "No rate limit hit in session."
        case .reloadPlugins:
            seams.reloadPlugins()
            return nil
        case .ultrareview:
            return seams.ultrareview(request.arguments)
        case .restart:
            seams.restart()
            return nil
        case .branch, .fork:
            seams.fork(request.name.rawValue, request.arguments)
            return nil
        case .btw:
            return seams.btw(request.arguments)
        case .plan:
            seams.plan(request.arguments)
            return nil
        case .background:
            seams.background()
            return nil
        case .remoteControl:
            seams.remoteControl()
            return nil
        }
    }
}
