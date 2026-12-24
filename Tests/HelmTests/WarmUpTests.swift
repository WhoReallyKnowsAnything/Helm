import CryptoKit
import Foundation
import Testing
@testable import Helm

@MainActor
struct WarmUpTests {
    nonisolated private static let stamp = "2026-12-24T10:00:00.000Z"
    private static let prompt = "Reply with the single word OK. Do not use any tools."
    private let ended = Date(timeIntervalSince1970: 1_798_106_400)

    nonisolated private static func result(_ session: String = "s1", at stamp: String = stamp) -> String {
        #"{"type":"result","session_id":"\#(session)","written_at":"\#(stamp)","usage":{"input_tokens":2,"cache_read_input_tokens":100,"cache_creation_input_tokens":0}}"#
    }

    private static func usage(read: Int, wrote: Int) -> ClaudeCLI.Result {
        (0, #"{"usage":{"cache_read_input_tokens":\#(read),"cache_creation_input_tokens":\#(wrote)}}"#, "")
    }

    private final class Rig {
        let folder: String
        let forkFolder: String
        let launchFile: String
        let chat: WarmUp.Chat
        let suite = "warmup-" + UUID().uuidString
        let defaults: UserDefaults
        let fake = FakeCLI()
        var logs: [String] = []

        init(forkLaunch: Bool = true) throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("warmup-\(UUID().uuidString)").path
            forkFolder = folder + "/support"
            try FileManager.default.createDirectory(atPath: forkFolder, withIntermediateDirectories: true)
            chat = WarmUp.Chat(folder: "/work/proj", outLog: folder + "/out.jsonl")
            launchFile = forkFolder + "/" + SHA256.hash(data: Data(chat.outLog.utf8)).map { String(format: "%02x", $0) }.joined()
            defaults = try #require(UserDefaults(suiteName: suite))
            if forkLaunch { try WarmUpTests.writeForkLaunch(launchFile) }
        }

        deinit {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(atPath: folder)
        }
    }

    nonisolated private static func writeForkLaunch(_ file: String, words: [String] = [
        "TERM=xterm-256color", "CLAUDE_GUI=1", "claude", "--model", "opus[1m]", "--settings", #"{"env":{}}"#,
    ]) throws {
        try words.map { $0 + "\0" }.joined().write(toFile: file, atomically: true, encoding: .utf8)
    }

    private func warmUp(_ rig: Rig) -> WarmUp {
        WarmUp(defaults: rig.defaults, runner: rig.fake.runner, log: { rig.logs.append($0) },
               forkFolder: rig.forkFolder)
    }

    /// Feeds `lines` to a fold and checks `minutes` + `seconds` after the 10:00 turn end.
    private func check(_ warmUp: WarmUp, _ rig: Rig, _ lines: [String], _ minutes: Double, _ seconds: Double = 0,
                       chats: [WarmUp.Chat]? = nil) async {
        var fold = SessionStatusFold()
        fold.feed(lines)
        warmUp.check(chats ?? [rig.chat], entries: [rig.chat.outLog: .init(fold: fold, modified: ended)],
                     now: ended.addingTimeInterval(minutes * 60 + seconds))
        await warmUp.finished()
    }

