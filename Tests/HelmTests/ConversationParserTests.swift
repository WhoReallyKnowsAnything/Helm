import AppKit
import Foundation
import Testing
@testable import Helm

struct ConversationParserTests {
    private func fold(_ fixture: String) throws -> ConversationParser {
        var parser = ConversationParser()
        parser.feed(try ConversationFixtures.lines(fixture))
        return parser
    }

    @Test func aHitRateLimitLeavesANoticeAndALaterAllowedClearsIt() throws {
        let events = try ConversationFixtures.lines("spike-events").filter { $0.contains("rate_limit_event") }
        let hit = try #require(events.first { $0.contains(#""status":"rejected""#) })
        let ok = try #require(events.first { $0.contains(#""status":"allowed""#) })
        var parser = ConversationParser()
        parser.feed(ok)
        #expect(parser.rateLimit == nil)
        parser.feed(hit)
        #expect(parser.rateLimit == RateLimitNotice(status: "rejected", resetsAt: Date(timeIntervalSince1970: 1793997000)))
        parser.feed(ok)
        #expect(parser.rateLimit == nil)
        var plain = ConversationParser()
        plain.feed(hit)
        #expect(plain.items.isEmpty)
    }

    @Test func aSkillInvocationReadsAsSlashNameAndArgsWithNoTagText() throws {
        let items = try fold("command-message").items
        let texts = items.compactMap { item -> String? in
            if case .user(_, let text) = item { return text } else { return nil }
        }
        #expect(texts == ["/cad-notion-pull", "/cad-notion-pull the open tasks"])
        #expect(!texts.contains { $0.contains("<command-") })
    }

    @Test func aCrossSessionMessageReadsAsFromTheSenderWithOnlyItsBody() throws {
        let items = try fold("cross-session").items
        #expect(items.count == 2)
        guard case .status(_, let text) = items[0] else { Issue.record("not a status row"); return }
        #expect(text == "from run-sleep-20-then-say-done: done")
        guard case .user(_, let typed) = items[1] else { Issue.record("not a user row"); return }
        #expect(typed == "Please explain the <cross-session-message> tag")
    }

    @Test func aTagFirstCrossSessionMessageReadsAsFromTheSenderWithOrWithoutATrailingNote() {
        let tagged = "<cross-session-message from=\"uds:/tmp/cc-socks/1.sock\" from-name=\"peer-a\" from-mode=\"prompting\">\nhello\n</cross-session-message>"
        #expect(ConversationParser.crossSession(tagged) == "from peer-a: hello")
        #expect(ConversationParser.crossSession(tagged + "\n\nThis came from another Claude session.") == "from peer-a: hello")
        #expect(ConversationParser.crossSession("Another Claude session sent a message:\n" + tagged) == "from peer-a: hello")
    }

    @Test func aTagFirstSubagentHandBackReadsAsFromTheSubagentWithoutFrameOrIndent() {
        let tagged = "<agent-message from=\"a3c6\">\n[Subagent hand-back] The text below is the final report. The report follows:\n  line one\n    nested\n  line two\n</agent-message>"
        #expect(ConversationParser.crossSession(tagged) == "from subagent a3c6: line one\n  nested\nline two")
        #expect(ConversationParser.crossSession("Another Claude session sent a message:\n" + tagged + "\n\nNote.") == "from subagent a3c6: line one\n  nested\nline two")
    }

    @Test func anAgentMessageTagMidMessageStaysAUserRow() {
        #expect(ConversationParser.crossSession("see <agent-message from=\"x\">b</agent-message>") == nil)
    }

    @Test func aTagMentionedMidMessageIsNotACrossSessionMessage() {
        #expect(ConversationParser.crossSession("see <cross-session-message from=\"x\" from-name=\"p\">b</cross-session-message>") == nil)
    }

    private let notification = "<task-notification>\n<task-id>abc</task-id>\n<status>completed</status>\n<summary>Agent \"Widen card gap\" finished</summary>\n<usage><total_tokens>9000</total_tokens><tool_uses>25</tool_uses><duration_ms>314000</duration_ms></usage>\n</task-notification>"

    @Test func aWholeMessageTaskNotificationReadsAsOneCompactLine() {
        #expect(ConversationParser.taskNotification(notification) == "Agent \"Widen card gap\" finished · 25 tools · 5m 14s")
        #expect(ConversationParser.taskNotification("<task-notification><summary>Done</summary><usage><tool_uses>1</tool_uses><duration_ms>42000</duration_ms></usage></task-notification>") == "Done · 1 tool · 42s")
    }

