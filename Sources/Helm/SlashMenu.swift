import Foundation

/// The slash-command menu list (D-14), built from the newest `init` event and the prompt text.
enum SlashMenu {
    static let maxEntries = 50

    /// Names in menu order: every init command except the terminal-only ones, plus every routed name. Supersedes D-14's allowlist.
    /// Empty unless the text starts with `/` and holds no whitespace yet.
    static func entries(slashCommands: [String], terminalCommands: [String] = [], text: String) -> [String] {
        guard text.hasPrefix("/"), !text.contains(where: \.isWhitespace) else { return [] }
        let typed = text.dropFirst().lowercased()
        let hidden = noteOnly.union(terminalCommands)
        let kept = Set(slashCommands.filter { !hidden.contains($0) })
            .union(Native.allCases.map(\.rawValue))
            .union(routes.keys)
        // String.contains("") is false, so a bare "/" must skip the filter.
        let matches = kept.sorted().filter { typed.isEmpty || $0.lowercased().contains(typed) }
        let prefixed = matches.filter { $0.lowercased().hasPrefix(typed) }
        let rest = matches.filter { !$0.lowercased().hasPrefix(typed) }
        return Array((prefixed + rest).prefix(maxEntries))
    }

    /// The draft after a pick: `/name ` replaces whatever was typed.
    static func pick(_ name: String) -> String { "/\(name) " }

    /// Commands the app answers with its own sheet instead of sending (D-04).
    enum Native: String, CaseIterable, Identifiable {
        case permissions, mcp, resume, config, login, logout, status, mobile, help, diff, hooks, memory, sandbox, statusline, keybindings, doctor, plugin, skills, cd, tasks, rewind, feedback, teleport, chrome, ide
        case releaseNotes = "release-notes"
        case designLogin = "design-login"
        case addDir = "add-dir"
        case setupBedrock = "setup-bedrock"
        case setupVertex = "setup-vertex"
        var id: String { rawValue }
    }

    enum Action: Equatable {
        case native(Native)
        case note(String)
        /// Send this text in place of what was typed (an alias).
        case rewrite(String)
        /// Open this URL in the browser; nothing is sent.
        case open(URL)
        /// Run this app action (D-02); nothing is sent.
        case app(AppAction.Request)
        case send
    }

    /// One row of the routing table (D-02): the form a name takes, whether it takes arguments, and what it does.
    struct Route: Equatable {
        enum Form: Equatable {
            case sheet(Native)
            /// The headless command to send instead; typed arguments follow it.
            case rewrite(String)
            case note(String)
            /// A bundled skill: sent when init lists it, else a note (D-17).
            case gated
            /// Opens this URL in the browser.
            case link(URL)
            /// Runs in the app through `AppAction`.
            case app(AppAction.Name)
        }
        let form: Form
        /// A pick of this name fills the draft so the user can type the argument.
        let takesArguments: Bool
        /// One line from INVENTORY.md "What it does"; the help sheet reads it.
        let summary: String

        static func sheet(_ native: Native, _ summary: String) -> Route { Route(form: .sheet(native), takesArguments: false, summary: summary) }
        static func rewrite(_ target: String, _ summary: String) -> Route { Route(form: .rewrite(target), takesArguments: true, summary: summary) }
        static func note(_ text: String, _ summary: String) -> Route { Route(form: .note(text), takesArguments: false, summary: summary) }
        static func link(_ url: String, _ summary: String) -> Route { Route(form: .link(URL(string: url)!), takesArguments: false, summary: summary) }
        static func gated(_ summary: String) -> Route { Route(form: .gated, takesArguments: false, summary: summary) }
        static func app(_ name: AppAction.Name, _ summary: String, takesArguments: Bool = false) -> Route {
            Route(form: .app(name), takesArguments: takesArguments, summary: summary)
        }
    }

    /// The `branch` or `fork` row for a `--fork-session` verdict: the app action when validated, else the recorded fallback note.
    static func forkRow(_ name: AppAction.Name, _ summary: String, validated: Bool, fallback: String?) -> Route {
        guard validated else { return .note(fallback ?? "/\(name.rawValue) needs claude's fork option, which this claude does not have", summary) }
        return .app(name, summary, takesArguments: name == .fork)
    }

