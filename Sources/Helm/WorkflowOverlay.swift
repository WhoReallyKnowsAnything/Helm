import Foundation

/// The state of the worker that holds a label. Pure: rows, live labels and the clock come in.
enum WorkflowOverlay {
    enum State: Equatable {
        case running, waitingForMerge, dead

        var holdText: String {
            switch self {
            case .waitingForMerge: return "waiting for merge"
            case .running: return "running"
            case .dead: return "dead worker"
            }
        }

        /// waitingForMerge, then running, then dead.
        fileprivate var precedence: Int {
            switch self {
            case .waitingForMerge: return 3
            case .running: return 2
            case .dead: return 1
            }
        }
    }

    /// A row younger than this with no live process is a starting worker: the row is written before the window.
    static let startingSeconds: TimeInterval = 10

    /// `created_at` is SQLite `CURRENT_TIMESTAMP`: UTC, `yyyy-MM-dd HH:mm:ss`.
    static func age(of createdAt: String?, now: Date) -> TimeInterval? {
        guard let createdAt else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return format.date(from: createdAt).map { now.timeIntervalSince($0) }
    }

    /// The state of one row, or nil for none (merged, dead). A missing or unreadable `created_at` counts as old.
    static func state(of row: WorkerRow, live: Bool, now: Date) -> State? {
        switch WorkerStatusRules.status(of: row, lastWrite: nil, now: now) {
        case nil: return nil
        case .finished: return .waitingForMerge
        default:
            if live { return .running }
            let young = age(of: row.createdAt, now: now).map { $0 < startingSeconds } ?? false
            return young ? .running : .dead
        }
    }

    /// The state of one worker label, or nil when it holds nothing.
    static func heldState(label: String, rows: [WorkerRow], liveLabels: Set<String>, now: Date) -> State? {
        var best: State?
        for row in rows where row.agentId == label {
            guard let state = state(of: row, live: liveLabels.contains(label), now: now) else { continue }
            if state.precedence > (best?.precedence ?? 0) { best = state }
        }
        return best
    }
}