    @Test func aTaskNotificationWithoutSummaryOrUsageFallsBackSafely() {
        #expect(ConversationParser.taskNotification("<task-notification><summary>Done</summary></task-notification>") == "Done")
        #expect(ConversationParser.taskNotification("<task-notification><status>failed</status></task-notification>") == "failed")
        #expect(ConversationParser.taskNotification("<task-notification>junk</task-notification>") == nil)
        #expect(ConversationParser.taskNotification("<task-notification><summary>Done</summary><usage><tool_uses>x</tool_uses></usage>") == nil)
    }

    @Test func aTaskNotificationMentionedInsideTextStaysAUserRow() {
        #expect(ConversationParser.taskNotification("what is a " + notification + " block?") == nil)
        var parser = ConversationParser()
        parser.feed(#"{"type":"user","isReplay":true,"message":{"content":"explain <task-notification>"}}"#)
        guard case .user(_, let text) = parser.items[0] else { Issue.record("not a user row"); return }
        #expect(text == "explain <task-notification>")
        parser.feed(#"{"type":"user","isReplay":true,"message":{"content":"<task-notification><summary>Done</summary></task-notification>"}}"#)
        guard case .status(_, let line) = parser.items[1] else { Issue.record("not a status row"); return }
        #expect(line == "Done")
    }

    @Test func aReplayedTaskNotificationWithOriginDrawsOneCompactLine() {
        let body = "<task-notification>\\n<task-id>abc</task-id>\\n<status>completed</status>\\n<summary>Agent \\\"Widen card gap\\\" finished</summary>\\n<note>A note.</note>\\n<result>Report delivered as a message.\\n</result>\\n<usage><subagent_tokens>57059</subagent_tokens><tool_uses>25</tool_uses><duration_ms>314404</duration_ms></usage>\\n</task-notification>"
        var parser = ConversationParser()
        parser.feed(#"{"type":"user","message":{"role":"user","content":"\#(body)"},"session_id":"s1","parent_tool_use_id":null,"uuid":"u1","timestamp":"2026-12-04T21:41:25.251Z","isReplay":true,"origin":{"kind":"task-notification","producer":"session-task","runId":"r1"}}"#)
        #expect(parser.items.count == 1)
        guard case .status(_, let line)? = parser.items.first else { Issue.record("not a status row: \(parser.items)"); return }
        #expect(line == "Agent \"Widen card gap\" finished · 25 tools · 5m 14s")
    }

    @Test func theTurnStartIsTheFirstUserLinesTimestampUntilTheResultClearsIt() {
        let user = { (ts: String) in #"{"type":"user","isReplay":true,"timestamp":"\#(ts)","message":{"content":"hi"}}"# }
        var parser = ConversationParser()
        parser.feed(user("2026-11-06T12:00:00.500Z"))
        let first = parser.turnStartedAt
        #expect(first == ISO8601DateFormatter().date(from: "2026-11-06T12:00:00Z")?.addingTimeInterval(0.5))
        parser.feed(user("2026-11-06T12:00:09Z"))
        #expect(parser.turnStartedAt == first)
        parser.feed(#"{"type":"result","result":""}"#)
        #expect(parser.turnStartedAt == nil)
    }

    @Test func userAndAssistantRowsKeepTheirLogTimestampAndAMissingOneGivesNone() throws {
        var parser = ConversationParser()
        parser.feed(#"{"type":"user","isReplay":true,"timestamp":"2026-12-15T09:05:00.250Z","message":{"content":"hi"}}"#)
        parser.feed(#"{"type":"assistant","timestamp":"2026-12-15T09:05:07Z","message":{"id":"m1","content":[{"type":"text","text":"a"}]}}"#)
        // a second log line of the same message: the first line's time stays
        parser.feed(#"{"type":"assistant","timestamp":"2026-12-15T09:05:20Z","message":{"id":"m1","content":[{"type":"text","text":"b"}]}}"#)
        parser.feed(#"{"type":"user","isReplay":true,"message":{"content":"no time"}}"#)
        let first = try #require(ISO8601DateFormatter().date(from: "2026-12-15T09:05:07Z"))
        #expect(parser.sentAt[parser.items[0].id] == ISO8601DateFormatter().date(from: "2026-12-15T09:05:00Z")?.addingTimeInterval(0.25))
        #expect(parser.sentAt[parser.items[1].id] == first)
        #expect(parser.sentAt[parser.items[2].id] == first)
        #expect(parser.sentAt[parser.items[3].id] == nil)
    }

    @Test func theSentTimeShowsClockTimeTodayAndDateAndTimeOnAnotherDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US_POSIX")
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-15T18:00:00Z"))
        let today = try #require(ISO8601DateFormatter().date(from: "2026-12-15T09:05:00Z"))
        let earlier = try #require(ISO8601DateFormatter().date(from: "2026-12-14T23:59:00Z"))
        #expect(TranscriptText.sentLabel(today, now: now, calendar: calendar, locale: locale).text == "09:05")
        #expect(TranscriptText.sentLabel(earlier, now: now, calendar: calendar, locale: locale).text == "14 Dec 23:59")
        #expect(!TranscriptText.sentLabel(today, now: now, calendar: calendar, locale: locale).help.isEmpty)
    }

    @MainActor @Test func aRowShowsItsSendTimeOnlyWhenTheLogGaveOne() {
        let items: [ConversationItem] = [.user(id: "u1", text: "hello"), .assistant(id: "a1", text: "hi there", inProgress: false),
                                         .status(id: "s1", text: "note")]
        let sent = Date()
        let plain = TranscriptText.build(items, accent: Ink.accent, expanded: []).string
        let timed = TranscriptText.build(items, accent: Ink.accent, expanded: [], sentAt: ["u1": sent, "s1": sent]).string
        let stamp = TranscriptText.sentLabel(sent).text
        #expect(!plain.contains(stamp))
        #expect(timed.components(separatedBy: stamp).count == 2) // user row only: a1 has none, the status row ignores it
    }

    @MainActor @Test func theSendTimeIsTheRowsLastLineRightAlignedUnderTheBody() throws {
        let sent = Date()
        let stamp = TranscriptText.sentLabel(sent).text
        let text = TranscriptText.build([.user(id: "u1", text: "hello")], accent: Ink.accent, expanded: [], sentAt: ["u1": sent])
        let lines = text.string.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.first?.contains("you") == true && lines.first?.contains(stamp) == false)
        #expect(lines.first?.contains("hello") == true)
        #expect(lines.last == stamp) // the last paragraph, after the body
        let at = (text.string as NSString).range(of: stamp).location
        let style = try #require(text.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style.alignment == .right)
        #expect(style.paragraphSpacingBefore == Space.xs)
        #expect(style.tailIndent == 0)
        #expect(style.textBlocks.isEmpty) // under the grey box, not inside it
        let body = try #require(text.attribute(.paragraphStyle, at: (text.string as NSString).range(of: "hello").location,
                                               effectiveRange: nil) as? NSParagraphStyle)
        #expect(body.textBlocks.count == 1)
    }

    @Test func aUserLineWithoutATimestampGivesNoStart() {
        var parser = ConversationParser()
        parser.feed(#"{"type":"user","isReplay":true,"message":{"content":"hi"}}"#)
        #expect(parser.turnRunning && parser.turnStartedAt == nil)
    }

    @Test func textTurnGivesAUserThenAnAssistantItemAndTheUnknownLineAddsNothing() throws {
        let items = try fold("text-turn").items
        #expect(items.count == 2)
        guard case .user(_, let said) = items[0], case .assistant(_, let reply, false) = items[1] else {
            Issue.record("unexpected items \(items)")
            return
        }
        #expect(said == "Reply with exactly: hello there")
        #expect(reply == "hello there")
    }

    @Test func turnRunningIsTrueAfterAUserLineAndFalseAfterTheResult() throws {
        let lines = try ConversationFixtures.lines("text-turn")
        var parser = ConversationParser()
        parser.feed(Array(lines[0...1]))
        #expect(parser.turnRunning)
        parser.feed(Array(lines[2...]))
        #expect(!parser.turnRunning)
    }

    @Test func toolCallGivesOneToolItemWithItsResultAttached() throws {
        let items = try fold("tool-call").items
        let tools = items.compactMap { item -> (String, JSONValue, ToolResult?)? in
            if case .tool(_, let name, let input, let result) = item { return (name, input, result) }
            return nil
        }
        #expect(tools.count == 1)
        #expect(tools[0].0 == "mcp__lean-ctx__ctx_read")
        #expect(tools[0].1["path"] == .string("c.txt"))
        #expect(tools[0].2 == ToolResult(text: "alpha\nbeta\ngamma\n", isError: false))
        #expect(items.count == 3, "user, tool call, closing text; thinking is dropped")
    }

    @Test func aResultThatArrivesAfterLaterLinesStillPairs() {
        var parser = ConversationParser()
        parser.feed(#"{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","id":"t1","name":"Read","input":{"a":1}}]}}"#)
        parser.feed(#"{"type":"assistant","message":{"id":"m2","content":[{"type":"text","text":"later"}]}}"#)
        parser.feed(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"done","is_error":true}]}}"#)
        #expect(parser.items.count == 2)
        guard case .tool(_, _, _, let result) = parser.items[0] else {
            Issue.record("no tool item")
            return
        }
        #expect(result == ToolResult(text: "done", isError: true))
    }

    @Test func editToolsGiveThreeToolItemsWithTheirRawInputs() throws {
        let tools = try fold("edit-tools").items.compactMap { item -> (String, JSONValue)? in
            if case .tool(_, let name, let input, _) = item { return (name, input) }
            return nil
        }
        #expect(tools.map(\.0) == ["Edit", "Write", "mcp__lean-ctx__ctx_patch"])
        #expect(tools[0].1["old_string"] == .string("beta") && tools[0].1["new_string"] == .string("BETA"))
        #expect(tools[1].1["content"] == .string("hi"))
        #expect(tools[2].1["old_text"] == .string("beta") && tools[2].1["new_text"] == .string("BETA"))
    }

    @Test func deltasGiveOneInProgressItemThenOneFinalItem() throws {
        let lines = try ConversationFixtures.lines("deltas")
        let finalAt = try #require(lines.firstIndex { $0.contains("\"type\":\"assistant\"") })
        var parser = ConversationParser()
        parser.feed(Array(lines[..<finalAt]))
        let streaming = parser.items.filter { if case .assistant(_, _, true) = $0 { return true } else { return false } }
        #expect(streaming.count == 1)
        guard case .assistant(_, let partial, true) = streaming[0] else { return }
        #expect(partial == "hello there")
        parser.feed(Array(lines[finalAt...]))
        let replies = parser.items.compactMap { item -> String? in
            if case .assistant(_, let text, let live) = item { return live ? nil : text }
            return nil
        }
        #expect(replies == ["hello there"])
        #expect(parser.items.count == 2, "user plus one reply; the result adds no second text")
    }

    @Test func aBuiltinResultBecomesOneTextItem() throws {
        let items = try fold("builtin-result").items
        #expect(items.count == 1)
        guard case .assistant(_, let text, false) = items[0] else {
            Issue.record("no text item")
            return
        }
        #expect(text.hasPrefix("## Context Usage"))
    }

    @Test func textTurnResultAddsNoSecondText() throws {
        let texts = try fold("text-turn").items.filter { if case .assistant = $0 { return true } else { return false } }
        #expect(texts.count == 1)
    }

    @Test func interruptParsesThroughAndTheNextTurnYieldsItems() throws {
        let items = try fold("interrupt").items
        #expect(items.contains { if case .assistant(_, let text, false) = $0 { return text.hasPrefix("after") } else { return false } })
    }

    @Test func aModelChangeReadsAsAStatusLineWithNoTagsAndNoTurn() throws {
        let parser = try fold("set-model")
        let statuses = parser.items.compactMap { item -> String? in
            if case .status(_, let text) = item { return text } else { return nil }
        }
        #expect(statuses == ["Set model to `sonnet (claude-sonnet-5-5)`", "Set model to `haiku (claude-haiku-5-5)`"])
        #expect(parser.items.filter { if case .user = $0 { return true } else { return false } }.count == 1)
        #expect(!parser.turnRunning)
    }

    @Test func aSetModelSuccessAddsAStatusLineAndAFailureAddsNone() throws {
        let silent = try ConversationFixtures.lines("set-model").filter { !$0.contains("local-command-stdout") }
        var parser = ConversationParser()
        parser.feed(silent)
        let statuses = parser.items.compactMap { item -> String? in
            if case .status(_, let text) = item { return text } else { return nil }
        }
        #expect(statuses == ["Set model to sonnet (claude-sonnet-5-5)", "Set model to haiku (claude-haiku-5-5)"])
        var failed = ConversationParser()
        failed.feed(#"{"type":"control_response","response":{"subtype":"error","request_id":"r","error":"no"}}"#)
        failed.feed(#"{"type":"control_response","response":{"subtype":"success","request_id":"i","response":{}}}"#)
        #expect(failed.items.isEmpty)
    }

    /// The `response` objects of `spike-group-a.jsonl`, one re-encoded line each.
    private func spikeResponses() throws -> [String] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-group-a.jsonl")
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { line in
            let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            let response = try #require(object["response"])
            return String(decoding: try JSONSerialization.data(withJSONObject: response), as: UTF8.self)
        }
    }

    @Test func aControlResponseIsReadBackByRequestIdAsBodyOrErrorText() throws {
        var parser = ConversationParser()
        parser.feed(try spikeResponses())
        let export = try #require(parser.controlResponses.first { $0.id == "a-7" })
        #expect(export.error == nil && export.body?["default_filename"]?.string?.hasSuffix(".txt") == true)
        #expect(export.body?["text"]?.string?.contains("ready") == true)
        let failed = try #require(parser.controlResponses.first { $0.id == "a-8" })
        #expect(failed.body == nil && failed.error == "Claude in Chrome is not connected in this session")
        #expect(parser.items.isEmpty)
    }

    @Test func onlyTheNewestTwentyControlResponsesAreKept() {
        var parser = ConversationParser()
        for index in 0..<25 {
            parser.feed(#"{"type":"control_response","response":{"subtype":"success","request_id":"r\#(index)","response":{}}}"#)
        }
        #expect(parser.controlResponses.count == 20 && parser.controlResponses.first?.id == "r5" && parser.controlResponses.last?.id == "r24")
    }

    @Test func aBlockedPromptShowsTheHookReasonOnce() throws {
        var parser = ConversationParser()
        parser.feed(try ConversationFixtures.lines("hook-block"))
        let statuses = parser.items.compactMap { item -> String? in
            if case .status(_, let text) = item { return text } else { return nil }
        }
        #expect(statuses == ["G2: this phase is unplanned. Plan it before you execute it."])
        #expect(parser.items.count == 1)
    }

    @Test func aHookEventThatDidNotBlockAddsNoItem() throws {
        let allowed = try ConversationFixtures.lines("hook-block").filter { !$0.contains("blocked_by_hook") && !$0.contains(#""type":"result""#) }
        var parser = ConversationParser()
        parser.feed(allowed)
        #expect(allowed.count == 2)
        #expect(parser.items.isEmpty)
    }

    private func statusTexts(_ parser: ConversationParser) -> [String] {
        parser.items.compactMap { if case .status(_, let text) = $0 { text } else { nil } }
    }

    @Test func theNotInCodeModeNotificationShowsItsText() {
        let text = "Code Mode is on, but this session isn't using it, so it continues with the ordinary tools. New sessions use Code Mode."
        for reason in ["", #","code_mode_refusal":"resumed_ordinary""#] {
            var parser = ConversationParser()
            parser.feed(#"{"type":"system","subtype":"notification","key":"code-mode-opt-in","text":"\#(text)"\#(reason)}"#)
            #expect(parser.items.count == 1)
            #expect(statusTexts(parser) == [text])
        }
    }

    @Test func theLeftCodeModeLineShowsItsText() {
        let text = "This session was in Code Mode, which is not available now, so it continues with the ordinary tools."
        var parser = ConversationParser()
        parser.feed(#"{"type":"system","subtype":"informational","content":"\#(text)"}"#)
        #expect(parser.items.count == 1)
        #expect(statusTexts(parser) == [text])
    }

    @Test func otherSystemLinesAddNoStatusAndTheReplyStillShows() {
        var parser = ConversationParser()
        parser.feed(#"{"type":"system","subtype":"notification","key":"other","text":"Something else"}"#)
        parser.feed(#"{"type":"system","subtype":"informational","content":"Something else"}"#)
        #expect(parser.items.isEmpty)
        parser.feed(#"{"type":"system","subtype":"notification","key":"code-mode-opt-in","text":"Notice"}"#)
        parser.feed(#"{"type":"result","subtype":"success","result":"The reply"}"#)
        #expect(statusTexts(parser) == ["Notice"])
        #expect(parser.items.contains { if case .assistant(_, "The reply", _) = $0 { true } else { false } })
    }

    @Test func aBlockedPromptFoldsTheSameLineByLine() throws {
        let lines = try ConversationFixtures.lines("hook-block")
        var whole = ConversationParser()
        whole.feed(lines)
        var single = ConversationParser()
        for line in lines { single.feed(line) }
        #expect(single.items == whole.items)
    }

    @Test func anMcpStatusReplyReplacesTheServerListAndASetModelStillAddsItsLine() {
        // Shape of the scratchpad spike's reply (2026-11-07), trimmed to 3 servers.
        let reply = #"{"type":"control_response","response":{"subtype":"success","request_id":"app-1","response":{"mcpServers":[{"name":"lean-ctx","status":"connected","scope":"user","source":"user","transport":"stdio"},{"name":"context7","status":"connected","scope":"user","source":"user","transport":"stdio"},{"name":"github","status":"failed","scope":"user","source":"user","transport":"http"}]}}}"#
        var parser = ConversationParser()
        parser.feed(reply)
        #expect(parser.mcpServers.count == 3)
        #expect(parser.mcpServers.first == McpServer(name: "lean-ctx", status: "connected", source: "user"))
        #expect(parser.items.isEmpty)
        parser.feed(#"{"type":"control_response","response":{"subtype":"success","request_id":"m","response":{"model":"claude-sonnet-5-5"}}}"#)
        #expect(parser.items.count == 1)
        #expect(parser.mcpServers.count == 3)
    }

    @Test func anEffortReplyReadsAsAStatusLine() throws {
        let items = try fold("effort").items
        #expect(items == [.status(id: "l1", text: "Set effort level to high (this session only): Comprehensive implementation with extensive testing and documentation")])
    }

    private func texts(_ parser: ConversationParser) -> [String] {
        parser.items.compactMap {
            switch $0 {
            case .user(_, let text), .assistant(_, let text, _): return text
            default: return nil
            }
        }
    }

    @Test func clearDropsTheEarlierTurnAndExposesTheSecondInit() throws {
        let parser = try fold("clear")
        #expect(parser.items.count == 2, "the second turn's user and reply only")
        #expect(!texts(parser).contains { $0.contains("first") })
        #expect(parser.clearCount == 1)
        #expect(parser.slashCommands.contains("context") && parser.skills.contains("review"))
    }

    @Test func aLiveClearLeavesNoItemFromBeforeIt() throws {
        let parser = try fold("clear-live")
        #expect(parser.clearCount == 1 && !parser.turnRunning)
        let all = texts(parser)
        #expect(all.count == 2 && all[0] == "Reply with the single word second.")
    }

    @Test func aResumeKeepsItsHistory() throws {
        let parser = try fold("resume-live")
        #expect(parser.clearCount == 1, "only the clear inside the recorded prefix")
        let all = texts(parser)
        #expect(all.contains("Reply with the single word second.") && all.contains("Reply with the single word third."))
    }

    @Test func anInitKeepsItsMcpServersTerminalCommandsCwdAndSessionId() throws {
        let parser = try fold("init-mcp")
        #expect(parser.mcpServers.count == 14)
        #expect(parser.mcpServers.first == McpServer(name: "example", status: "connected", source: "user"))
        #expect(parser.mcpServers.last == McpServer(name: "example-14", status: "connected", source: "claudeai"))
        #expect(parser.terminalSlashCommands == ["doctor", "color", "focus", "reload-plugins"])
        #expect(parser.cwd == "/tmp/repo")
        #expect(parser.sessionId == "e2589703-f497-463d-8097-0a525735f401")
        let plain = try fold("text-turn")
        #expect(plain.mcpServers.isEmpty && plain.terminalSlashCommands.isEmpty && plain.cwd.isEmpty)
    }

    @Test func anEmptyFoldExposesNoSlashCommands() {
        let parser = ConversationParser()
        #expect(parser.slashCommands.isEmpty && parser.skills.isEmpty)
    }

    @Test func aMalformedLineAndAControlRequestChangeNothing() {
        var parser = ConversationParser()
        parser.feed("{not json")
        parser.feed("")
        parser.feed(#"{"type":"control_request","request_id":"r","request":{"subtype":"can_use_tool","tool_name":"Edit","input":{}}}"#)
        #expect(parser == ConversationParser())
    }

    // Plan 8 task 5: `tasks` and `userMarks`, fed from Fixtures/spike-group-b.jsonl and clear-live.jsonl.
    private func recordedTaskStart() throws -> String {
        try #require(try ConversationFixtures.lines("spike-group-b").first { $0.contains(#""subtype":"task_started""#) })
    }

    @Test func aTaskStartedLineYieldsOneTaskWithTheFixturesIdAndDescription() throws {
        var parser = ConversationParser()
        parser.feed(try recordedTaskStart())
        #expect(parser.tasks == [SessionTask(id: "bn17o1czc", title: "Sleep for 120 seconds in background", taskType: "local_bash",
                                             status: "running", toolUseId: "toolu_01Nfkxmqw94zWQEeUxAuWywd")])
        // A second start of the same task adds nothing; a bash task is no subagent.
        parser.feed(try recordedTaskStart())
        #expect(parser.tasks.count == 1 && parser.subagents.isEmpty)
    }

    @Test func aLaterTaskUpdatedFlipsTheStatusAndAnUnknownIdChangesNothing() throws {
        var parser = ConversationParser()
        parser.feed(try recordedTaskStart())
        parser.feed(#"{"type":"system","subtype":"task_updated","task_id":"other","patch":{"status":"completed"}}"#)
        #expect(parser.tasks[0].isRunning)
        parser.feed(#"{"type":"system","subtype":"task_updated","task_id":"bn17o1czc","patch":{"status":"completed"}}"#)
        #expect(parser.tasks[0].status == "completed" && !parser.tasks[0].isRunning)
    }

    @Test func aTaskNotificationEndsTheTaskByItsToolUseId() throws {
        var parser = ConversationParser()
        parser.feed(try recordedTaskStart())
        parser.feed(#"{"type":"system","subtype":"task_notification","tool_use_id":"toolu_01Nfkxmqw94zWQEeUxAuWywd"}"#)
        #expect(parser.tasks[0].status == "completed")
    }

    @Test func aLocalAgentTaskStillFillsTheSubagentPanelAndAlsoTasks() {
        var parser = ConversationParser()
        parser.feed(#"{"type":"system","subtype":"task_started","task_id":"t1","tool_use_id":"toolu_a","description":"Look","task_type":"local_agent","subagent_type":"Explore"}"#)
        #expect(parser.subagents.map(\.title) == ["Look"] && parser.subagents[0].type == "Explore" && parser.subagents[0].running)
        #expect(parser.tasks.map(\.id) == ["t1"] && parser.tasks[0].taskType == "local_agent")
        parser.feed(#"{"type":"system","subtype":"task_updated","task_id":"t1","patch":{"status":"completed"}}"#)
        #expect(!parser.subagents[0].running && parser.tasks[0].status == "completed")
    }

    @Test func aUserLineWithAUuidAddsOneMarkAndANewSessionIdEmptiesBothLists() throws {
        let lines = try ConversationFixtures.lines("clear-live")
        let secondSession = try #require(lines.firstIndex { $0.contains("d4f747c4-c41c-42ec-9225-699fa28a244a") })
        var parser = ConversationParser()
        parser.feed(Array(lines[..<secondSession]))
        #expect(parser.userMarks == [UserMark(id: "6cef78e0-f9d9-42ab-b643-f9e28583c637", text: "Reply with the single word first.")])
        parser.feed(try recordedTaskStart().replacingOccurrences(of: "a221b96c-f7fc-4e80-8d93-9b5a9fc181c2", with: "daf8fa47-4c2e-4b4c-a8bc-98771c886f2a"))
        #expect(parser.tasks.count == 1)
        parser.feed(Array(lines[secondSession...]))
        #expect(parser.tasks.isEmpty)
        #expect(parser.userMarks.map(\.id) == ["f035c346-6456-4445-842f-6ad9e56efe2f"])
    }

    @Test func aUserLineWithoutAUuidOrAFromAnotherSessionAddsNoMark() {
        var parser = ConversationParser()
        parser.feed(#"{"type":"user","isReplay":true,"message":{"content":"no id"}}"#)
        parser.feed(#"{"type":"user","isReplay":true,"uuid":"u1","message":{"content":"<cross-session-message from-name=\"x\">hi</cross-session-message>"}}"#)
        #expect(parser.items.count == 2 && parser.userMarks.isEmpty)
    }
}
