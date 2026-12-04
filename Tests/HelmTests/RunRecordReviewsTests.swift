import Testing
@testable import Helm

/// F10: what the reviews did, counted from `trace render`'s own `outcomes` (adjudication, gate_pass, risk_check).
@Suite struct RunRecordReviewsTests {
    private let withEvents = """
    {"ok":true,"file":".planning/records/trace.jsonl","corr":"x","capped":false,"counts":{"outcome":5},
     "brackets":[],
     "outcomes":[
      {"phase":"2","family":"outcome","event":"adjudication","raised":3,"survivors":2,"downgraded":1,"refuted":1},
      {"phase":"3","family":"outcome","event":"adjudication","raised":1,"survivors":1,"downgraded":0,"refuted":0},
      {"phase":"2","family":"outcome","event":"gate_pass","survivors":2,"downgraded":0,"refuted":0},
      {"phase":"1","family":"outcome","event":"risk_check","checked":true,"matches":["destructive"]},
      {"phase":"1","family":"outcome","event":"risk_check","checked":true,"matches":[]},
      {"phase":"1","family":"outcome","event":"something_else"}]}
    """
    private let noEvents = #"{"ok":true,"file":"f","corr":"x","capped":false,"counts":{},"brackets":[],"outcomes":[]}"#

    private func parsed(_ text: String) throws -> RunRecordRender {
        guard case .success(let r) = RunRecordRender.parse(text) else { throw CancellationError() }
        return r
    }

    @Test func countsEachEventKindAndSumsAdjudicationFigures() throws {
        let reviews = try #require(parsed(withEvents).reviews)
        #expect(reviews.adjudications == 2 && reviews.raised == 4 && reviews.survivors == 3)
        #expect(reviews.downgraded == 1 && reviews.refuted == 1)
        #expect(reviews.gatePasses == 1 && reviews.riskChecks == 2)
    }

    @Test func aPhaseWithNoEventsHasNoReviews() throws {
        #expect(try parsed(noEvents).reviews == nil)
    }

    @Test func aRenderWithoutOutcomesKeyHasNoReviews() throws {
        #expect(try parsed(#"{"ok":true,"file":"f","brackets":[]}"#).reviews == nil)
    }

    @Test func theTextShowsOneQuietLineOnlyWhenThereAreEvents() throws {
        let suggest = RunRecordSuggest(file: "f", scope: nil, eventsRead: 1, tweaks: [], receipts: [])
        let with = RunRecordText.make(phase: nil, result: RunRecordResult(render: try parsed(withEvents), suggest: suggest))
        #expect(with.reviewsLine == "reviews: 2 adjudications (raised 4, survivors 3, downgraded 1, refuted 1)  |  1 gate passed  |  2 risk checks")
        let without = RunRecordText.make(phase: nil, result: RunRecordResult(render: try parsed(noEvents), suggest: suggest))
        #expect(without.reviewsLine == nil)
    }
}
