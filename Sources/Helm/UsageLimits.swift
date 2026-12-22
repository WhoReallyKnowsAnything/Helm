import Foundation

/// One account-wide limit window: percent used, when it resets, and the time of the sample it came from.
struct UsageWindow: Equatable {
    let usedPercentage: Double
    let resetsAt: Date
    let sampled: Date
}

/// The 5-hour and 7-day windows (USE-01). A window is absent when no sample has carried it; one whose reset has passed stays, and the panel shows it as 0%.
struct UsageState: Equatable {
    var fiveHour: UsageWindow?
    var sevenDay: UsageWindow?
}

enum UsageLimits {
    /// D-06: idle sessions keep rewriting stale samples, so file age says nothing; a sample is timed by its own
    /// `written_at`. Each window is the best of the held value and every entry's window: the latest `resetsAt` (a new
    /// window beats an old one, so a live window beats a reset one), then the newest sample (a plan change can drop
    /// the percent inside one window, and a stale idle sample is older, so it still loses), then the highest percent,
    /// then the log path. No network, no credentials, no timer.
    static func update(_ held: UsageState, entries: [String: SessionStatusStore.Entry], now: Date) -> UsageState {
        // The log whose newest limit event is newest decides whether the account has a 5-hour window at all.
        // Without one, no older sample or held value may show it.
        let newest = entries.filter { $0.value.fold.fiveHour != nil || $0.value.fold.sevenDay != nil }
            .max { ($0.value.fold.limitSampled ?? .distantPast, $0.key) < ($1.value.fold.limitSampled ?? .distantPast, $1.key) }?.value
        let hasFiveHour = newest.map { $0.fold.fiveHour != nil } ?? true
        return UsageState(fiveHour: hasFiveHour ? next(held.fiveHour, entries, now, \.fiveHour) : nil,
                   sevenDay: next(held.sevenDay, entries, now, \.sevenDay))
    }

    private static func next(_ held: UsageWindow?, _ entries: [String: SessionStatusStore.Entry], _ now: Date,
                             _ window: KeyPath<SessionStatusFold, SessionStatusFold.RawWindow?>) -> UsageWindow? {
        var candidates = entries.compactMap { path, entry in
            usage(entry.fold[keyPath: window]).map { (id: path, window: $0) }
        }
        if let held { candidates.append((id: "", window: held)) }
        // The log path is the last tie-break, so the result does not depend on dictionary order.
        return candidates
            .max { ($0.window.resetsAt, $0.window.sampled, $0.window.usedPercentage, $0.id)
                 < ($1.window.resetsAt, $1.window.sampled, $1.window.usedPercentage, $1.id) }?.window
    }

    /// `utilization` is a 0 to 1 fraction and `resetsAt` is epoch seconds (status-limits fixture). The log is untrusted,
    /// so the percent is held to 0...100.
    private static func usage(_ window: SessionStatusFold.RawWindow?) -> UsageWindow? {
        guard let window else { return nil }
        return UsageWindow(usedPercentage: min(max(window.utilization * 100, 0), 100),
                           resetsAt: Date(timeIntervalSince1970: window.resetsAt), sampled: window.sampled ?? .distantPast)
    }
}
