import Foundation
import Testing
@testable import Helm

@MainActor
struct SlashRoutingTests {
    private final class Recorder: WorkspaceOpening {
        var opened: [URL] = []
        func applicationURL(bundleIdentifier: String) -> URL? { nil }
        func plainTextEditorURL() -> URL? { nil }
        func open(_ file: URL) { opened.append(file) }
        func open(_ file: URL, withApplicationAt app: URL) {}
    }

    @Test func linkRowsOpenTheVerdictUrlOrItsFallbackAndSendNothing() async throws {
        let inbox = NSTemporaryDirectory() + "inbox-" + UUID().uuidString + ".jsonl"
        FileManager.default.createFile(atPath: inbox, contents: Data())
        defer { try? FileManager.default.removeItem(atPath: inbox) }
        let recorder = Recorder()
        let model = ConversationHost.makeModel(inboxPath: inbox, workspace: recorder)
        let names = ["privacy-settings", "upgrade", "install-slack-app", "install-github-app", "radio", "passes", "powerup", "remote-env"]
        for name in names {
            let verdict = try SpikeVerdicts.verdict(name)
            let expected = try #require(verdict.validated ? verdict.url : verdict.fallback?.url)
            recorder.opened = []
            await model.send("/\(name)")
            #expect(recorder.opened.map(\.absoluteString) == [expected], "\(name)")
            #expect(model.message?.hasPrefix("Opened") == true && !model.sent)
        }
        // Row 26 is invalidated: its recorded fallback is a note, so nothing opens.
        recorder.opened = []
        await model.send("/stickers")
        #expect(recorder.opened.isEmpty)
        #expect(model.message == (try SpikeVerdicts.verdict("stickers").fallback?.text))
        #expect((try? FileManager.default.attributesOfItem(atPath: inbox)[.size] as? Int) == 0)
    }
    private func withInbox(_ body: (PromptBoxModel, String, () -> Int) async throws -> Void) async throws {
        let inbox = NSTemporaryDirectory() + "inbox-" + UUID().uuidString + ".jsonl"
        FileManager.default.createFile(atPath: inbox, contents: Data())
        defer { try? FileManager.default.removeItem(atPath: inbox) }
        let size = { (try? FileManager.default.attributesOfItem(atPath: inbox)[.size] as? Int) ?? -1 }
        try await body(ConversationHost.makeModel(inboxPath: inbox), inbox, size)
    }

    @Test func theWaveZeroAliasesOpenTheExistingSheets() {
        #expect(SlashMenu.action(for: "/allowed-tools") == .native(.permissions))
        #expect(SlashMenu.action(for: "/continue") == .native(.resume))
    }

    @Test func aliasesRewriteAndKeepTheirArguments() {
        #expect(SlashMenu.action(for: "/cost") == .rewrite("/usage"))
        #expect(SlashMenu.action(for: "/review 12") == .rewrite("/code-review 12"))
        #expect(SlashMenu.action(for: "/REVIEW  a  b ") == .rewrite("/code-review a  b"))
    }

