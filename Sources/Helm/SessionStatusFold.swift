import Foundation

/// Folds one session's out-log lines into its turn state and display data (D-01, D-02, D-11 to D-15). Pure and
/// incremental, no file IO and no clock: the store adds the file time. A malformed line or an unknown event changes nothing.
struct SessionStatusFold: Equatable {
    /// A rate-limit window exactly as the log records it (`utilization` 0 to 1, `resetsAt` epoch seconds).
    struct RawWindow: Equatable {
        let utilization: Double
        let resetsAt: Double
        /// When the sample was written: the event's own `written_at`, else the latest one before it; nil if the log has none yet.
        var sampled: Date?
    }

    struct Turn: Equatable { let session: String; let ended: Date; let model: String? }
    /// The newest turn that used the prompt cache, for `WarmUp`. Nil again after a `/clear` (a new session id).
    private(set) var lastTurn: Turn?

    /// The `sampled` time of the newest event that carried windows; decides whether the account has a 5-hour window.
    private(set) var limitSampled: Date?
    /// The newest `written_at` string seen. Parsed only for a rate-limit event and a `result`, so the other lines pay
    /// no date cost.
    private var lastWrittenAt: String?

    /// Nil until the first turn event or `result`. True from a turn event until its `result`, unless that
    /// `result` has `queued_turn_count` above 0, which keeps the turn going.
    private(set) var turnInProgress: Bool?
    /// Background tasks (a Workflow, a background agent) the last `background_tasks_changed` event listed. They run and
    /// write to the log after the turn's `result`, so a session with one is busy, not waiting for the user.
    private(set) var backgroundTasks = 0
    /// The turn ended and nothing runs in the background: the session waits for the user.
    var waitsForUser: Bool { turnInProgress == false && backgroundTasks == 0 }
    /// The newest of the `system/init` model, a `set_model` response model and a single-key `result.modelUsage` (D-12).
    private(set) var model: String?
    /// The level from a "Set effort level to X" result text, lowercased (D-13).
    private(set) var effort: String?
    /// Last iteration's tokens over the current model's `contextWindow`, whole percent; nil before the first `result` (D-14).
    /// Between results, each main-thread `message_delta` moves it to that message's tokens over the same window (D-19).
    private(set) var contextPercent: Int?
    /// The `contextWindow` of the newest `result`'s entry for the current model; nil until one carries it.
    private var contextWindow: Double?
    /// Every model's `contextWindow` from the `result`s' `modelUsage`, for a model change between results.
    private var contextWindows: [String: Double] = [:]
    /// Spend, tokens and cached share from the same lines (D-04): derived once, in `SessionSpendFold`, never here.
    private(set) var spend: SessionSpendFold

    /// Well-formed problem reports from complete `assistant` events, once per `tool_use` id, in the order they came (D-13).
    /// A `stream_event` partial adds none, and a sub-agent's report counts too: `parent_tool_use_id` is not read.
    private(set) var reports: [ProblemReport] = []

    init(table: PriceTable = .shared) { spend = SessionSpendFold(table: table) }
    /// Newest value per window; a seven-day window missing from a newer event keeps the earlier one (D-15). The five-hour
    /// window does not: an event with windows but no `five_hour` clears it, since some plans have none.
    private(set) var fiveHour: RawWindow?
    private(set) var sevenDay: RawWindow?

