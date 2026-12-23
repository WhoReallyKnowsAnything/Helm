import Foundation

/// The words the run-record screen draws, built from the store's result. Pure: no UI imports. Every figure is the
/// seam's own text (D-01, D-04).
struct RunRecordText: Equatable {
    var scopeLine: String?
    /// The record's event counts.
    var countsLine: String?
    /// F10: what the reviews did. nil when the record holds no review events.
    var reviewsLine: String?
    var reasons: [String] = []

    static func make(result: RunRecordResult?) -> RunRecordText {
        guard let result else { return RunRecordText() }
        guard let render = result.render else {
            return RunRecordText(reasons: result.reasons.isEmpty ? ["The run record could not be read."] : result.reasons)
        }
        var scope = ["file: \(render.file)"]
        for (key, value) in [("capped", render.capped), ("rotated", render.rotated), ("malformed", render.malformed)] {
            if let value { scope.append("\(key): \(value)") }
        }
        let counts = [("lifecycle", render.lifecycle), ("outcome", render.outcome)]
            .map { "\($0.0) \($0.1 ?? "not given")" }.joined(separator: "  ")
        let reviewsLine = render.reviews.map { r in
            "reviews: \(r.adjudications) adjudications (raised \(r.raised), survivors \(r.survivors), downgraded \(r.downgraded), refuted \(r.refuted))"
                + "  |  \(r.gatePasses) gate\(r.gatePasses == 1 ? "" : "s") passed  |  \(r.riskChecks) risk checks"
        }
        return RunRecordText(scopeLine: scope.joined(separator: "  |  "), countsLine: "events: \(counts)", reviewsLine: reviewsLine)
    }
}