    @Test func aliasesPutTheRewrittenLineInTheInbox() async throws {
        try await withInbox { model, inbox, _ in
            for text in ["/cost", "/stats", "/review 12"] { await model.send(text) }
            let lines = try String(contentsOfFile: inbox, encoding: .utf8).split(separator: "\n")
            #expect(lines.count == 3)
            for (line, text) in zip(lines, ["/usage", "/usage", "/code-review 12"]) { #expect(line.contains(text)) }
            #expect(!lines[2].contains("/review"))
            #expect(model.sent)
        }
    }

    @Test func gatedSkillsSendWhenInitListsThemElseShowTheGateNote() throws {
        let names = ["artifact-capabilities", "artifact-diagramming", "claude-in-chrome", "motion", "slides", "whiteboard", "ship", "steward"]
        for name in names {
            #expect(SlashMenu.action(for: "/\(name) x", slashCommands: [name]) == .send)
            let gate = try #require(try SpikeVerdicts.verdict(name).gate)
            // The verdict says "no gate name in the binary": the note then names no gate.
            let wanted = gate.hasPrefix("no gate name") ? "off in this session" : gate
            guard case .note(let note) = SlashMenu.action(for: "/\(name)", slashCommands: []) else { Issue.record("\(name) sent"); continue }
            #expect(note.contains(wanted))
        }
    }

    @Test func tableNamesBeatInitTerminalCommandsInRoutingAndMenu() {
        let terminal = ["focus", "color"]
        #expect(SlashMenu.action(for: "/focus", terminalCommands: terminal) == .app(AppAction.Request(name: .focus, arguments: "")))
        let entries = SlashMenu.entries(slashCommands: [], terminalCommands: terminal, text: "/")
        #expect(entries.contains("focus") && entries.contains("color"))
        #expect(SlashMenu.action(for: "/color red", terminalCommands: terminal) == .app(AppAction.Request(name: .color, arguments: "red")))
        var intercepted: [String] = []
        #expect(PromptBoxView.pick("color", terminalCommands: terminal, intercept: { intercepted.append($0) }) == "/color ")
        #expect(intercepted.isEmpty)
    }

    @Test func diffIsANativeSheetAndTheVerdictAgrees() throws {
        #expect(try SpikeVerdicts.verdict("diff").validated)
        #expect(SlashMenu.action(for: "/diff") == .native(.diff))
    }

    @Test func rateLimitOptionsFollowsItsVerdict() throws {
        // A validated verdict means the card form; an invalidated one would need the recorded fallback note instead.
        #expect(try SpikeVerdicts.verdict("rate-limit-options").validated)
        #expect(SlashMenu.action(for: "/rate-limit-options") == .app(AppAction.Request(name: .rateLimitOptions, arguments: "")))
    }

    @Test func voiceIsAnAppActionEvenWhenInitListsIt() {
        #expect(SlashMenu.action(for: "/voice", slashCommands: ["voice"]) == .app(AppAction.Request(name: .voice, arguments: "")))
    }

    @Test func doctorAndCheckupOpenTheDoctorSheetEvenWhenInitListsThemAsTerminal() throws {
        #expect(try SpikeVerdicts.verdict("doctor").validated)
        #expect(try VerdictFile.command("doctor") == ["claude"] + DoctorRun.arguments)
        #expect(SlashMenu.action(for: "/doctor", terminalCommands: ["doctor"]) == .native(.doctor))
        #expect(SlashMenu.action(for: "/checkup", terminalCommands: ["doctor"]) == .native(.doctor))
        #expect(SlashMenu.entries(slashCommands: [], terminalCommands: ["doctor"], text: "/doc").contains("doctor"))
    }

    @Test func reloadPluginsBeatsInitsTerminalListAndStaysInTheMenu() throws {
        #expect(try SpikeVerdicts.verdict("reload-plugins").validated)
        #expect(SlashMenu.action(for: "/reload-plugins", terminalCommands: ["reload-plugins"])
            == .app(AppAction.Request(name: .reloadPlugins, arguments: "")))
        #expect(SlashMenu.entries(slashCommands: [], terminalCommands: ["reload-plugins"], text: "/reload").contains("reload-plugins"))
    }

    @Test func skillsOpensItsSheetNotASend() {
        #expect(SlashMenu.action(for: "/skills") == .native(.skills))
        #expect(SlashMenu.action(for: "/skills", slashCommands: ["skills"]) == .native(.skills))
    }

    @Test func ultrareviewIsAnAppActionCarryingItsTarget() {
        #expect(SlashMenu.action(for: "/ultrareview 12") == .app(AppAction.Request(name: .ultrareview, arguments: "12")))
        #expect(SlashMenu.action(for: "/ultrareview") == .app(AppAction.Request(name: .ultrareview, arguments: "")))
        #expect(SlashMenu.routes["ultrareview"]?.takesArguments == true)
    }

    @Test func restartIsAnAppActionNotASend() {
        #expect(SlashMenu.action(for: "/restart", slashCommands: ["restart"]) == .app(AppAction.Request(name: .restart, arguments: "")))
        #expect(SlashMenu.routes["restart"]?.takesArguments == false)
    }

    @Test func branchAndForkAreAppActionsWhileTheForkVerdictStands() throws {
        #expect(try SpikeVerdicts.verdict("branch").validated && SpikeVerdicts.verdict("fork").validated)
        #expect(SlashMenu.action(for: "/branch") == .app(AppAction.Request(name: .branch, arguments: "")))
        #expect(SlashMenu.action(for: "/fork x") == .app(AppAction.Request(name: .fork, arguments: "x")))
        #expect(SlashMenu.routes["fork"]?.takesArguments == true && SlashMenu.routes["branch"]?.takesArguments == false)
    }

