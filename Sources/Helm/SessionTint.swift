import SwiftUI

/// `/color` (D-43): one session's accent tint, kept per out-log path in `UserDefaults` because the host rebuilds `Live` on every node
/// switch. `defaults` is a parameter, so tests never touch `.standard`.
struct SessionTint {
    let defaults: UserDefaults

    private static func key(_ path: String) -> String { "sessionTint:" + path }

    func choice(for path: String) -> AccentChoice? {
        defaults.string(forKey: Self.key(path)).flatMap(AccentChoice.init(rawValue:))
    }

    func set(_ choice: AccentChoice?, for path: String) {
        if let choice { defaults.set(choice.rawValue, forKey: Self.key(path)) } else { defaults.removeObject(forKey: Self.key(path)) }
    }

    /// What `/color <argument>` does: nil in the first slot means the argument was not a valid name.
    static func parse(_ argument: String) -> (choice: AccentChoice?, valid: Bool) {
        let name = argument.trimmingCharacters(in: .whitespaces).lowercased()
        if name == "default" { return (nil, true) }
        if let choice = AccentChoice(rawValue: name) { return (choice, true) }
        return (nil, false)
    }

    static var names: String { (AccentChoice.allCases.map(\.rawValue) + ["default"]).joined(separator: ", ") }
}

private struct TintModifier: ViewModifier {
    let choice: AccentChoice?
    @Environment(\.kitAccent) private var inherited

    func body(content: Content) -> some View {
        content.environment(\.kitAccent, choice.map(Ink.swatch(for:)) ?? inherited)
    }
}

extension View {
    /// Replaces the accent for this view and everything under it, sheets included; nil keeps the inherited one.
    func sessionTint(_ choice: AccentChoice?) -> some View { modifier(TintModifier(choice: choice)) }
}
