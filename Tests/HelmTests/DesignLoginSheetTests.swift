import Foundation
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct DesignLoginSheetTests {
    private final class Recorder: WorkspaceOpening {
        var opened: [URL] = []
        func applicationURL(bundleIdentifier: String) -> URL? { nil }
        func plainTextEditorURL() -> URL? { nil }
        func open(_ file: URL) { opened.append(file) }
        func open(_ file: URL, withApplicationAt app: URL) {}
    }

    private final class Calls {
        var sent: [(ControlLineWriter.Subtype, [String: Any])] = []
    }

    private func press(_ answer: AppAction.ControlAnswer?, recorder: Recorder, calls: Calls = Calls()) async -> DesignLoginSheet.Outcome? {
        await DesignLoginSheet.Gate().press(call: { subtype, fields in calls.sent.append((subtype, fields)); return answer }, workspace: recorder)
    }

    @Test func openingTheSheetSendsNothing() throws {
        #expect(try SpikeVerdicts.verdict("design-login").validated)
        var calls = 0
        let sheet = DesignLoginSheet(call: { _, _ in calls += 1; return nil }, workspace: Recorder(), failure: .constant(nil), progress: .constant(nil))
        _ = try RenderSupport.render(sheet, .content(width: SheetWidth.medium))
        #expect(calls == 0)
    }

    @Test func onePressSendsOneRequestWithTheVerdictsFieldNames() async throws {
        let verdict = try VerdictRequest.fields("design-login")
        let calls = Calls()
        _ = await press(.init(body: "{}", error: nil), recorder: Recorder(), calls: calls)
        #expect(calls.sent.count == 1 && calls.sent[0].0.rawValue == verdict.subtype)
        #expect(Set(calls.sent[0].1.keys) == verdict.names)
        #expect(ControlLineWriter.requestLine(calls.sent[0].0, fields: calls.sent[0].1) != nil)
    }

    @Test func anHttpsLinkInTheBodyOpensExactlyThatUrlAndSaysSo() async {
        let recorder = Recorder()
        // JSON text escapes slashes as `\/`, as `JSONValue.jsonText` writes them.
        let outcome = await press(.init(body: #"{"url":"https:\/\/example.test\/login?code=a1"}"#, error: nil), recorder: recorder)
        #expect(recorder.opened.map(\.absoluteString) == ["https://example.test/login?code=a1"])
        #expect(outcome?.message?.contains("example.test") == true && outcome?.failure == nil)
    }

    @Test func aPlainTextBodyIsShownAndOpensNothing() async {
        let recorder = Recorder()
        for body in ["Signed in", #"{"note":"http://insecure.test/x"}"#, #"{"link":"ftp://x.test/y"}"#] {
            let outcome = await press(.init(body: body, error: nil), recorder: recorder)
            #expect(outcome == DesignLoginSheet.Outcome(message: body), "\(body)")
        }
        #expect(recorder.opened.isEmpty)
    }

    @Test func anErrorAnswerOrNoAnswerIsTheFailureLine() async {
        let recorder = Recorder()
        #expect(await press(.init(body: nil, error: "denied"), recorder: recorder) == DesignLoginSheet.Outcome(failure: "denied"))
        #expect(await press(nil, recorder: recorder) == DesignLoginSheet.Outcome(failure: AppAction.noAnswerMessage))
        #expect(recorder.opened.isEmpty)
    }

    @Test func aSecondPressWhileTheFirstIsPendingSendsNothing() async {
        let gate = DesignLoginSheet.Gate()
        var sent = 0
        var release: CheckedContinuation<Void, Never>?
        let first = Task { await gate.press(call: { _, _ in sent += 1; await withCheckedContinuation { release = $0 }; return nil }, workspace: Recorder()) }
        while release == nil { await Task.yield() }
        #expect(await gate.press(call: { _, _ in sent += 1; return nil }, workspace: Recorder()) == nil)
        #expect(sent == 1)
        release?.resume()
        _ = await first.value
    }

    @Test func theSheetRendersWithAndWithoutAMessage() throws {
        for message in [nil, "Sign-in request sent"] as [String?] {
            let sheet = DesignLoginSheet(call: { _, _ in nil }, workspace: Recorder(), failure: .constant(nil), progress: .constant(nil), message: message)
            let rep = try RenderSupport.render(sheet, .content(width: SheetWidth.medium))
            #expect(RenderSupport.distinctColours(rep) > 1, "\(String(describing: message))")
        }
    }
}