    /// Lowercase command name to its form. Consulted before the generic note; later plans add rows here.
    static let routes: [String: Route] = [
        "allowed-tools": .sheet(.permissions, "Manage allow/ask/deny rules"),
        "continue": .sheet(.resume, "Resume a past session"),
        // `mobile` is a Native case; its aliases route to the same sheet.
        "ios": .sheet(.mobile, "QR code for the Claude mobile app"),
        "android": .sheet(.mobile, "QR code for the Claude mobile app"),
        "cost": .rewrite("usage", "Alias of /usage"),
        "stats": .rewrite("usage", "Alias of /usage, Stats tab"),
        "review": .rewrite("code-review", "Alias of /code-review"),
        "vim": .note("/vim was removed from Claude Code; Helm's prompt box has no Vim mode", "Removed in 2.1.92"),
        "ultraplan": .note("/ultraplan was removed from Claude Code; use /plan", "Removed; use plan mode"),
        "pr-comments": .note("/pr-comments was removed from Claude Code; ask Claude for the PR comments", "Removed in 2.1.91"),
        "terminal-setup": .note("Helm's prompt box already takes Shift+Return for a new line", "Shift+Enter keybinding for terminals"),
        "tui": .note("Helm is the UI", "Set TUI renderer"),
        "scroll-speed": .note("Scroll speed follows the macOS mouse setting", "Mouse wheel speed (fullscreen TUI)"),
        // URLs are the `url` values in Tests/HelmTests/Fixtures/spike-verdicts.json (SPIKE.md rows 20-27).
        "privacy-settings": .link("https://claude.ai/settings/data-privacy-controls", "Privacy settings / claude.ai link"),
        "upgrade": .link("https://claude.ai/upgrade/max?utm_source=claude_code&utm_medium=cli", "Upgrade plan page"),
        "install-slack-app": .link("https://slack.com/marketplace/A08SF47R6P4-claude", "Slack app OAuth in browser"),
        "install-github-app": .link("https://github.com/apps/claude/installations/new", "GitHub App + Actions setup"),
        "radio": .link("https://clau.de/radio", "Claude FM in browser"),
        // SPIKE.md row 25: no eligibility field in the binary, so the guest-passes article opens for everyone.
        "passes": .link("https://support.claude.com/en/articles/13456702-claude-code-guest-passes", "Share a free week (eligible accounts)"),
        // SPIKE.md row 26 invalidated: no sticker URL in the binary, so the recorded note is the form.
        "stickers": .note("No stickers page is known to Claude Code 2.1.332", "Sticker availability"),
        // SPIKE.md row 27 invalidated: no powerup URL in the binary, so the recorded docs URL opens.
        "powerup": .link("https://code.claude.com/docs/en", "Interactive feature lessons"),
        // SPIKE.md rows 12-19: no gate name in the 2.1.332 binary, so the note names none.
        "artifact-capabilities": .gated("Bundled skill, artifact runtime reference"),
        "artifact-diagramming": .gated("Bundled skill, artifact diagrams"),
        "claude-in-chrome": .gated("Bundled skill, browser task"),
        "motion": .gated("Bundled skill, animation artifact"),
        "slides": .gated("Bundled skill, slides artifact"),
        "whiteboard": .gated("Bundled skill, whiteboard artifact"),
        "ship": .gated("Bundled skill, push + PR + watch"),
        "steward": .gated("Bundled skill, watch PR and fix"),
        "stop": .app(.stop, "Stop the running turn"),
        "exit": .app(.close, "Close the project (asks first)"),
        "quit": .app(.close, "Close the project (asks first)"),
        "copy": .app(.copy, "Copy the latest reply, or /copy N for the Nth-latest", takesArguments: true),
        "export": .app(.export, "Save the conversation as a text file"),
        "desktop": .app(.desktop, "Continue this session in Claude Desktop"),
        "app": .app(.desktop, "Continue this session in Claude Desktop"),
        // D-44: Helm stays dark only (design/KIT.md D-07), so the note is the form.
        "theme": .note("Helm is dark only, so there is no theme to pick", "Pick a color theme"),
        "color": .app(.color, "Tint this session's accent, /color default resets it", takesArguments: true),
        "focus": .app(.focus, "Hide the sidebar, conversation only; run again to restore"),
        "diff": .sheet(.diff, "Show the folder's uncommitted changes, per file"),
        "hooks": .sheet(.hooks, "View hook configs"),
        "memory": .sheet(.memory, "Edit CLAUDE.md, auto memory toggle, entries"),
        "sandbox": .sheet(.sandbox, "Toggle sandbox mode"),
        "statusline": .sheet(.statusline, "Configure status line"),
        "keybindings": .sheet(.keybindings, "Open keybindings file"),
        "add-dir": .sheet(.addDir, "Add working directory"),
        // SPIKE.md row 53 (validated: `claude doctor` exits 0 with stdin closed), so the sheet runs it. Invalidated would be
        // the verdict's fallback note here and no `doctor` case. `/doctor` is the Native case itself; its row feeds /help.
        "doctor": .sheet(.doctor, "Setup checkup"),
        "checkup": .sheet(.doctor, "Setup checkup"),
        // SPIKE.md row 52 (validated: `claude plugin list --json` prints the installed plugins), so the sheet runs `claude plugin`.
        "plugin": .sheet(.plugin, "Plugin menu"),
        // SPIKE.md row 57 (validated: `get_skills_dialog` answers), so the sheet also asks the session. Invalidated would be
        // the same sheet with no query.
        "skills": .sheet(.skills, "List skills"),
        // SPIKE.md row 55 (validated: the changelog URL answers HTTP 200), so the sheet reads the local cache, then that URL.
        "release-notes": .sheet(.releaseNotes, "Changelog picker"),
        "setup-bedrock": .sheet(.setupBedrock, "Bedrock auth wizard"),
        "setup-vertex": .sheet(.setupVertex, "Vertex auth wizard"),
        // SPIKE.md row 54 (validated: `reload_plugins` answers with counts), so the request is sent. Invalidated would be
        // the verdict's fallback note here and no handler case.
        "reload-plugins": .app(.reloadPlugins, "Reload plugins"),
        // SPIKE.md row 56 (validated: `claude ultrareview --help` exits 0), so the job runs. Invalidated would be the
        // verdict's fallback note here and no job type.
        "ultrareview": .app(.ultrareview, "Cloud multi-agent review", takesArguments: true),
        "restart": .app(.restart, "Restart and resume"),
        // SPIKE.md rows 59 and 60 (validated: `--fork-session` with `--session-id`), so both are the app action. `forkRow` is
        // the verdict gate: an invalidated verdict makes each row the entry's recorded fallback note.
        "branch": forkRow(.branch, "Branch conversation here", validated: true, fallback: nil),
        "fork": forkRow(.fork, "Copy to background session", validated: true, fallback: nil),
        // SPIKE.md row 59 (validated): the side question is a forked `claude -p` run. Invalidated would be a note here.
        "btw": .app(.btw, "Side question, no history", takesArguments: true),
        // SPIKE.md row 62 (validated: `--bg` is in `claude --help`), so both names run `claude --bg --resume <id>`. Invalidated
        // would be the verdict's fallback note on both names and no handler case.
        "background": .app(.background, "Hand this session to a background agent"),
        "bg": .app(.background, "Hand this session to a background agent"),
        // SPIKE.md row 67 (invalidated: headless replies "/subtask isn't available in this environment."), so the row is the
        // verdict's fallback note and builds no handler. A validated verdict would be an argv runner like `background`, a control
        // call, or a `.send` row, by whether the verdict records `command`, `request` or neither.
        "subtask": Route(form: .note("/subtask has no Helm form: Claude Code answers it as unavailable outside its own terminal; ask Claude to use a subagent"),
                         takesArguments: true, summary: "Forked subagent"),
        // SPIKE.md row 66 (validated: `stop_task` answers), so the sheet lists `task_*` tasks with a Stop button. Invalidated
        // would draw the list with no button. `/tasks` is the Native case itself; its row feeds /help, and `bashes` is the alias.
        "tasks": .sheet(.tasks, "Background tasks, with Stop"),
        "bashes": .sheet(.tasks, "Background tasks, with Stop"),
        // SPIKE.md row 64 (`rewind_files` validated with a `dry_run` field; `--resume-session-at` invalidated), so the sheet
        // offers the Code scope only (`RewindVerdicts.recorded`). All invalidated would be the verdict's fallback note here and no
        // `rewind` case. `/rewind` is the Native case itself; its row feeds /help, and `checkpoint` and `undo` are aliases.
        "rewind": .sheet(.rewind, "Rewind code and/or conversation to a message"),
        "checkpoint": .sheet(.rewind, "Rewind code and/or conversation to a message"),
        "undo": .sheet(.rewind, "Rewind code and/or conversation to a message"),
        // SPIKE.md row 68 (invalidated: headless replies "/workflows isn't available in this environment."; no workflow
        // `task_type` was recorded), so the row is the verdict's fallback note and there is no workflows sheet.
        "workflows": .note("/workflows has no Helm form: Claude Code answers it as unavailable outside its own terminal, and Helm sees no workflow run events", "Workflow runs"),
        // SPIKE.md rows 69 and 70 (validated: `submit_feedback` is accepted, field `description`), so all three names open one
        // sheet. Invalidated would be the verdict's fallback note on each and no `feedback` case. `/feedback` is the Native case
        // itself; its row feeds /help.
        "bug": .sheet(.feedback, "Send a report to Anthropic"),
        "share": .sheet(.feedback, "Send a report to Anthropic"),
        "feedback": .sheet(.feedback, "Send a report to Anthropic"),
        // SPIKE.md row 77 (validated from the binary: `claude_authenticate`, field `loginWithClaudeAi`), so the sheet sends it on a
        // press. Invalidated would be the verdict's fallback note here and no `designLogin` case. `/design-login` is the Native
        // case itself; its row feeds /help. `design-consent` and `design-revoke` stay in `noteOnly`.
        "design-login": .sheet(.designLogin, "Sign in for design features"),
        // SPIKE.md row 72 (validated: `--teleport` is in `claude --help`; no command lists cloud sessions), so the sheet takes a
        // typed id and opens the recorded page. A found listing command would add a list. Invalidated would be the verdict's
        // fallback note on both names and no `teleport` case. `/teleport` is the Native case itself; its row feeds /help.
        "teleport": .sheet(.teleport, "Pull a cloud session here"),
        "tp": .sheet(.teleport, "Pull a cloud session here"),
        // SPIKE.md row 63 (validated: `set_cwd` answers with `cwd`), so the sheet sends it. Invalidated would be the verdict's
        // fallback note here and no `cd` case. `/cd` is the Native case itself; its row feeds /help.
        "cd": .sheet(.cd, "Move the session to another folder"),
        // SPIKE.md row 65 (validated: `set_permission_mode` answers with `mode`), so the request is sent. Invalidated would be
        // the verdict's fallback note here and no handler case.
        "plan": .app(.plan, "Enter plan mode, then send the description if given", takesArguments: true),
        // SPIKE.md row 71 (validated: `--remote-control` is in `claude --help`), so the session relaunches with it. Invalidated
        // would be the verdict's fallback note here and no handler case.
        "remote-control": .app(.remoteControl, "Relaunch reachable from claude.ai, shows where"),
        // SPIKE.md row 73 (invalidated: headless replies "/web-setup isn't available in this environment."), so the row is the
        // verdict's fallback URL and builds no handler. A validated verdict would be an argv runner, a control call or this
        // same link, by whether the verdict records `command`, `request` or only `url`.
        "web-setup": .link("https://claude.ai/code/onboarding?magic=github-app-setup", "Connect GitHub for cloud sessions"),
        // SPIKE.md row 75 (invalidated, same reply), so the row is the verdict's fallback note and builds no handler or result card.
        "autofix-pr": .note("/autofix-pr has no Helm form: Claude Code answers it as unavailable outside its own terminal, so Helm cannot start a PR fix session", "Cloud session fixes a PR"),
        // SPIKE.md row 74 (invalidated, same reply), so the row is the verdict's fallback URL and builds no sheet or `Native` case.
        "remote-env": .link("https://claude.ai/code/onboarding?magic=env-setup", "Choose the default cloud environment"),
        // SPIKE.md row 76 (invalidated, same reply), so the row is the verdict's fallback note and builds no sheet or `Native` case.
        "artifacts": .note("/artifacts has no Helm form: Claude Code answers it as unavailable outside its own terminal, so Helm cannot list artifacts", "List, attach and open artifacts"),
        // SPIKE.md row 78 (validated: `get_chrome_browsers` is accepted and answers; `--chrome` is in `claude --help`), so the sheet
        // lists browsers and relaunches with `--chrome`. Invalidated would be the verdict's fallback note here and no `chrome` case;
        // an invalidated flag alone would keep the list and drop Connect. `/chrome` is the Native case itself; its row feeds /help.
        "chrome": .sheet(.chrome, "Claude in Chrome: browsers and connect"),
        // SPIKE.md row 79 (validated: `--ide` is in `claude --help`; the status source, lock files under `~/.claude/ide`, is unconfirmed),
        // so the sheet lists those and relaunches with `--ide`. Invalidated would be the verdict's fallback note here and no `ide` case.
        // `/ide` is the Native case itself; its row feeds /help.
        "ide": .sheet(.ide, "IDE connections and connect"),
        "voice": .app(.voice, "Start macOS dictation in the prompt box"),
        // SPIKE.md row 42 (validated): the hit status is `rejected`, so the card form stands.
        "rate-limit-options": .app(.rateLimitOptions, "Show the ways to keep working after a rate limit"),
    ]