    @Test func sendsOnceAt55IdleMinutesWithTheChatsFlags() async throws {
        let rig = try Rig()
        rig.fake.result = Self.usage(read: 58_450, wrote: 0)
        let warm = warmUp(rig)
        let lines = [Self.result()]
        await check(warm, rig, lines, 54, 59)
        #expect(rig.fake.calls.isEmpty)
        await check(warm, rig, lines, 55)
        let call = try #require(rig.fake.calls.first)
        #expect(call.arguments == [
            "--model", "opus[1m]", "--settings", #"{"env":{}}"#,
            "-p", "--resume", "s1", "--fork-session", "--permission-mode", "plan", "--permission-prompts", "none",
            "--no-session-persistence", "--output-format", "json", Self.prompt,
        ])
        #expect(call.folder == "/work/proj" && call.timeout == 120)
        #expect(rig.logs == ["warm-up proj: read 58450 wrote 0"])
        await check(warm, rig, lines, 56)
        await check(warmUp(rig), rig, lines, 57)
        #expect(rig.fake.calls.count == 1)
    }

    @Test func aNewTurnIsWarmedAgain() async throws {
        let rig = try Rig()
        rig.fake.result = Self.usage(read: 1, wrote: 20_000)
        let warm = warmUp(rig)
        await check(warm, rig, [Self.result()], 55)
        await check(warm, rig, [Self.result(), Self.result(at: "2026-12-24T11:00:00.000Z")], 115)
        #expect(rig.fake.calls.count == 2)
    }

    @Test func theChatsCurrentModelAndEffortPassThrough() async throws {
        let rig = try Rig()
        rig.fake.result = Self.usage(read: 1, wrote: 0)
        let lines = [
            #"{"type":"system","subtype":"init","session_id":"s1","model":"m2"}"#, Self.result(),
            #"{"type":"result","session_id":"s1","result":"Set effort level to High","usage":{"input_tokens":0}}"#,
        ]
        await check(warmUp(rig), rig, lines, 55)
        let arguments = try #require(rig.fake.argumentLists.first)
        #expect(Array(arguments[4..<8]) == ["--model", "m2", "--effort", "high"])
    }

    @Test func aModelSwitchSinceTheTurnSendsNothingUntilItIsSwitchedBack() async throws {
        let rig = try Rig()
        rig.fake.result = Self.usage(read: 1, wrote: 0)
        let warm = warmUp(rig)
        let initM1 = #"{"type":"system","subtype":"init","session_id":"s1","model":"m1"}"#
        let toM2 = #"{"type":"control_response","response":{"response":{"model":"m2"}}}"#
        let toM1 = #"{"type":"control_response","response":{"response":{"model":"m1"}}}"#
        await check(warm, rig, [initM1, Self.result(), toM2], 55)
        #expect(rig.fake.calls.isEmpty)
        await check(warm, rig, [initM1, Self.result(), toM2, toM1], 56)
        #expect(rig.fake.calls.count == 1)
    }

    nonisolated static let silent: [(String, [String], Double)] = [
        ("turn in progress", [result(), #"{"type":"assistant","session_id":"s1"}"#], 55),
        ("background task", [result(), #"{"type":"system","subtype":"background_tasks_changed","tasks":[{"task_id":"w1"}]}"#], 55),
        ("permission card", [
            result(),
            #"{"type":"assistant","session_id":"s1","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{}}]}}"#,
            #"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{},"tool_use_id":"t1"}}"#,
        ], 55),
        ("past 59 minutes", [result()], 59),
        ("after /clear", [result(), #"{"type":"system","subtype":"init","session_id":"s2"}"#], 55),
        ("seeded result", [#"{"type":"result","session_id":"s1"}"#], 55),
    ]

    @Test(arguments: silent) func nothingIsSent(_ name: String, lines: [String], minutes: Double) async throws {
        let rig = try Rig()
        await check(warmUp(rig), rig, lines, minutes)
        #expect(rig.fake.calls.isEmpty, "\(name)")
    }

    @Test func noForkLaunchFileOrNoChatSendsNothing() async throws {
        let bare = try Rig(forkLaunch: false)
        await check(warmUp(bare), bare, [Self.result()], 55)
        let rig = try Rig()
        await check(warmUp(rig), rig, [Self.result()], 55, chats: [])
        #expect(bare.fake.calls.isEmpty && rig.fake.calls.isEmpty)
    }

    @Test func chatsAreTheDashboardWindowsOnly() {
        let home = NSHomeDirectory()
        let snapshot = TmuxSnapshot(
            windows: [
                WindowEntry(session: "p", name: "dashboard", path: "/proj", paneId: "%1"),
                WindowEntry(session: "p", name: "w1", path: "/proj/wt", paneId: "%2"),
                WindowEntry(session: "root", name: "dashboard", path: home, paneId: "%3"),
                WindowEntry(session: "unread", name: "dashboard", path: "/unread", paneId: "%4"),
                WindowEntry(session: "gone", name: "w2", path: "/gone", paneId: "%5"),
            ],
            rows: [
                SessionRow(id: "p", title: "p"), SessionRow(id: "root", title: "~", isRootSession: true),
                SessionRow(id: "unread", title: "u"), SessionRow(id: "gone", title: "g"),
            ])
        let states = ["/proj": WorkerState(dashboardOutPath: "/proj/out"), "/gone": WorkerState(dashboardOutPath: "/gone/out")]
        #expect(WarmUp.chats(snapshot: snapshot, states: states) == [
            WarmUp.Chat(folder: "/proj", outLog: "/proj/out"),
            WarmUp.Chat(folder: home, outLog: WorkerState.rootDashboardPaths().out),
        ])
    }

    @Test func aBigWriteStopsTheSessionButNotTheNextOne() async throws {
        let rig = try Rig()
        rig.fake.result = Self.usage(read: 1, wrote: 20_001)
        let warm = warmUp(rig)
        await check(warm, rig, [Self.result()], 55)
        #expect(rig.logs.count == 2 && rig.logs[0] == "warm-up proj: read 1 wrote 20001")
        #expect(rig.logs.last?.contains("stopped") == true)
        await check(warm, rig, [Self.result(at: "2026-12-24T11:00:00.000Z")], 115)
        #expect(rig.fake.calls.count == 1)
        await check(warm, rig, [Self.result("s2", at: "2026-12-24T12:00:00.000Z")], 175)
        #expect(rig.fake.calls.count == 2)
    }

    @Test(arguments: [
        ((1, "", "warn\nboom\n\n"), "boom"),
        ((0, "not json", ""), "no cache counts"),
        ((1, "", String(repeating: "x", count: 500)), String(repeating: "x", count: 200)),
    ] as [(ClaudeCLI.Result, String)])
    func aFailedRunIsLoggedAndNotRetried(_ result: ClaudeCLI.Result, _ reason: String) async throws {
        let rig = try Rig()
        rig.fake.result = result
        let warm = warmUp(rig)
        await check(warm, rig, [Self.result()], 55)
        await check(warm, rig, [Self.result()], 56)
        #expect(rig.fake.calls.count == 1)
        #expect(rig.logs == ["warm-up proj failed: " + reason])
    }

    @Test func aThrownRunIsLogged() async throws {
        let rig = try Rig()
        rig.fake.error = EnvironmentCaptureFailure(reason: "no claude")
        await check(warmUp(rig), rig, [Self.result()], 55)
        #expect(rig.logs.first?.contains("no claude") == true)
    }

    @Test func forkLaunchReadsEnvironmentAndFlags() throws {
        let rig = try Rig(forkLaunch: false)
        #expect(ForkLaunch(outLog: rig.chat.outLog, folder: rig.forkFolder) == nil)
        try Self.writeForkLaunch(rig.launchFile, words: ["--model", "x"])
        #expect(ForkLaunch(outLog: rig.chat.outLog, folder: rig.forkFolder) == nil)
        try Self.writeForkLaunch(rig.launchFile, words: ["A=b=c", "B=", "claude", "--x", "two words", ""])
        let launch = try #require(ForkLaunch(outLog: rig.chat.outLog, folder: rig.forkFolder))
        #expect(launch.environment == ["A": "b=c", "B": ""])
        #expect(launch.flags == ["--x", "two words", ""])
        #expect(launch.arguments(parent: "p", model: nil, effort: nil) == launch.flags + [
            "-p", "--resume", "p", "--fork-session", "--permission-mode", "plan", "--permission-prompts", "none",
            "--no-session-persistence",
        ])
    }

    @Test func aForkLaunchInTheProjectFolderIsIgnored() async throws {
        let rig = try Rig(forkLaunch: false)
        try Self.writeForkLaunch(rig.folder + "/fork-launch", words: ["PATH=/planted", "claude"])
        #expect(ForkLaunch(outLog: rig.chat.outLog, folder: rig.forkFolder) == nil)
        await check(warmUp(rig), rig, [Self.result()], 55)
        #expect(rig.fake.calls.isEmpty)
    }

    /// `test-launch-new-conversation.sh` holds the same path and hex for the launcher.
    @Test func theForkLaunchNameMatchesTheLaunchers() throws {
        let rig = try Rig(forkLaunch: false)
        try Self.writeForkLaunch(rig.forkFolder + "/6481d71c17f35f6d615a0005ca10550d5c71b50d842890b12bc340cce4fd47d7")
        #expect(ForkLaunch(outLog: "/Users/x/Café Project/.claude/sessions/dashboard/out.jsonl", folder: rig.forkFolder) != nil)
    }

    @Test func theAddedEnvironmentWinsOverTheCapturedOne() async throws {
        let rig = try Rig(forkLaunch: false)
        let script = rig.folder + "/claude"
        try "#!/bin/sh\necho \"$TERM $CLAUDE_GUI\"\n".write(toFile: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        let run = ClaudeCLI.real(environment: ["PATH": "\(rig.folder):/usr/bin:/bin", "TERM": "dumb"],
                                 adding: ["TERM": "x", "CLAUDE_GUI": "1"])
        #expect(try await run([], nil, 5).stdout == "x 1\n")
    }
}
