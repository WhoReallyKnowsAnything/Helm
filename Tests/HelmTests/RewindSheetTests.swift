import SwiftUI
import Testing
@testable import Helm

@MainActor
struct RewindSheetTests {
    private let marks = [
        UserMark(id: "11111111-1111-1111-1111-111111111111", text: "first\nsecond line"),
        UserMark(id: "22222222-2222-2222-2222-222222222222", text: "middle"),
        UserMark(id: "33333333-3333-3333-3333-333333333333", text: "last"),
    ]
    private let dryBody = #"{"canRewind":true,"filesChanged":["/f/a.txt"],"insertions":1,"deletions":0}"#

    private final class Calls {
        var sent: [(ControlLineWriter.Subtype, [String: Any])] = []
        var relaunched: [[String]] = []
        func dry(_ index: Int) -> Bool? { sent[index].1["dry_run"] as? Bool }
        func uuid(_ index: Int) -> String? { sent[index].1["user_message_id"] as? String }
    }

    private func call(_ calls: Calls, _ answers: [AppAction.ControlAnswer?]) -> AppAction.ControlCall {
        var queue = answers
        return { subtype, fields in
            calls.sent.append((subtype, fields))
            return queue.isEmpty ? nil : queue.removeFirst()
        }
    }

    private func relaunch(_ calls: Calls) -> @MainActor (String, String) async throws -> Void {
        { calls.relaunched.append([$0, $1]) }
    }

    @Test func theRecordedVerdictsAgreeWithTheVerdictFile() throws {
        #expect(try SpikeVerdicts.verdict("rewind").validated == RewindVerdicts.recorded.rewindFiles)
        #expect(try SpikeVerdicts.verdict("--resume-session-at").validated == RewindVerdicts.recorded.resumeSessionAt)
        #expect(RewindVerdicts.recorded.scopes == [.code])
    }

    @Test func theListDrawsNewestFirstWithTheFirstLineOfEachMessage() throws {
        let rows = RewindSheet.rows(marks)
        #expect(rows.map(\.id) == marks.reversed().map(\.id))
        #expect(rows.map(\.title) == ["last", "middle", "first"])
        let sheet = RewindSheet(marks: marks, sessionId: "s", verdicts: .recorded, call: { _, _ in nil }, relaunchAt: nil,
                                failure: .constant(nil), progress: .constant(nil), onDone: { _ in })
        let rep = try RenderSupport.render(sheet, .content(width: SheetWidth.medium))
        #expect(RenderSupport.distinctColours(rep) > 1)
    }

