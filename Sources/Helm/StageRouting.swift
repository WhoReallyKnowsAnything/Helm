import Foundation

/// The session model and effort the board names for a worker (D-09). Stored in app settings, never in
/// `.planning/` or Cadence config. `defaults` is a parameter, so tests never touch `.standard`.
struct StageRouting {
    struct Entry: Equatable {
        var model: String?
        var effort: String?

        /// `dispatch-task.sh` refuses opus with xhigh or max, and starts Opus when no model is named,
        /// so the board refuses to send either pair.
        var refusal: String? {
            guard model == "opus" || model == nil, let effort, effort == "xhigh" || effort == "max" else { return nil }
            return "Opus with effort \(effort) is refused by dispatch. Pick high or lower."
        }
    }

    static let models = ["haiku", "sonnet", "opus"]
    static let efforts = ["low", "medium", "high", "xhigh", "max"]
    /// The stored word for "name nothing".
    static let none = "none"

    /// The "utility" row covers every press but cad-agile, and every config fix (D-05).
    static let utility = "utility"
    static let utilityFallback = Entry(model: "opus", effort: "medium")

    /// The "agile" row is cad-agile's routing. Names nothing by default.
    static let agile = "agile"
    static let agileFallback = Entry(model: nil, effort: nil)

    static func modelKey(_ name: String) -> String { "stageRouting.\(name).model" }
    static func effortKey(_ name: String) -> String { "stageRouting.\(name).effort" }

    let defaults: UserDefaults

    func utilityEntry() -> Entry { entry(named: Self.utility, fallback: Self.utilityFallback) }

    func setUtility(_ entry: Entry) { set(entry, named: Self.utility) }

    func agileEntry() -> Entry { entry(named: Self.agile, fallback: Self.agileFallback) }

    func setAgile(_ entry: Entry) { set(entry, named: Self.agile) }

    private func entry(named name: String, fallback base: Entry) -> Entry {
        // The fallback effort belongs to the fallback model: a stored model with no stored effort names none.
        let effort = defaults.string(forKey: Self.modelKey(name)) == nil ? base.effort : nil
        return Entry(model: read(Self.modelKey(name), base.model), effort: read(Self.effortKey(name), effort))
    }

    private func set(_ entry: Entry, named name: String) {
        defaults.set(entry.model ?? Self.none, forKey: Self.modelKey(name))
        defaults.set(entry.effort ?? Self.none, forKey: Self.effortKey(name))
    }

    private func read(_ key: String, _ fallback: String?) -> String? {
        guard let stored = defaults.string(forKey: key) else { return fallback }
        return stored == Self.none ? nil : stored
    }
}
