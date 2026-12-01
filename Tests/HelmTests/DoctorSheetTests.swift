import SwiftUI
import Testing
@testable import Helm

@MainActor
struct DoctorSheetTests {
    @Test func cleanStripsEscapesAndTrailingBlanks() {
        #expect(DoctorSheet.clean("\u{1B}[31mfail\u{1B}[0m  \n") == "fail")
        #expect(DoctorSheet.clean("a  \n\u{1B}]0;title\u{07}b \n\n") == "a\nb")
    }

    @Test func runsTheVerdictArgvOnceInTheFolderAndShowsStdout() async throws {
        let verdict = try VerdictFile.command("doctor")
        #expect(try SpikeVerdicts.verdict("doctor").validated)
        let fake = FakeCLI()
        fake.result = (0, "all good  \n", "")
        let model = DoctorRun(runner: fake.runner, cwd: "/tmp/proj", home: "/tmp/home")
        #expect(await model.run() == nil)
        #expect(fake.calls.count == 1)
        #expect(["claude"] + fake.calls[0].arguments == verdict)
        #expect(fake.calls[0].folder == "/tmp/proj" && fake.calls[0].timeout == 30)
        #expect(model.output == "all good" && model.statusLine == nil)
    }

    @Test func anEmptyCwdRunsInTheHomeFolder() async {
        let fake = FakeCLI()
        let model = DoctorRun(runner: fake.runner, cwd: "", home: "/tmp/home")
        _ = await model.run()
        #expect(fake.calls[0].folder == "/tmp/home")
        #expect(model.output == "")
    }

    @Test func aNonZeroExitKeepsTheTextAndAddsTheStatusLine() async {
        let fake = FakeCLI()
        fake.result = (2, "warn", "")
        let model = DoctorRun(runner: fake.runner, cwd: "/x", home: "/h")
        _ = await model.run()
        #expect(model.output == "warn" && model.statusLine == "claude doctor exited with status 2")
    }

    @Test func aThrowingRunnerGivesTheFailureLine() async {
        let fake = FakeCLI()
        fake.error = EnvironmentCaptureFailure(reason: "claude is not on the PATH of your shell.")
        let model = DoctorRun(runner: fake.runner, cwd: "/x", home: "/h")
        #expect(await model.run() == "claude is not on the PATH of your shell.")
        #expect(!model.running)
    }

    @Test func runAgainCallsTheRunnerAgainAndAPressWhileRunningDoesNothing() async {
        let fake = FakeCLI()
        fake.gate = true
        let model = DoctorRun(runner: fake.runner, cwd: "/x", home: "/h")
        let first = Task { await model.run() }
        while fake.calls.isEmpty { await Task.yield() }
        #expect(model.running)
        _ = await model.run()
        #expect(fake.calls.count == 1)
        while true { fake.release(); if !model.running { break }; await Task.yield() }
        _ = await first.value
        fake.gate = false
        _ = await model.run()
        #expect(fake.calls.count == 2)
    }

    @Test func theSheetDraws() async throws {
        let fake = FakeCLI()
        fake.result = (2, "\u{1B}[31mfail\u{1B}[0m", "")
        let model = DoctorRun(runner: fake.runner, cwd: "/x", home: "/h")
        _ = await model.run()
        let sheet = DoctorSheet(model: model, failure: .constant(nil), progress: .constant(nil))
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.large))) > 1)
    }
}