    @Test func anInvalidatedForkVerdictMakesEachRowItsFallbackNote() {
        let branch = SlashMenu.forkRow(.branch, "s", validated: false, fallback: "recorded text")
        #expect(branch.form == .note("recorded text"))
        let fork = SlashMenu.forkRow(.fork, "s", validated: false, fallback: nil)
        guard case .note(let text) = fork.form else { Issue.record("not a note"); return }
        #expect(text.contains("fork option"))
    }

    @Test func btwIsAnAppActionAndAPickFillsItsDraft() throws {
        #expect(try SpikeVerdicts.verdict("branch").validated)
        #expect(SlashMenu.action(for: "/btw x") == .app(AppAction.Request(name: .btw, arguments: "x")))
        var taken: [String] = []
        #expect(PromptBoxView.pick("btw", terminalCommands: [], intercept: { taken.append($0) }) == "/btw ")
        #expect(taken.isEmpty)
    }

    @Test func planAgreesWithItsVerdictAndTakesArguments() throws {
        let verdict = try SpikeVerdicts.verdict("plan")
        #expect(verdict.validated)
        #expect(SlashMenu.action(for: "/plan") == .app(AppAction.Request(name: .plan, arguments: "")))
        #expect(SlashMenu.routes["plan"]?.takesArguments == true)
    }

