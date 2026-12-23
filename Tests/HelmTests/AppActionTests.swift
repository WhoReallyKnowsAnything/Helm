import Foundation
import Testing
@testable import Helm

@MainActor
struct AppActionTests {
    private func withInbox(_ body: (PromptBoxModel, () -> Int) async throws -> Void) async throws {
        let inbox = NSTemporaryDirectory() + "inbox-" + UUID().uuidString + ".jsonl"
        FileManager.default.createFile(atPath: inbox, contents: Data())
        defer { try? FileManager.default.removeItem(atPath: inbox) }
        let size = { (try? FileManager.default.attributesOfItem(atPath: inbox)[.size] as? Int) ?? -1 }
        try await body(ConversationHost.makeModel(inboxPath: inbox), size)
    }

    @Test func stopPublishesTheActionLeavesTheInboxAloneAndClearsTheDraft() async throws {
        try await withInbox { model, size in
            model.draft = "/stop"
            await model.send("/stop")
            #expect(model.appAction == AppAction.Request(name: .stop, arguments: ""))
            #expect(size() == 0 && !model.sent && model.draft == "")
        }
    }

    @Test func exitAndQuitRouteToCloseWhichCallsTheClosureOnceOrSaysWhereToClose() {
        for name in ["exit", "quit"] {
            guard case .app(let request) = SlashMenu.action(for: "/\(name)") else { Issue.record("\(name)"); continue }
            #expect(request.name == .close)
            var calls = 0
            #expect(AppAction.run(request, seams: AppAction.Seams(close: { calls += 1 })) == nil)
            #expect(calls == 1)
            #expect(AppAction.run(request, seams: AppAction.Seams()) == "Close the project from the sidebar")
            #expect(calls == 1)
        }
    }

