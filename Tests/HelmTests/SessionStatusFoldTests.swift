import Foundation
import Testing
@testable import Helm

struct SessionStatusFoldTests {
    private func fold(_ fixture: String) throws -> SessionStatusFold {
        var fold = SessionStatusFold()
        fold.feed(try ConversationFixtures.lines(fixture))
        return fold
    }

    private func result(_ session: String, tokens: Int, stamp: String = "2026-12-24T10:00:00.000Z") -> String {
        #"{"type":"result","session_id":"\#(session)","written_at":"\#(stamp)","usage":{"input_tokens":0,"cache_read_input_tokens":\#(tokens),"cache_creation_input_tokens":0}}"#
    }

    @Test func aResultThatUsedTheCacheSetsTheLastTurn() {
        var fold = SessionStatusFold()
        fold.feed(result("s1", tokens: 5))
        let turn = SessionStatusFold.Turn(session: "s1", ended: Date(timeIntervalSince1970: 1_798_106_400), model: nil)
        #expect(fold.lastTurn == turn)
        // A local command (0 tokens), a seeded result (no usage, no time) and a line with no session change nothing.
        fold.feed(result("s1", tokens: 0, stamp: "2026-12-24T11:00:00.000Z"))
        fold.feed(#"{"type":"result","session_id":"s1"}"#)
        fold.feed(#"{"type":"system","subtype":"x"}"#)
        fold.feed(result("s1", tokens: 5, stamp: "not a date"))
        #expect(fold.lastTurn == turn)
    }

    @Test func anotherSessionIdClearsTheLastTurn() {
        var fold = SessionStatusFold()
        fold.feed(result("s1", tokens: 5))
        fold.feed(#"{"type":"system","subtype":"init","session_id":"s2"}"#)
        #expect(fold.lastTurn == nil)
    }

    @Test func anEmptyFoldHasNoTurnState() {
        #expect(SessionStatusFold().turnInProgress == nil)
    }

    @Test func aTurnWithoutAResultIsInProgress() throws {
        #expect(try fold("turn-mid").turnInProgress == true)
    }

    @Test func aResultEndsTheTurn() throws {
        #expect(try fold("turn-done").turnInProgress == false)
    }

    @Test func anInterruptedTurnIsNotInProgress() throws {
        #expect(try fold("turn-interrupt").turnInProgress == false)
    }

    // turn-queued: one `result` carries queued_turn_count 1 by edit, because a real run here cannot queue a turn.
    @Test func aQueuedTurnStaysInProgressAtTheResultAndAfterTheNextTurnsEvents() throws {
        var fold = SessionStatusFold()
        let lines = try ConversationFixtures.lines("turn-queued")
        let resultIndex = try #require(lines.firstIndex { $0.contains("\"type\":\"result\"") })
        fold.feed(Array(lines[...resultIndex]))
        #expect(fold.turnInProgress == true)
        fold.feed(Array(lines[(resultIndex + 1)...]))
        #expect(fold.turnInProgress == true)
    }

    // A Workflow runs after the turn's `result` and keeps writing system events: the session is busy, not waiting.
    @Test func aBackgroundTaskAfterTheResultKeepsTheSessionFromWaitingForTheUser() throws {
        var fold = try self.fold("turn-done")
        #expect(fold.waitsForUser)
        fold.feed(#"{"type":"system","subtype":"background_tasks_changed","tasks":[{"task_id":"w1","task_type":"local_workflow"}]}"#)
        #expect(!fold.waitsForUser)
        fold.feed(#"{"type":"system","subtype":"background_tasks_changed","tasks":[]}"#)
        #expect(fold.waitsForUser)
    }

    @Test func controlTrafficAfterATurnDoesNotStartOne() throws {
        #expect(try fold("turn-control-only").turnInProgress == false)
    }

    @Test func aLocalCommandReplyWhileIdleDoesNotStartATurn() throws {
        // set-model: result, then the "Set model to" reply, its control_response, and a second pair.
        #expect(try fold("set-model").turnInProgress == false)
    }

    @Test func aMalformedLineChangesNothing() throws {
        var fold = try self.fold("turn-mid")
        fold.feed("{not json")
        fold.feed("{\"type\":")
        #expect(fold.turnInProgress == true)
        var done = try self.fold("turn-done")
        done.feed("garbage")
        #expect(done.turnInProgress == false)
    }

    @Test func contextPercentUsesTheLastIterationNotTheTopLevelUsage() throws {
        // (2 + 442 + 49870 + 58591) / 1,000,000; the top-level usage would give 22.
        #expect(try fold("status-turn").contextPercent == 11)
    }

    @Test func contextPercentIsNilBeforeTheFirstResult() throws {
        #expect(try fold("turn-mid").contextPercent == nil)
    }

    @Test func theModelIsTheSetModelResponseAndStaysAfterATwoKeyResult() throws {
        #expect(try fold("status-model-switch").model == "claude-sonnet-5-5")
    }

    @Test func aModelChangeTakesThatModelsWindowAndClearsThePercent() {
        var f = SessionStatusFold()
        f.feed(#"{"type":"system","subtype":"init","model":"big"}"#)
        f.feed(#"{"type":"result","modelUsage":{"big":{"contextWindow":1000},"small":{"contextWindow":200}},"usage":{"iterations":[{"input_tokens":100}]}}"#)
        #expect(f.contextPercent == 10)
        let delta = #"{"type":"stream_event","event":{"type":"message_delta","usage":{"input_tokens":100}}}"#
        f.feed(#"{"type":"control_response","response":{"response":{"model":"small"}}}"#)
        #expect(f.contextPercent == nil)
        f.feed(delta)
        #expect(f.contextPercent == 50)
        f.feed(#"{"type":"control_response","response":{"response":{"model":"unseen"}}}"#)
        f.feed(delta)
        #expect(f.contextPercent == nil)
    }

    @Test func theEffortComesFromTheResultText() throws {
        #expect(try fold("status-effort").effort == "high")
    }

    @Test func aBareEffortUserLineWithoutAConfirmingResultGivesNoEffort() {
        var f = SessionStatusFold()
        f.feed(#"{"type":"user","message":{"role":"user","content":"/effort high"}}"#)
        #expect(f.effort == nil)
        f.feed(#"{"type":"user","message":{"role":"user","content":"/effort bogus"}}"#)
        f.feed(#"{"type":"result","result":"Invalid effort level"}"#)
        #expect(f.effort == nil)
    }

    @Test func bothLimitWindowsComeFromTheRateLimitEvent() throws {
        let f = try fold("status-limits")
        #expect(f.fiveHour?.utilization != nil)
        #expect(f.sevenDay?.resetsAt != nil)
    }

    @Test func aWindowMissingFromTheNewestEventKeepsTheEarlierValue() {
        var f = SessionStatusFold()
        f.feed(#"{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.2,"resetsAt":10},"seven_day":{"utilization":0.3,"resetsAt":20}}}}"#)
        f.feed(#"{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.5,"resetsAt":11}}}}"#)
        #expect(f.fiveHour?.utilization == 0.5)
        #expect(f.sevenDay?.utilization == 0.3)
    }

    @Test func anEventWithWindowsButNoFiveHourClearsIt() {
        var f = SessionStatusFold()
        f.feed(#"{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.2,"resetsAt":10}}}}"#)
        f.feed(#"{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"seven_day":{"utilization":0.3,"resetsAt":20}}}}"#)
        #expect(f.fiveHour == nil)
        #expect(f.sevenDay?.utilization == 0.3)
    }

    @Test func aLimitSampleIsTimedByItsOwnWrittenAtElseTheLatestEarlierOne() {
        let event = #"{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"seven_day":{"utilization":0.3,"resetsAt":20}}}"#
        var f = SessionStatusFold()
        f.feed(event + "}")
        #expect(f.sevenDay?.sampled == nil)
        f.feed(#"{"type":"system","subtype":"x","written_at":"2026-12-21T14:00:00.000Z"}"#)
        f.feed(event + "}")
        let earlier = Date(timeIntervalSince1970: 1_797_861_600)
        #expect(f.sevenDay?.sampled == earlier)
        #expect(f.limitSampled == earlier)
        f.feed(event + #","written_at":"2026-12-21T14:00:05.500Z"}"#)
        #expect(f.sevenDay?.sampled == earlier.addingTimeInterval(5.5))
    }
}