    /// Row 67: the form the verdict file selects, over `verdict`, `command` and `request`.
    @Test func subtaskIsTheFormTheVerdictSelects() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-verdicts.json")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [String: Any]])
        let row = try #require(root["subtask"])
        let action = SlashMenu.action(for: "/subtask write a test")
        switch (row["verdict"] as? String, row["command"] != nil, row["request"] != nil) {
        case ("invalidated", _, _):
            let fallback = try #require((row["fallback"] as? [String: Any])?["text"] as? String)
            #expect(action == .note(fallback))
        case ("validated", true, _), ("validated", _, true):
            Issue.record("a validated /subtask verdict with a command or request needs its handler built (plan 8 task 4)")
        case ("validated", false, false):
            #expect(action == .send)
        default:
            Issue.record("unknown verdict shape for subtask")
        }
        #expect(SlashMenu.routes["subtask"]?.takesArguments == true)
        #expect(SlashMenu.routes["subtask"]?.summary == "Forked subagent")
    }

    @Test func backgroundAndBgAgreeWithTheirVerdict() throws {
        let verdict = try SpikeVerdicts.verdict("background")
        #expect(verdict.validated)
        for name in ["background", "bg"] {
            #expect(SlashMenu.action(for: "/\(name)") == .app(AppAction.Request(name: .background, arguments: "")), "\(name)")
            #expect(SlashMenu.routes[name]?.takesArguments == false)
        }
    }

    @Test func tasksBashesAndWorkflowsAgreeWithTheirVerdicts() throws {
        #expect(try SpikeVerdicts.verdict("tasks").validated)
        for name in ["tasks", "bashes"] { #expect(SlashMenu.action(for: "/\(name)") == .native(.tasks), "\(name)") }
        let workflows = try SpikeVerdicts.verdict("workflows")
        #expect(!workflows.validated)
        #expect(SlashMenu.action(for: "/workflows") == .note(try #require(workflows.fallback?.text)))
        #expect(SlashMenu.Native(rawValue: "workflows") == nil)
    }

    @Test func rewindCheckpointAndUndoAgreeWithTheVerdict() throws {
        #expect(try SpikeVerdicts.verdict("rewind").validated)
        for name in ["rewind", "checkpoint", "undo"] { #expect(SlashMenu.action(for: "/\(name)") == .native(.rewind), "\(name)") }
        #expect(SlashMenu.routes["checkpoint"]?.form == .sheet(.rewind) && SlashMenu.routes["undo"]?.form == .sheet(.rewind))
    }

    @Test func cdAgreesWithItsVerdict() throws {
        let verdict = try SpikeVerdicts.verdict("cd")
        #expect(verdict.validated)
        #expect(SlashMenu.action(for: "/cd") == .native(.cd))
        #expect(SlashMenu.routes["cd"]?.form == .sheet(.cd))
    }

    @Test func bugShareAndFeedbackShareOneSheetWhileTheVerdictStands() throws {
        for name in ["bug", "share", "feedback"] {
            #expect(try SpikeVerdicts.verdict(name).validated, "\(name)")
            #expect(SlashMenu.action(for: "/\(name)") == .native(.feedback), "\(name)")
        }
        #expect(!SlashMenu.noteOnly.contains("bug"))
    }

    @Test func designLoginIsASheetAndTheOtherDesignNamesKeepTheirNote() throws {
        #expect(try SpikeVerdicts.verdict("design-login").validated)
        #expect(SlashMenu.action(for: "/design-login") == .native(.designLogin))
        #expect(SlashMenu.Native(rawValue: "design-login") == .designLogin)
        for name in ["design-consent", "design-revoke"] {
            #expect(SlashMenu.action(for: "/\(name)") == .note("/\(name) is not available in headless sessions"), "\(name)")
        }
    }

    @Test func remoteControlAgreesWithItsVerdict() throws {
        #expect(try SpikeVerdicts.verdict("remote-control").validated)
        #expect(try VerdictFile.command("remote-control") == ["claude", "--remote-control"])
        #expect(SlashMenu.action(for: "/remote-control") == .app(AppAction.Request(name: .remoteControl, arguments: "")))
        #expect(SlashMenu.action(for: "/remote-control", terminalCommands: ["remote-control"], slashCommands: ["remote-control"])
            == .app(AppAction.Request(name: .remoteControl, arguments: "")))
        #expect(SlashMenu.routes["remote-control"]?.takesArguments == false)
    }

    @Test func teleportAndTpOpenTheSameSheetWhileTheVerdictStands() throws {
        for name in ["teleport", "tp"] {
            #expect(try SpikeVerdicts.verdict(name).validated, "\(name)")
            #expect(SlashMenu.action(for: "/\(name)") == .native(.teleport), "\(name)")
            #expect(SlashMenu.action(for: "/\(name)", terminalCommands: [name]) == .native(.teleport), "\(name)")
        }
        #expect(SlashMenu.routes["tp"]?.form == .sheet(.teleport))
    }

    @Test func releaseNotesOpensItsSheetNotTheGenericNote() {
        #expect(SlashMenu.action(for: "/release-notes") == .native(.releaseNotes))
        #expect(!SlashMenu.noteOnly.contains("release-notes"))
    }

    @Test func pluginOpensItsSheet() {
        #expect(SlashMenu.action(for: "/plugin") == .native(.plugin))
        #expect(SlashMenu.routes["plugin"]?.summary == "Plugin menu")
    }

    @Test func hooksOpensItsSheet() {
        #expect(SlashMenu.action(for: "/hooks") == .native(.hooks))
    }

    @Test func memoryOpensItsSheet() {
        #expect(SlashMenu.action(for: "/memory") == .native(.memory))
    }

    @Test func sandboxOpensItsSheet() {
        #expect(SlashMenu.action(for: "/sandbox") == .native(.sandbox))
    }

    @Test func statuslineOpensItsSheet() {
        #expect(SlashMenu.action(for: "/statusline") == .native(.statusline))
    }

    @Test func keybindingsOpensItsSheet() {
        #expect(SlashMenu.action(for: "/keybindings") == .native(.keybindings))
    }

    @Test func addDirOpensItsSheet() {
        #expect(SlashMenu.action(for: "/add-dir") == .native(.addDir))
    }

    @Test func setupBedrockOpensItsSheet() {
        #expect(SlashMenu.action(for: "/setup-bedrock") == .native(.setupBedrock))
    }

    @Test func setupVertexOpensItsSheet() {
        #expect(SlashMenu.action(for: "/setup-vertex") == .native(.setupVertex))
    }

    @Test func themeIsADarkOnlyNoteAndWritesNothing() async throws {
        guard case .note(let note) = SlashMenu.action(for: "/theme") else { Issue.record("not a note"); return }
        #expect(note.contains("dark only") && note != "/theme is not available in headless sessions")
        try await withInbox { model, _, size in
            await model.send("/theme")
            #expect(size() == 0 && !model.sent && model.message == note)
        }
    }

    /// What an invalidated row must do: open its fallback URL or show its fallback note. Fails for a validated verdict, whose
    /// handler this plan never built (a changed verdict file breaks this test, not the user).
    private func fallbackAction(_ name: String) throws -> SlashMenu.Action {
        let verdict = try SpikeVerdicts.verdict(name)
        let fallback = try #require(verdict.fallback, "\(name) has no fallback")
        #expect(!verdict.validated, "\(name) is validated now: its form needs building")
        switch fallback.kind {
        case "openURL": return .open(try #require(fallback.url.flatMap(URL.init(string:))))
        default: return .note(try #require(fallback.text))
        }
    }

    @Test func webSetupAgreesWithItsVerdict() async throws {
        #expect(SlashMenu.action(for: "/web-setup") == (try fallbackAction("web-setup")))
        #expect(SlashMenu.routes["web-setup"]?.takesArguments == false)
        #expect(SlashMenu.action(for: "/web-setup", terminalCommands: ["web-setup"]) == (try fallbackAction("web-setup")))
        let inbox = NSTemporaryDirectory() + "inbox-" + UUID().uuidString + ".jsonl"
        FileManager.default.createFile(atPath: inbox, contents: Data())
        defer { try? FileManager.default.removeItem(atPath: inbox) }
        let recorder = Recorder()
        let model = ConversationHost.makeModel(inboxPath: inbox, workspace: recorder)
        await model.send("/web-setup")
        #expect(recorder.opened.map(\.absoluteString) == [try SpikeVerdicts.verdict("web-setup").fallback?.url])
        #expect(model.message == "Opened claude.ai in your browser" && !model.sent)
        #expect((try? FileManager.default.attributesOfItem(atPath: inbox)[.size] as? Int) == 0)
    }

    @Test func remoteEnvOpensItsFallbackPageAndBuildsNoSheet() throws {
        #expect(SlashMenu.action(for: "/remote-env") == (try fallbackAction("remote-env")))
        #expect(SlashMenu.Native(rawValue: "remote-env") == nil && SlashMenu.routes["remote-env"]?.takesArguments == false)
    }

    @Test func artifactsShowsItsFallbackNoteAndBuildsNoSheet() throws {
        #expect(SlashMenu.action(for: "/artifacts") == (try fallbackAction("artifacts")))
        #expect(SlashMenu.Native(rawValue: "artifacts") == nil && SlashMenu.routes["artifacts"]?.takesArguments == false)
    }

    @Test func chromeOpensItsSheetWhileTheVerdictStands() throws {
        #expect(try SpikeVerdicts.verdict("chrome").validated)
        #expect(SlashMenu.action(for: "/chrome") == .native(.chrome))
        #expect(SlashMenu.action(for: "/chrome", terminalCommands: ["chrome"]) == .native(.chrome))
        #expect(SlashMenu.Native(rawValue: "chrome") == .chrome && SlashMenu.routes["chrome"]?.form == .sheet(.chrome))
    }

    @Test func ideOpensItsSheetAndIsNoLongerANote() throws {
        #expect(try SpikeVerdicts.verdict("ide").validated)
        #expect(SlashMenu.action(for: "/ide") == .native(.ide))
        #expect(SlashMenu.action(for: "/ide", terminalCommands: ["ide"]) == .native(.ide))
        #expect(!SlashMenu.noteOnly.contains("ide") && SlashMenu.routes["ide"]?.form == .sheet(.ide))
    }

    @Test func autofixPrAgreesWithItsVerdictAndSendsNothing() async throws {
        #expect(SlashMenu.action(for: "/autofix-pr 12") == (try fallbackAction("autofix-pr")))
        let note = try SpikeVerdicts.verdict("autofix-pr").fallback?.text
        try await withInbox { model, _, size in
            await model.send("/autofix-pr 12")
            #expect(size() == 0 && !model.sent && model.appAction == nil)
            #expect(model.message == note)
        }
    }

    @Test func removedAndInfoCommandsShowTheirNoteAndSendNothing() async throws {
        try await withInbox { model, _, size in
            for (text, expected) in [("/vim", "Vim mode"), ("/ultraplan", "/plan"), ("/pr-comments", "PR comments"),
                                     ("/terminal-setup", "Shift+Return"), ("/tui", "Helm is the UI"), ("/scroll-speed", "macOS")] {
                await model.send(text)
                #expect(size() == 0 && !model.sent)
                #expect(model.message?.contains(expected) == true)
            }
        }
    }
}
