import Foundation

/// The price table (D-17): `orchestration/price-table.json`, the one price list the node scripts read too.
/// A model it lacks has no entry, so the spend fold calls it unpriced ("not computable"), never zero.
struct PriceTable: Equatable {
    /// USD per million tokens.
    struct Rates: Equatable {
        var input: Double
        var output: Double
        var cacheRead: Double
        var cacheWrite5m: Double
        var cacheWrite1h: Double
    }

    /// Rates that replace the base ones for a call whose prompt is longer than `overTokens`.
    struct LongPrompt: Equatable {
        var overTokens: Double
        var rates: Rates
    }

    struct Entry: Equatable {
        var rates: Rates
        /// True when the result's own `costUSD` can be trusted (Anthropic models); false for gateway models like Ergo.
        var useResultCost: Bool
        var longPrompt: LongPrompt?
    }

    let models: [String: Entry]

    /// The table loaded once from the orchestrator checkout.
    static let shared = PriceTable(path: OrchestratorPaths.priceTablePath)

    init(models: [String: Entry] = [:]) { self.models = models }

    /// A missing or broken file gives a table with no models, so every model is unpriced and nothing crashes.
    /// An entry with a missing or negative rate is dropped alone: it cannot price a call.
    init(path: String) {
        guard let data = FileManager.default.contents(atPath: path),
              let file = try? JSONDecoder().decode(File.self, from: data) else { self.init(); return }
        self.init(models: file.models.compactMapValues { $0.value?.entry })
    }

    /// The entry for `model`, with a trailing `[...]` suffix (`claude-sonnet-5-5[1m]`) dropped. Any other difference misses.
    func entry(for model: String?) -> Entry? {
        Self.modelId(model).flatMap { models[$0] }
    }

    /// `claude-sonnet-5-5[1m]` is priced as `claude-sonnet-5-5`. Nil for nil or an empty id.
    static func modelId(_ model: String?) -> String? {
        guard var id = model, !id.isEmpty else { return nil }
        if id.hasSuffix("]"), let open = id.lastIndex(of: "["), !id[id.index(after: open)...].dropLast().contains("]") {
            id = String(id[..<open])
        }
        return id.isEmpty ? nil : id
    }

    // MARK: file shape

    private struct File: Decodable { let models: [String: Lossy<RawEntry>] }

    /// Decodes to nil instead of failing, so one bad entry does not take the table down.
    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    private struct RawRates: Decodable {
        let input, output, cacheRead, cacheWrite5m, cacheWrite1h: Double
        var rates: Rates? {
            let all = [input, output, cacheRead, cacheWrite5m, cacheWrite1h]
            guard all.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
            return Rates(input: input, output: output, cacheRead: cacheRead, cacheWrite5m: cacheWrite5m, cacheWrite1h: cacheWrite1h)
        }
    }

    private struct RawLongPrompt: Decodable {
        let overTokens: Double
        let input, output, cacheRead, cacheWrite5m, cacheWrite1h: Double
    }

    private struct RawEntry: Decodable {
        let input, output, cacheRead, cacheWrite5m, cacheWrite1h: Double
        let useResultCost: Bool
        let longPrompt: Lossy<RawLongPrompt>?

        var entry: Entry? {
            guard let rates = RawRates(input: input, output: output, cacheRead: cacheRead,
                                       cacheWrite5m: cacheWrite5m, cacheWrite1h: cacheWrite1h).rates else { return nil }
            let long = longPrompt?.value.flatMap { raw -> LongPrompt? in
                guard raw.overTokens.isFinite,
                      let r = RawRates(input: raw.input, output: raw.output, cacheRead: raw.cacheRead,
                                       cacheWrite5m: raw.cacheWrite5m, cacheWrite1h: raw.cacheWrite1h).rates else { return nil }
                return LongPrompt(overTokens: raw.overTokens, rates: r)
            }
            return Entry(rates: rates, useResultCost: useResultCost, longPrompt: long)
        }
    }
}