    @Test func anEmptyListDrawsItsNotice() throws {
        let sheet = RewindSheet(marks: [], sessionId: "s", verdicts: .recorded, call: { _, _ in nil }, relaunchAt: nil,
                                failure: .constant(nil), progress: .constant(nil), onDone: { _ in })
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.medium))) > 1)
    }

    @Test func aCodeRewindSendsTheDryRunFirstAndTheRealRequestOnlyOnTheSecondPress() async throws {
        let calls = Calls()
        let model = RewindModel()
        model.picked = marks[1].id
        let send = call(calls, [.init(body: dryBody, error: nil), .init(body: "{}", error: nil)])
        #expect(await model.press(sessionId: "s", call: send, relaunchAt: relaunch(calls)) == nil)
        #expect(calls.sent.count == 1 && calls.sent[0].0 == .rewindFiles && calls.dry(0) == true && calls.uuid(0) == marks[1].id)
        #expect(model.preview?.contains("1 file would change") == true && model.armedForRewind)
        #expect(await model.press(sessionId: "s", call: send, relaunchAt: relaunch(calls)) == "Rewound files to the picked message")
        #expect(calls.sent.count == 2 && calls.dry(1) == false && calls.uuid(1) == marks[1].id)
        #expect(calls.relaunched.isEmpty)
        for entry in calls.sent { #expect(ControlLineWriter.requestLine(entry.0, fields: entry.1) != nil) }
    }

    @Test func changingThePickOrTheScopeDisarmsTheRealRequest() async {
        let calls = Calls()
        let model = RewindModel()
        model.picked = marks[0].id
        let send = call(calls, [.init(body: dryBody, error: nil), .init(body: dryBody, error: nil)])
        _ = await model.press(sessionId: "s", call: send, relaunchAt: nil)
        model.picked = marks[2].id
        #expect(!model.armedForRewind && model.preview == nil)
        _ = await model.press(sessionId: "s", call: send, relaunchAt: nil)
        #expect(calls.sent.count == 2 && calls.dry(1) == true && calls.uuid(1) == marks[2].id)
    }

    @Test func aDryRunErrorOrNothingToRewindFailsAndNeverArms() async {
        let calls = Calls()
        let model = RewindModel()
        model.picked = marks[0].id
        #expect(await model.press(sessionId: "s", call: call(calls, [.init(body: nil, error: "checkpointing is off")]), relaunchAt: nil) == nil)
        #expect(model.failure == "checkpointing is off" && !model.armedForRewind)
        #expect(await model.press(sessionId: "s", call: call(calls, [.init(body: #"{"canRewind":false}"#, error: nil)]), relaunchAt: nil) == nil)
        #expect(model.failure == "Nothing to rewind from this message." && !model.armedForRewind)
        #expect(await model.press(sessionId: "s", call: call(calls, [nil]), relaunchAt: nil) == nil)
        #expect(model.failure == AppAction.noAnswerMessage && calls.sent.allSatisfy { $0.1["dry_run"] as? Bool == true })
    }

    @Test func conversationCallsTheRelaunchWithTheUuidAndSendsNoControlRequest() async {
        let calls = Calls()
        let model = RewindModel()
        model.picked = marks[1].id
        model.scope = .conversation
        #expect(await model.press(sessionId: "sess", call: call(calls, []), relaunchAt: relaunch(calls)) == "Rewound conversation to the picked message")
        #expect(calls.relaunched == [["sess", marks[1].id]] && calls.sent.isEmpty)
        // A worker (no relaunch) refuses with a reason and sends nothing.
        #expect(await model.press(sessionId: "sess", call: call(calls, []), relaunchAt: nil) == nil)
        #expect(model.failure == "Rewinding the conversation is not available for this session." && calls.sent.isEmpty)
    }

    @Test func bothRelaunchesOnlyAfterTheCodeRewindSucceeded() async {
        let calls = Calls()
        let model = RewindModel()
        model.picked = marks[0].id
        model.scope = .both
        let failing = call(calls, [.init(body: dryBody, error: nil), .init(body: nil, error: "write failed")])
        _ = await model.press(sessionId: "s", call: failing, relaunchAt: relaunch(calls))
        #expect(await model.press(sessionId: "s", call: failing, relaunchAt: relaunch(calls)) == nil)
        #expect(model.failure == "write failed" && calls.relaunched.isEmpty)
        // A failed real request leaves the button armed, so the next press is the real request again.
        let ok = call(calls, [.init(body: "{}", error: nil)])
        #expect(await model.press(sessionId: "s", call: ok, relaunchAt: relaunch(calls)) == "Rewound files and conversation")
        #expect(calls.relaunched == [["s", marks[0].id]])
    }

    @Test func aScopeWhoseVerdictIsInvalidatedIsAbsentFromTheChoice() {
        #expect(RewindVerdicts(rewindFiles: true, resumeSessionAt: true).scopes == [.code, .conversation, .both])
        #expect(RewindVerdicts(rewindFiles: true, resumeSessionAt: false).scopes == [.code])
        #expect(RewindVerdicts(rewindFiles: false, resumeSessionAt: true).scopes == [.conversation])
        #expect(RewindVerdicts(rewindFiles: false, resumeSessionAt: false).scopes.isEmpty)
    }

    @Test func rewindCheckpointAndUndoOpenTheSheet() {
        for name in ["rewind", "checkpoint", "undo"] { #expect(SlashMenu.action(for: "/\(name)") == .native(.rewind), "\(name)") }
    }
}