    /// Interactive-only built-ins with no headless form (D-06), on top of init's `terminal_slash_commands`.
    static let noteOnly: Set<String> = [
        "output-style-new",
        // Probed headless: write a file to the Desktop, open a browser, or call the account API.
        "heapdump", "usage-credits", "extra-usage", "design-consent", "design-revoke",
    ]

    /// What Send or a pick does with `text`: open a sheet, show a note, rewrite it, or send it as is (D-05).
    static func action(for text: String, terminalCommands: [String] = [], slashCommands: [String] = []) -> Action {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"),
              let name = trimmed.dropFirst().split(whereSeparator: \.isWhitespace).first?.lowercased() else { return .send }
        if let native = Native(rawValue: name) { return .native(native) }
        if let route = routes[name] {
            switch route.form {
            case .sheet(let native): return .native(native)
            case .note(let note): return .note(note)
            case .link(let url): return .open(url)
            case .app(let app):
                return .app(AppAction.Request(name: app, arguments: trimmed.dropFirst(name.count + 1).trimmingCharacters(in: .whitespacesAndNewlines)))
            case .gated: return slashCommands.contains(name) ? .send : .note("/\(name) is off in this session")
            case .rewrite(let target):
                let arguments = trimmed.dropFirst(name.count + 1).trimmingCharacters(in: .whitespacesAndNewlines)
                return .rewrite(arguments.isEmpty ? "/\(target)" : "/\(target) \(arguments)")
            }
        }
        if noteOnly.contains(name) || terminalCommands.contains(name) { return .note("/\(name) is not available in headless sessions") }
        return .send
    }

    /// The highlighted row after moving by `delta`, kept inside the list. 0 for an empty list.
    static func move(_ index: Int, by delta: Int, count: Int) -> Int {
        count == 0 ? 0 : min(max(index + delta, 0), count - 1)
    }

    /// The entry at `index`, clamped, or nil for an empty list.
    static func highlighted(_ entries: [String], index: Int) -> String? {
        entries.isEmpty ? nil : entries[move(index, by: 0, count: entries.count)]
    }
}
