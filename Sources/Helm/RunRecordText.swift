import Foundation

/// The words the run-record screen draws, built from the store's result. Pure: no UI imports. Every figure is the
/// seam's own text; the only arithmetic is the per-role `ms` sum done in `RunRecordRender` (D-01, D-04).
struct RunRecordText: Equatable {
    struct Option: Equatable {
        /// nil is the whole record.
        var phase: String?
        var label: String
    }

    struct RoleRow: Equatable {
        var name: String
        var figures: String
        var wallClock: String
        var dispatchRows: [String]
    }

    static let notGiven = "not given"
    static let olderCycleNote = "A phase number can include an older cycle's phase with the same number."

    var scopeLine: String?
    /// F10: what the reviews did. nil when the scope holds no review events.
    var reviewsLine: String?
    var roles: [RoleRow] = []
    var reasons: [String] = []

    static func options(rows: [WorkflowBoard.Row]) -> [Option] {
        [Option(phase: nil, label: "Whole record")] + rows.map { Option(phase: $0.n, label: "\($0.n)  \($0.name)") }
    }

    static func make(phase: String?, result: RunRecordResult?) -> RunRecordText {
        guard let result else { return RunRecordText() }
        guard let render = result.render else {
            return RunRecordText(reasons: result.reasons.isEmpty ? ["The run record could not be read."] : result.reasons)
        }
        var scope = ["file: \(render.file)"]
        if phase != nil { scope.append(olderCycleNote) }
        for (key, value) in [("capped", render.capped), ("rotated", render.rotated),
                             ("malformed", render.malformed), ("warnings", render.warnings)] {
            if let value { scope.append("\(key): \(value)") }
        }
        let roles = render.roles.map { role -> RoleRow in
            let figures = [("dispatches", role.dispatches), ("tokens", role.tokens), ("turns", role.turns),
                           ("unrecorded", role.unrecorded), ("turns_unrecorded", role.turnsUnrecorded)]
                .map { "\($0.0) \($0.1 ?? notGiven)" }.joined(separator: "  ")
            let rows = render.dispatches(of: role.name).map {
                "\($0.plan)  \($0.event)  ms \($0.ms ?? notGiven)  tokens \($0.tokens ?? notGiven)  turns \($0.turns ?? notGiven)"
            }
            return RoleRow(name: role.name, figures: figures,
                           wallClock: "wall clock \(role.wallMs) ms (sum of \(role.wallCount) dispatches)", dispatchRows: rows)
        }
        let reviewsLine = render.reviews.map { r in
            "reviews: \(r.adjudications) adjudications (raised \(r.raised), survivors \(r.survivors), downgraded \(r.downgraded), refuted \(r.refuted))"
                + "  |  \(r.gatePasses) gate\(r.gatePasses == 1 ? "" : "s") passed  |  \(r.riskChecks) risk checks"
        }
        return RunRecordText(scopeLine: scope.joined(separator: "  |  "), reviewsLine: reviewsLine, roles: roles)
    }
}