    @Test func copyTakesTheNthLatestFinishedReplyAndRefusesTheRest() {
        let items: [ConversationItem] = [
            .assistant(id: "1", text: "a1", inProgress: false), .user(id: "2", text: "q"),
            .assistant(id: "3", text: "a2", inProgress: false), .assistant(id: "4", text: "a3", inProgress: false),
            .assistant(id: "5", text: "typing", inProgress: true),
        ]
        var copied: [String] = []
        func run(_ arguments: String) -> String? {
            AppAction.run(AppAction.Request(name: .copy, arguments: arguments),
                          seams: AppAction.Seams(items: { items }, copy: { copied.append($0) }))
        }
        #expect(run("") == "Copied reply 1" && copied == ["a3"])
        #expect(run("2") == "Copied reply 2" && copied == ["a3", "a2"])
        for bad in ["4", "x", "0", "-1"] { #expect(run(bad) == "No reply number \(bad) to copy", "\(bad)") }
        #expect(copied.count == 2)
        #expect(SlashMenu.action(for: "/copy 2") == .app(AppAction.Request(name: .copy, arguments: "2")))
    }

    @Test func desktopAndAppOpenTheVerdictUrlOnlyOnceTheSessionHasAnId() throws {
        let verdict = try SpikeVerdicts.verdict("desktop")
        #expect(verdict.validated)
        for name in ["desktop", "app"] {
            guard case .app(let request) = SlashMenu.action(for: "/\(name)") else { Issue.record("\(name)"); continue }
            var opened: [URL] = []
            let message = AppAction.run(request, seams: AppAction.Seams(sessionId: { "s-1" }, open: { opened.append($0) }))
            #expect(opened.map(\.absoluteString) == [verdict.url])
            #expect(message?.hasPrefix("Opened") == true)
            opened = []
            #expect(AppAction.run(request, seams: AppAction.Seams(open: { opened.append($0) })) == "Send a first message, then run /desktop")
            #expect(opened.isEmpty)
        }
    }

    @Test func focusCallsTheToggleOnceKeepsTheInboxAndShowsItsAnswer() async throws {
        try await withInbox { model, size in
            await model.send("/focus", terminalCommands: ["focus", "color"])
            let request = try #require(model.appAction)
            #expect(request == AppAction.Request(name: .focus, arguments: ""))
            #expect(size() == 0 && !model.sent)
            var calls = 0
            var answer = true
            let seams = AppAction.Seams(toggleFocus: { calls += 1; return answer })
            #expect(AppAction.run(request, seams: seams) == "Focus on, run /focus again to restore")
            answer = false
            #expect(AppAction.run(request, seams: seams) == "Focus off")
            #expect(calls == 2)
            #expect(AppAction.run(request, seams: AppAction.Seams()) == "Focus is not available here")
        }
    }

    @Test func colorStoresAValidNameAndListsTheNamesOtherwise() async throws {
        try await withInbox { model, size in
            await model.send("/color blue", terminalCommands: ["focus", "color"])
            let request = try #require(model.appAction)
            #expect(request == AppAction.Request(name: .color, arguments: "blue"))
            var stored: [AccentChoice?] = []
            let seams = AppAction.Seams(setTint: { stored.append($0) })
            #expect(AppAction.run(request, seams: seams) == "Accent set to blue")
            #expect(AppAction.run(AppAction.Request(name: .color, arguments: "default"), seams: seams) == "Accent cleared")
            #expect(stored == [.blue, nil])
            for bad in ["", "puce", "12"] {
                let message = try #require(AppAction.run(AppAction.Request(name: .color, arguments: bad), seams: seams))
                #expect(message.contains("lime") && message.contains("default"), "\(bad)")
            }
            #expect(stored.count == 2 && size() == 0)
        }
    }

    @Test func voiceStartsDictationOnceAndSaysHowToTurnItOnWhenItFails() async throws {
        try await withInbox { model, size in
            await model.send("/voice", slashCommands: ["voice"])
            let request = try #require(model.appAction)
            #expect(request == AppAction.Request(name: .voice, arguments: ""))
            #expect(size() == 0 && !model.sent)
            var calls = 0
            #expect(AppAction.run(request, seams: AppAction.Seams(startDictation: { calls += 1; return true })) == nil)
            #expect(calls == 1)
            let message = try #require(AppAction.run(request, seams: AppAction.Seams(startDictation: { false })))
            #expect(message.contains("System Settings"))
        }
    }

    @Test func rateLimitOptionsShowsTheCardOrSaysNoLimitWasHit() async throws {
        try await withInbox { model, size in
            await model.send("/rate-limit-options")
            let request = try #require(model.appAction)
            #expect(request == AppAction.Request(name: .rateLimitOptions, arguments: ""))
            #expect(size() == 0 && !model.sent)
            #expect(AppAction.run(request, seams: AppAction.Seams())?.contains("No rate limit") == true)
            var shown = 0
            #expect(AppAction.run(request, seams: AppAction.Seams(showRateLimit: { shown += 1; return true })) == nil)
            #expect(shown == 1)
        }
    }

    /// The recorded `reload_plugins` success body of Fixtures/spike-group-b.jsonl, as JSON text.
    private func recordedReloadBody() throws -> String {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-group-b.jsonl")
        let line = try #require(String(contentsOf: file, encoding: .utf8).split(separator: "\n").first { $0.contains("\"reload_plugins\"") })
        let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let inner = try #require(((object["response"] as? [String: Any])?["response"] as? [String: Any])?["response"])
        return String(decoding: try JSONSerialization.data(withJSONObject: inner), as: UTF8.self)
    }

    @Test func reloadPluginsSendsOneRequestAndShowsTheRecordedCounts() async throws {
        #expect(try SpikeVerdicts.verdict("reload-plugins").validated)
        #expect(ControlLineWriter.Subtype(rawValue: "reload_plugins") == .reloadPlugins)
        let body = try recordedReloadBody()
        let plugins = try #require(((try JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any])?["plugins"] as? [Any])
        try await withInbox { model, size in
            await model.send("/reload-plugins", terminalCommands: ["reload-plugins"])
            #expect(model.appAction == AppAction.Request(name: .reloadPlugins, arguments: ""))
            #expect(size() == 0 && !model.sent)
            var sent = 0
            let gate = AppAction.ReloadGate()
            let message = await gate.run { sent += 1; return AppAction.ControlAnswer(body: body, error: nil) }
            #expect(sent == 1)
            let text = try #require(message)
            #expect(text.hasPrefix("Reloaded plugins: "))
            #expect(text.contains("plugins \(plugins.count)") && text.contains("error_count 0") && text.contains("commands "))
            var calls = 0
            #expect(AppAction.run(AppAction.Request(name: .reloadPlugins, arguments: ""), seams: AppAction.Seams(reloadPlugins: { calls += 1 })) == nil)
            #expect(calls == 1)
        }
    }

    @Test func reloadPluginsShowsAnErrorTheNoAnswerLineOrABareSuccess() async {
        let gate = AppAction.ReloadGate()
        #expect(await gate.run { AppAction.ControlAnswer(body: nil, error: "plugin dir unreadable") } == "plugin dir unreadable")
        #expect(await gate.run { nil } == "No answer from the session. Is a turn running?")
        #expect(await gate.run { AppAction.ControlAnswer(body: "{}", error: nil) } == "Reloaded plugins")
    }

    @Test func aSecondReloadWhileTheFirstIsPendingSendsNothing() async {
        let gate = AppAction.ReloadGate()
        var sent = 0
        var release: CheckedContinuation<Void, Never>?
        let first = Task { await gate.run { sent += 1; await withCheckedContinuation { release = $0 }; return nil } }
        while release == nil { await Task.yield() }
        #expect(await gate.run { sent += 1; return nil } == nil)
        #expect(sent == 1)
        release?.resume()
        #expect(await first.value == "No answer from the session. Is a turn running?")
        _ = await gate.run { sent += 1; return nil }
        #expect(sent == 2)
    }

    @Test func ultrareviewCarriesTheTypedTargetAndLeavesTheInboxAlone() async throws {
        #expect(try SpikeVerdicts.verdict("ultrareview").validated)
        try await withInbox { model, size in
            await model.send("/ultrareview 12")
            let request = try #require(model.appAction)
            #expect(request == AppAction.Request(name: .ultrareview, arguments: "12"))
            #expect(size() == 0 && !model.sent)
            var targets: [String] = []
            let message = AppAction.run(request, seams: AppAction.Seams(ultrareview: { targets.append($0); return "started" }))
            #expect(message == "started" && targets == ["12"])
        }
    }

    @Test func restartCallsRelaunchOnceWithTheSessionIdAndLeavesTheInboxAlone() async throws {
        try await withInbox { model, size in
            await model.send("/restart")
            let request = try #require(model.appAction)
            #expect(request == AppAction.Request(name: .restart, arguments: ""))
            #expect(size() == 0 && !model.sent)
            var started = 0
            #expect(AppAction.run(request, seams: AppAction.Seams(restart: { started += 1 })) == nil)
            #expect(started == 1)
            var ids: [String] = []
            #expect(await AppAction.RestartGate().run(sessionId: "s1", relaunch: { ids.append($0) }) == nil)
            #expect(ids == ["s1"] && size() == 0)
        }
    }

    @Test func restartWithoutASessionIdOrRelaunchOrWithAThrowShowsOneLine() async {
        var calls = 0
        #expect(await AppAction.RestartGate().run(sessionId: nil, relaunch: { _ in calls += 1 }) == "Send a first message, then run /restart")
        #expect(calls == 0)
        #expect(await AppAction.RestartGate().run(sessionId: "s1", relaunch: nil) == "Restart is not available for worker sessions.")
        struct Boom: LocalizedError { var errorDescription: String? { "boom" } }
        #expect(await AppAction.RestartGate().run(sessionId: "s1", relaunch: { _ in throw Boom() }) == "boom")
    }

    @Test func aSecondRestartWhileTheFirstIsSuspendedCallsRelaunchOnce() async {
        let gate = AppAction.RestartGate()
        var calls = 0
        var release: CheckedContinuation<Void, Never>?
        let first = Task { await gate.run(sessionId: "s1", relaunch: { _ in calls += 1; await withCheckedContinuation { release = $0 } }) }
        while release == nil { await Task.yield() }
        #expect(await gate.run(sessionId: "s1", relaunch: { _ in calls += 1 }) == nil)
        #expect(calls == 1)
        release?.resume()
        #expect(await first.value == nil)
    }

    @Test func remoteControlRelaunchesOnTheSessionIdWithTheFlagAndCarriesTheVerdictUrl() async throws {
        let verdict = try SpikeVerdicts.verdict("remote-control")
        #expect(verdict.validated)
        // Row 71 records no page of its own, so the note carries the url of row 72.
        let fallbackUrl = try SpikeVerdicts.verdict("teleport").url
        let url = try #require(verdict.url ?? fallbackUrl)
        #expect(AppAction.remoteControlURL.absoluteString == url)
        try await withInbox { model, size in
            await model.send("/remote-control")
            let request = try #require(model.appAction)
            #expect(request == AppAction.Request(name: .remoteControl, arguments: ""))
            #expect(size() == 0 && !model.sent)
            var started = 0
            #expect(AppAction.run(request, seams: AppAction.Seams(remoteControl: { started += 1 })) == nil)
            #expect(started == 1)
        }
        var calls: [(String?, [String], RelaunchNote?)] = []
        #expect(await AppAction.RemoteControlGate().run(sessionId: "s1", relaunch: { calls.append(($0, $1, $2)) }) == nil)
        #expect(calls.count == 1 && calls[0].0 == "s1" && calls[0].1 == ["--remote-control"])
        #expect(calls[0].2?.link?.absoluteString == url && calls[0].2?.message.contains(url) == true)
    }

    @Test func remoteControlWithoutASessionIdOrOnAWorkerRelaunchesNothing() async {
        var calls = 0
        for id in [nil, ""] as [String?] {
            #expect(await AppAction.RemoteControlGate().run(sessionId: id, relaunch: { _, _, _ in calls += 1 }) == "Send first message, then run /remote-control")
        }
        #expect(await AppAction.RemoteControlGate().run(sessionId: "s1", relaunch: nil) == "Remote control is not available for worker sessions.")
        #expect(calls == 0)
    }

    @Test func aFailingRemoteControlRelaunchShowsItsErrorAndAHeldOneBlocksASecond() async {
        struct Boom: LocalizedError { var errorDescription: String? { "boom" } }
        #expect(await AppAction.RemoteControlGate().run(sessionId: "s1", relaunch: { _, _, _ in throw Boom() }) == "boom")
        let gate = AppAction.RemoteControlGate()
        var calls = 0
        var release: CheckedContinuation<Void, Never>?
        let first = Task { await gate.run(sessionId: "s1", relaunch: { _, _, _ in calls += 1; await withCheckedContinuation { release = $0 } }) }
        while release == nil { await Task.yield() }
        #expect(await gate.run(sessionId: "s1", relaunch: { _, _, _ in calls += 1 }) == nil)
        #expect(calls == 1)
        release?.resume()
        #expect(await first.value == nil)
    }

    @Test func branchAndForkCarryThePromptAndLeaveTheInboxAlone() async throws {
        try await withInbox { model, size in
            await model.send("/branch")
            #expect(model.appAction == AppAction.Request(name: .branch, arguments: ""))
            await model.send("/fork write the tests")
            let request = try #require(model.appAction)
            #expect(request == AppAction.Request(name: .fork, arguments: "write the tests"))
            #expect(size() == 0 && !model.sent)
            var started: [[String]] = []
            #expect(AppAction.run(request, seams: AppAction.Seams(fork: { started.append([$0, $1]) })) == nil)
            #expect(started == [["fork", "write the tests"]])
        }
    }

    @Test func theForkGateCallsTheClosureWithTheSessionIdAndAGeneratedId() async {
        var calls: [[String]] = []
        let gate = AppAction.ForkGate()
        #expect(await gate.run(command: "fork", sessionId: "s1", prompt: "go", fork: { calls.append([$0, $1, $2]) }, newId: { "new" }) == nil)
        #expect(calls == [["s1", "new", "go"]])
        #expect(await gate.run(command: "branch", sessionId: "s1", prompt: "", fork: { calls.append([$0, $1, $2]) }) == nil)
        #expect(calls.count == 2 && calls[1][0] == "s1" && calls[1][2] == "" && calls[1][1].count == 36)
    }

    @Test func theForkGateWordsEachRefusal() async {
        var calls = 0
        let gate = AppAction.ForkGate()
        #expect(await gate.run(command: "branch", sessionId: nil, prompt: "", fork: { _, _, _ in calls += 1 }) == "Send a first message, then run /branch")
        #expect(await gate.run(command: "fork", sessionId: nil, prompt: "x", fork: { _, _, _ in calls += 1 }) == "Send a first message, then run /fork")
        #expect(await gate.run(command: "branch", sessionId: "s1", prompt: "", fork: nil) == "Branch is not available for worker sessions.")
        struct Boom: LocalizedError { var errorDescription: String? { "boom" } }
        #expect(await gate.run(command: "branch", sessionId: "s1", prompt: "", fork: { _, _, _ in throw Boom() }) == "boom")
        #expect(calls == 0)
    }

    @Test func btwCarriesTheQuestionAndLeavesInboxAndDraftClean() async throws {
        try await withInbox { model, size in
            model.draft = "/btw what monad"
            await model.send("/btw what monad")
            let request = try #require(model.appAction)
            #expect(request == AppAction.Request(name: .btw, arguments: "what monad"))
            #expect(size() == 0 && !model.sent && model.draft == "")
            var asked: [String] = []
            #expect(AppAction.run(request, seams: AppAction.Seams(btw: { asked.append($0); return nil })) == nil)
            #expect(asked == ["what monad"])
            let store = BtwStore()
            #expect(store.start(question: "", parent: "p", folder: "/f", runner: { _, _, _ in (0, "", "") }) == "Type a question after /btw")
        }
    }

    /// Runs `/plan` the way `Live` does: the mode request goes to the inbox, `answer` stands in for the session, the description goes through the box.
    private func runPlan(_ text: String, answer: AppAction.ControlAnswer?, inbox: String, model: PromptBoxModel) async throws -> String? {
        let request: AppAction.Request
        guard case .app(let routed) = SlashMenu.action(for: text) else { Issue.record("not an app action"); return nil }
        request = routed
        var planArguments: String?
        _ = AppAction.run(request, seams: AppAction.Seams(plan: { planArguments = $0 }))
        let description = try #require(planArguments)
        return await AppAction.PlanGate().run(description: description, send: {
            _ = ControlLineWriter.appendRequest(.setPermissionMode, fields: ["mode": "plan"], inbox: inbox)
            return answer
        }, deliver: { text in
            await model.send(text)
            return model.sent ? nil : (model.message ?? "not sent")
        })
    }

    private func inboxLines(_ inbox: String) throws -> [[String: Any]] {
        try String(contentsOfFile: inbox, encoding: .utf8).split(separator: "\n").map {
            try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }

    @Test func planSwitchesModeFirstThenSendsTheDescriptionOnlyOnSuccess() async throws {
        #expect(try SpikeVerdicts.verdict("plan").validated)
        let inbox = NSTemporaryDirectory() + "inbox-" + UUID().uuidString + ".jsonl"
        FileManager.default.createFile(atPath: inbox, contents: Data())
        defer { try? FileManager.default.removeItem(atPath: inbox) }
        let model = ConversationHost.makeModel(inboxPath: inbox)
        #expect(SlashMenu.action(for: "/plan add a test") == .app(AppAction.Request(name: .plan, arguments: "add a test")))

        // Bare /plan: one control line, no text line.
        #expect(try await runPlan("/plan", answer: .init(body: "{}", error: nil), inbox: inbox, model: model) == "Plan mode on")
        var lines = try inboxLines(inbox)
        #expect(lines.count == 1)
        let request = try #require(lines[0]["request"] as? [String: Any])
        #expect(request["subtype"] as? String == "set_permission_mode" && request["mode"] as? String == "plan")

        // Success with a description: the description is the second line.
        #expect(try await runPlan("/plan add a test", answer: .init(body: "{}", error: nil), inbox: inbox, model: model) == "Plan mode on")
        lines = try inboxLines(inbox)
        #expect(lines.count == 3)
        #expect(String(describing: lines[2]).contains("add a test"))
    }

    @Test func planWithAnErrorOrNoAnswerSendsNoDescription() async throws {
        let inbox = NSTemporaryDirectory() + "inbox-" + UUID().uuidString + ".jsonl"
        FileManager.default.createFile(atPath: inbox, contents: Data())
        defer { try? FileManager.default.removeItem(atPath: inbox) }
        let model = ConversationHost.makeModel(inboxPath: inbox)
        #expect(try await runPlan("/plan add a test", answer: .init(body: nil, error: "mode refused"), inbox: inbox, model: model) == "mode refused")
        #expect(try inboxLines(inbox).count == 1)
        #expect(try await runPlan("/plan add a test", answer: nil, inbox: inbox, model: model) == AppAction.noAnswerMessage)
        #expect(try inboxLines(inbox).count == 2)
    }

    @Test func backgroundRunsTheVerdictArgvWithTheSessionIdInTheSessionFolder() async throws {
        #expect(try SpikeVerdicts.verdict("background").validated)
        let recorded = try VerdictFile.command("background")
        #expect(Array(recorded.prefix(2)) == ["claude", "--bg"])
        for name in ["background", "bg"] {
            #expect(SlashMenu.action(for: "/\(name)") == .app(AppAction.Request(name: .background, arguments: "")))
        }
        var started = 0
        #expect(AppAction.run(AppAction.Request(name: .background, arguments: ""), seams: AppAction.Seams(background: { started += 1 })) == nil)
        #expect(started == 1)

        let fake = FakeCLI()
        fake.result = (0, "started\nbackground id abc123\n", "")
        let gate = AppAction.BackgroundGate()
        let message = await gate.run(sessionId: "sess-1", folder: "/tmp/work", runner: fake.runner)
        #expect(message == "Handed to a background agent: background id abc123")
        #expect(fake.calls.first?.folder == "/tmp/work")
    }

    @Test func backgroundPassesTheCodeModeSetting() async {
        let fake = FakeCLI()
        _ = await AppAction.BackgroundGate().run(sessionId: "sess-1", folder: "/tmp/work", runner: fake.runner)
        #expect(fake.argumentLists == [["--bg", "--resume", "sess-1", "--settings", #"{"env":{"CLAUDE_CODE_EXPERIMENTAL_CODE_MODE":"1"}}"#]])
    }

    @Test func aFailedBackgroundHandoffShowsTheLastStderrLine() async {
        let fake = FakeCLI()
        fake.result = (1, "", "warning\nno such session\n")
        #expect(await AppAction.BackgroundGate().run(sessionId: "s", folder: "/f", runner: fake.runner) == "no such session")
        fake.result = (2, "", "")
        #expect(await AppAction.BackgroundGate().run(sessionId: "s", folder: "/f", runner: fake.runner) == "claude --bg exited with status 2")
        struct Boom: LocalizedError { var errorDescription: String? { "claude is not on the PATH" } }
        fake.error = Boom()
        #expect(await AppAction.BackgroundGate().run(sessionId: "s", folder: "/f", runner: fake.runner) == "claude is not on the PATH")
    }

    @Test func subtaskIsTheRecordedNoteAndTheInboxStaysUnchanged() async throws {
        let verdict = try SpikeVerdicts.verdict("subtask")
        #expect(!verdict.validated)
        try await withInbox { model, size in
            await model.send("/subtask write a test")
            #expect(model.message == verdict.fallback?.text)
            #expect(size() == 0 && model.appAction == nil && !model.sent)
        }
    }

    @Test func backgroundWithoutASessionIdRunsNothing() async {
        let fake = FakeCLI()
        for id in [nil, ""] as [String?] {
            #expect(await AppAction.BackgroundGate().run(sessionId: id, folder: "/f", runner: fake.runner) == "Send first message, then run /background")
        }
        #expect(fake.calls.isEmpty)
    }

    @Test func theHandlerCallsInterruptOnce() {
        var calls = 0
        let message = AppAction.run(AppAction.Request(name: .stop, arguments: ""), seams: AppAction.Seams(interrupt: { calls += 1 }))
        #expect(calls == 1)
        #expect(message == "Stop sent")
    }
}