    mutating func feed(_ lines: [String]) {
        for line in lines { feed(line) }
    }
    mutating func feed(_ line: String) {
        // The spend fold gets only the lines of its four kinds, which this parse already identifies: its own substring
        // scan over every line of a 50 MB log doubled this fold's cost (measured 151 ms to 315 ms).
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return }
        if let stamp = object["written_at"] as? String { lastWrittenAt = stamp }
        if let session = object["session_id"] as? String, session != lastTurn?.session { lastTurn = nil }
        switch type {
        case "result":
            turnInProgress = ((object["queued_turn_count"] as? Int) ?? 0) > 0
            spend.feed(line)
            foldResult(object)
        case "system":
            if object["subtype"] as? String == "init" {
                spend.feed(line)
                backgroundTasks = 0
                if let m = object["model"] as? String { model = m }
            } else if object["subtype"] as? String == "background_tasks_changed" {
                backgroundTasks = (object["tasks"] as? [Any])?.count ?? 0
            }
        case "control_response":
            let response = (object["response"] as? [String: Any])?["response"] as? [String: Any]
            if let m = response?["model"] as? String, m != model {
                model = m
                contextWindow = contextWindows[m]
                contextPercent = nil
            }
        case "rate_limit_event":
            let windows = ((object["rate_limit_info"] as? [String: Any])?["unifiedWindows"]) as? [String: Any]
            // An account with no 5-hour window sends events without it, so the newest event with windows decides.
            let sampled = lastWrittenAt.flatMap(Self.date)
            if windows != nil { limitSampled = sampled }
            if let windows { fiveHour = Self.window(windows["five_hour"], sampled) }
            sevenDay = Self.window(windows?["seven_day"], sampled) ?? sevenDay
        // Only these events happen inside a turn. `control_*`, `rate_limit_event`, `system` and the reply to a local
        // command (`<local-command-stdout>`, such as "Set model to ...") also arrive while idle, so they start nothing.
        case "stream_event", "assistant", "tool_progress":
            turnInProgress = true
            if type == "assistant" { foldReports(object) }
            if type == "stream_event", let kind = (object["event"] as? [String: Any])?["type"] as? String,
               kind == "message_delta" || kind == "message_start" {
                spend.feed(line)
                if kind == "message_delta" { foldDelta(object) }
            }
        case "user":
            let content = (object["message"] as? [String: Any])?["content"]
            if let text = content as? String, text.contains("<local-command-") { return }
            turnInProgress = true
        default: break
        }
    }

    private mutating func foldReports(_ object: [String: Any]) {
        let blocks = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        for case let report? in blocks.map(ProblemReport.init(block:)) where !reports.contains(where: { $0.id == report.id }) {
            reports.append(report)
        }
    }

    private mutating func foldResult(_ object: [String: Any]) {
        let usage = object["modelUsage"] as? [String: Any] ?? [:]
        if usage.count == 1, let key = usage.keys.first { model = key }
        foldTurn(object)
        for (key, entry) in usage {
            if let window = (entry as? [String: Any])?["contextWindow"] as? Double, window > 0 { contextWindows[key] = window }
        }
        if let text = object["result"] as? String, let level = Self.effortLevel(in: text) { effort = level }
        let last = ((object["usage"] as? [String: Any])?["iterations"] as? [[String: Any]])?.last
        guard let model, let window = (usage[model] as? [String: Any])?["contextWindow"] as? Double, window > 0 else { return }
        contextWindow = window
        guard let last else { return }
        contextPercent = Self.percent(of: last, in: window)
    }

    /// A local command such as `/effort` ends in a `result` with 0 tokens and leaves the cache alone, so it is no turn.
    private mutating func foldTurn(_ object: [String: Any]) {
        guard let session = object["session_id"] as? String,
              let ended = (object["written_at"] as? String).flatMap(Self.date),
              let usage = object["usage"] as? [String: Any],
              ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
                .contains(where: { (usage[$0] as? Double ?? 0) > 0 }) else { return }
        lastTurn = Turn(session: session, ended: ended, model: model)
    }

    private static func date(_ stamp: String) -> Date? {
        try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(stamp)
    }

    /// A main-thread `message_delta` carries that message's usage: the live context figure until the next `result`.
    /// A sub-agent's delta (non-null `parent_tool_use_id`) is another conversation's context, so it is left out.
    private mutating func foldDelta(_ object: [String: Any]) {
        guard let event = object["event"] as? [String: Any], event["type"] as? String == "message_delta",
              (object["parent_tool_use_id"] ?? NSNull()) is NSNull,
              let usage = event["usage"] as? [String: Any], let window = contextWindow else { return }
        contextPercent = Self.percent(of: usage, in: window)
    }

    private static func percent(of usage: [String: Any], in window: Double) -> Int {
        let tokens = ["input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
            .reduce(0.0) { $0 + ((usage[$1] as? Double) ?? 0) }
        return Int((tokens / window * 100).rounded())
    }

    /// Reads the raw log text, so both Claude's "high" and a capitalised "High" give `high`.
    private static func effortLevel(in text: String) -> String? {
        guard let range = text.range(of: "Set effort level to ", options: .caseInsensitive) else { return nil }
        let word = text[range.upperBound...].prefix { $0.isLetter }
        return word.isEmpty ? nil : word.lowercased()
    }

    private static func window(_ value: Any?, _ sampled: Date?) -> RawWindow? {
        guard let dict = value as? [String: Any], let u = dict["utilization"] as? Double,
              let r = dict["resetsAt"] as? Double else { return nil }
        return RawWindow(utilization: u, resetsAt: r, sampled: sampled)
    }
}
