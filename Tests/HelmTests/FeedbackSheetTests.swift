import SwiftUI
import Testing
@testable import Helm

/// The recorded `request` of a spike verdict: its subtype and the extra field names the verdict names.
enum VerdictRequest {
    static func fields(_ name: String) throws -> (subtype: String, names: Set<String>) {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-verdicts.json")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [String: Any]])
        var request = try #require(root[name]?["request"] as? [String: Any], "no request for \(name)")
        let subtype = try #require(request.removeValue(forKey: "subtype") as? String)
        return (subtype, Set(request.keys))
    }
}

@MainActor
struct FeedbackSheetTests {
    private final class Calls {
        var sent: [(ControlLineWriter.Subtype, [String: Any])] = []
    }

    @Test func emptyReportOrNoConsentSendsNothing() async throws {
        #expect(try SpikeVerdicts.verdict("feedback").validated)
        let calls = Calls()
        let call: AppAction.ControlCall = { subtype, fields in calls.sent.append((subtype, fields)); return .init(body: "{}", error: nil) }
        for (report, consent) in [("", true), ("  \n ", true), ("text", false), ("", false)] {
            let outcome = await FeedbackSheet.submit(report: report, consent: consent, call: call)
            #expect(outcome == FeedbackSheet.Outcome(failure: FeedbackSheet.refusal), "\(report)/\(consent)")
        }
        #expect(calls.sent.isEmpty)
    }

    @Test func reportAndConsentSendOneRequestWithTheVerdictsFieldAndTheTypedText() async throws {
        let verdict = try VerdictRequest.fields("feedback")
        let calls = Calls()
        let typed = "It broke \"here\"\nsecond line \\ end"
        let outcome = await FeedbackSheet.submit(report: typed, consent: true, call: { subtype, fields in
            calls.sent.append((subtype, fields))
            return .init(body: #"{"note":"thanks"}"#, error: nil)
        })
        #expect(calls.sent.count == 1 && calls.sent[0].0.rawValue == verdict.subtype)
        #expect(Set(calls.sent[0].1.keys) == verdict.names && calls.sent[0].1["description"] as? String == typed)
        #expect(ControlLineWriter.requestLine(calls.sent[0].0, fields: calls.sent[0].1) != nil)
        // The answer body is shown as text, not parsed.
        #expect(outcome == FeedbackSheet.Outcome(answer: #"{"note":"thanks"}"#))
        #expect(await FeedbackSheet.submit(report: "x", consent: true, call: { _, _ in .init(body: "{}", error: nil) })
            == FeedbackSheet.Outcome(answer: "Report sent"))
    }

    @Test func anErrorAnswerOrNoAnswerSetsTheFailureLine() async {
        #expect(await FeedbackSheet.submit(report: "x", consent: true, call: { _, _ in .init(body: nil, error: "denied") })
            == FeedbackSheet.Outcome(failure: "denied"))
        #expect(await FeedbackSheet.submit(report: "x", consent: true, call: { _, _ in nil })
            == FeedbackSheet.Outcome(failure: AppAction.noAnswerMessage))
    }

    @Test func theConsentLabelNamesTheReportAndTheTranscript() {
        #expect(FeedbackSheet.consentLabel.contains("report") && FeedbackSheet.consentLabel.contains("transcript"))
    }

    @Test func theSheetRendersEmptyAndFilledIn() throws {
        for (report, consent, answer) in [("", false, nil), ("a problem", true, "Report sent")] as [(String, Bool, String?)] {
            let sheet = FeedbackSheet(call: { _, _ in nil }, failure: .constant(nil), progress: .constant(nil),
                                      report: report, consent: consent, answer: answer)
            let rep = try RenderSupport.render(sheet, .content(width: SheetWidth.medium))
            #expect(RenderSupport.distinctColours(rep) > 1, "\(report)")
        }
    }
}
