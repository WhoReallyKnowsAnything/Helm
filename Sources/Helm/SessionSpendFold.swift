import Foundation

/// Folds one session's out-log lines into its spend, tokens and cached share (D-04, D-05, D-12, D-13, D-16).
/// Pure and incremental, no file IO, thread or clock: the caller feeds lines. The node module
/// `orchestration/lib/session-spend.js` applies the same rules to the same price table, and the two agree to the cent.
///
/// - Lifetime spend is the sum over `result` events of what `model_usage_since_last_result` spent, never the last
///   `total_cost_usd` (it restarts when the session id changes).
/// - A model with `useResultCost` takes the result's `costUSD`; any other model (Ergo) is usage times its table rates.
/// - Between results, each `message_delta` usage is priced as an estimate; the next `result` replaces it.
/// - A model the table lacks, or a `result` with no usage, makes the figures "not computable", never zero.
struct SessionSpendFold: Equatable {
    private struct Usage: Equatable {
        var usd = 0.0, input = 0.0, output = 0.0, read = 0.0, create = 0.0
        mutating func add(_ u: Usage) { usd += u.usd; input += u.input; output += u.output; read += u.read; create += u.create }
    }

    private let table: PriceTable
    private var resultTotals = Usage()
    private var turnTotals = Usage()
    private var unpriced: Set<String> = []
    private var startModel: String?
    private var initModel: String?
    private var resultModel: String?
    private var maxOutput = 0.0
    private var lastPrompt = 0.0
    /// A call is assumed able to emit at least this many tokens.
    private static let minOutputMargin = 8192.0

    /// `result` events seen, including those with no usage.
    private(set) var results = 0
    /// `result` events with no `model_usage_since_last_result`: their spend is unknown.
    private(set) var sinceMissing = 0

    init(table: PriceTable = .shared) { self.table = table }

    /// Compares the folded numbers only: the price table is shared and never differs between two folds of one log.
    static func == (a: SessionSpendFold, b: SessionSpendFold) -> Bool {
        a.resultTotals == b.resultTotals && a.turnTotals == b.turnTotals && a.unpriced == b.unpriced
            && a.startModel == b.startModel && a.initModel == b.initModel && a.resultModel == b.resultModel
            && a.maxOutput == b.maxOutput && a.lastPrompt == b.lastPrompt
            && a.results == b.results && a.sinceMissing == b.sinceMissing
    }

    // MARK: output

    var resultsUsd: Double { Self.cents(resultTotals.usd) }
    var inTurnUsd: Double { Self.cents(turnTotals.usd) }
    var totalUsd: Double { Self.cents(resultTotals.usd + turnTotals.usd) }
    /// Input, output, cache read and cache creation over the results and the in-turn deltas.
    var tokens: Double { resultTotals.input + resultTotals.output + resultTotals.read + resultTotals.create
        + turnTotals.input + turnTotals.output + turnTotals.read + turnTotals.create }
    /// Cache read over input plus cache read plus cache creation; nil when that is 0.
    var cachedShare: Double? {
        let read = resultTotals.read + turnTotals.read
        let denominator = resultTotals.input + turnTotals.input + read + resultTotals.create + turnTotals.create
        return denominator > 0 ? read / denominator : nil
    }
    var unpricedModels: [String] { unpriced.sorted() }
    var lastPromptTokens: Double { lastPrompt }
    /// The model the next call runs on: the latest `message_start`, else the init model, else the latest result's.
    var model: String? { startModel ?? initModel ?? resultModel }
    /// The most one more call can cost: a prompt as large as the last, written at the 1 hour rate, plus its output.
    /// Nil when the model is unknown or unpriced.
    var marginUsd: Double? {
        guard let entry = table.entry(for: model) else { return nil }
        let rates = entry.longPrompt.flatMap { lastPrompt > $0.overTokens ? $0.rates : nil } ?? entry.rates
        return Self.cents((lastPrompt * rates.cacheWrite1h + max(maxOutput, Self.minOutputMargin) * rates.output) / 1e6)
    }
    var computable: Bool { sinceMissing == 0 && unpriced.isEmpty }

    // MARK: fold

    mutating func feed(_ lines: [String]) {
        for line in lines { feed(line) }
    }

    mutating func feed(_ line: String) {
        // Cheap byte search first, in the order the node reader tests: most lines are none of the four kinds.
        let kind: Kind
        if line.utf8Contains(anyOf: ["\"type\":\"result\""]) { kind = .result }
        else if line.utf8Contains(anyOf: ["\"message_delta\""]) { kind = .delta }
        else if line.utf8Contains(anyOf: ["\"message_start\""]) { kind = .start }
        else if line.utf8Contains(anyOf: ["\"subtype\":\"init\""]) { kind = .initEvent }
        else if line.utf8Contains(anyOf: ["\"type\":\"helm_cost\""]) { kind = .cost }
        else { return }
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return }
        let type = object["type"] as? String
        let event = object["event"] as? [String: Any]
        switch kind {
        case .result:
            if type == "result" { foldResult(object) }
        case .cost:
            if type == "helm_cost", object["source"] as? String == "failure-grouping",
               let rawModel = object["model"] as? String, !rawModel.isEmpty,
               let usage = object["usage"] as? [String: Any] { foldCost(model: rawModel, usage) }
        case .initEvent:
            if type == "system", object["subtype"] as? String == "init" {
                initModel = PriceTable.modelId(object["model"] as? String) ?? initModel
            }
        case .start:
            if type == "stream_event", event?["type"] as? String == "message_start" {
                startModel = PriceTable.modelId((event?["message"] as? [String: Any])?["model"] as? String) ?? startModel
            }
        case .delta:
            if type == "stream_event", event?["type"] as? String == "message_delta",
               let usage = event?["usage"] as? [String: Any] { foldDelta(usage) }
        }
    }

    private enum Kind { case result, delta, start, initEvent, cost }

    /// A count from a log: anything but a finite number of 0 or more counts as 0, so a bad line cannot lower a figure.
    private static func count(_ value: Any?) -> Double {
        guard let x = value as? Double, x.isFinite, x >= 0 else { return 0 }
        return x
    }

    private static func cents(_ x: Double) -> Double { (x * 1e9).rounded() / 1e9 }

    private mutating func foldResult(_ object: [String: Any]) {
        results += 1
        turnTotals = Usage()
        guard let since = object["model_usage_since_last_result"] as? [String: Any] else { sinceMissing += 1; return }
        for rawId in since.keys.sorted() {
            guard let m = since[rawId] as? [String: Any] else { continue }
            let id = PriceTable.modelId(rawId)
            resultModel = id
            var u = Usage(input: Self.count(m["inputTokens"]), output: Self.count(m["outputTokens"]),
                          read: Self.count(m["cacheReadInputTokens"]), create: Self.count(m["cacheCreationInputTokens"]))
            guard let entry = table.entry(for: id) else {
                if let id { unpriced.insert(id) }
                resultTotals.add(u)
                continue
            }
            if entry.useResultCost, let cost = m["costUSD"] as? Double, cost.isFinite {
                u.usd = cost
            } else {
                let w5Key = "cacheCreationEphemeral5mInputTokens", w1Key = "cacheCreationEphemeral1hInputTokens"
                let split = (m[w5Key] as? Double) != nil || (m[w1Key] as? Double) != nil
                // No split: the cheaper 5 minute rate for all of it.
                u.usd = entry.rates.usd(input: u.input, output: u.output, read: u.read,
                                        write5m: split ? Self.count(m[w5Key]) : u.create,
                                        write1h: split ? Self.count(m[w1Key]) : 0)
            }
            resultTotals.add(u)
        }
    }

    /// A Helm-written cost line (D-15): a model id and token usage, no dollar figure, so it is always priced from the
    /// table. It adds to the results totals only: it is not a result, and it leaves the in-turn estimate, the model and
    /// the prompt size alone.
    private mutating func foldCost(model rawModel: String, _ usage: [String: Any]) {
        let id = PriceTable.modelId(rawModel)
        var u = Usage(input: Self.count(usage["inputTokens"]), output: Self.count(usage["outputTokens"]),
                      read: Self.count(usage["cacheReadInputTokens"]), create: Self.count(usage["cacheCreationInputTokens"]))
        guard let entry = table.entry(for: id) else {
            if let id { unpriced.insert(id) }
            resultTotals.add(u)
            return
        }
        let rates = entry.longPrompt.flatMap { u.input + u.read + u.create > $0.overTokens ? $0.rates : nil } ?? entry.rates
        // A cost line carries no 5 minute / 1 hour split: a real Haiku grouping call was billed 1 hour writes.
        u.usd = rates.usd(input: u.input, output: u.output, read: u.read, write5m: 0, write1h: u.create)
        resultTotals.add(u)
    }

    private mutating func foldDelta(_ usage: [String: Any]) {
        var u = Usage(input: Self.count(usage["input_tokens"]), output: Self.count(usage["output_tokens"]),
                      read: Self.count(usage["cache_read_input_tokens"]), create: Self.count(usage["cache_creation_input_tokens"]))
        let prompt = u.input + u.read + u.create
        lastPrompt = prompt
        maxOutput = max(maxOutput, u.output)
        let id = startModel ?? initModel ?? resultModel
        guard let entry = table.entry(for: id) else {
            if let id { unpriced.insert(id) }
            turnTotals.add(u)
            return
        }
        let rates = entry.longPrompt.flatMap { prompt > $0.overTokens ? $0.rates : nil } ?? entry.rates
        // A delta carries no 5 minute / 1 hour split: its cache writes price at the 1 hour rate, an overcount at worst.
        u.usd = rates.usd(input: u.input, output: u.output, read: u.read, write5m: 0, write1h: u.create)
        turnTotals.add(u)
    }
}

extension PriceTable.Rates {
    /// USD for the given token counts at these per-million rates.
    func usd(input: Double, output: Double, read: Double, write5m: Double, write1h: Double) -> Double {
        (input * self.input + output * self.output + read * cacheRead + write5m * cacheWrite5m + write1h * cacheWrite1h) / 1e6
    }
}
