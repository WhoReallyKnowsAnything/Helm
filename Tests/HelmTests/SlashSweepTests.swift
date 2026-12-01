import Foundation
import Testing
@testable import Helm

/// AC1 (plan 11): every INVENTORY.md name routes to its own form. The names come from `Fixtures/inventory-names.json`;
/// `test/test-inventory-coverage.sh` proves that file equals INVENTORY.md, so this sweep cannot drift from the inventory.
@MainActor
struct SlashSweepTests {
    private struct Row {
        let number: Int
        let names: [String]
        let form: String
    }

    private static let phrase = "not available in headless sessions"
    private static let terminalSets: [[String]] = [[], ["doctor", "color", "focus", "reload-plugins"]]

    private func fixture() throws -> (rows: [Row], noteOnly: [String]) {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/inventory-names.json")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let table = try #require(root["rows"] as? [String: [String: Any]])
        let rows = try table.map { key, value in
            Row(number: try #require(Int(key)), names: try #require(value["names"] as? [String]), form: try #require(value["form"] as? String))
        }.sorted { $0.number < $1.number }
        return (rows, (root["headless"] as? [String] ?? []) + (root["alsoNoteOnly"] as? [String] ?? []))
    }

    /// The form word of an action: the enum case label, mapped to the fixture's vocabulary. A case a later plan adds is unmapped, so it fails.
    private func form(_ action: SlashMenu.Action) -> String {
        switch Mirror(reflecting: action).children.first?.label ?? String(describing: action) {
        case "native": return "sheet"
        case "note": return "note"
        case "send", "rewrite": return "send"
        case "open", "app": return "action"
        case let other: return "unmapped:\(other)"
        }
    }

    /// A row's verdict fell when any of its names is recorded invalidated; plan 11 task 3 covers those rows.
    private func isInvalidated(_ row: Row, _ verdicts: [String: SpikeVerdicts.Verdict]) -> Bool {
        row.names.contains { verdicts[$0].map { !$0.validated } ?? false }
    }

    @Test func noInventoryNameShowsTheGenericHeadlessNote() throws {
        for row in try fixture().rows {
            for name in row.names {
                #expect(!SlashMenu.noteOnly.contains(name), "\(name) is still in noteOnly")
                #expect(SlashMenu.Native(rawValue: name) != nil || SlashMenu.routes[name] != nil, "\(name) falls through to the generic path")
                for terminal in Self.terminalSets {
                    for slash in [[], [name]] {
                        for text in ["/\(name)", "/\(name) x"] {
                            let action = SlashMenu.action(for: text, terminalCommands: terminal, slashCommands: slash)
                            #expect(!form(action).hasPrefix("unmapped"), "\(text): \(form(action))")
                            if case .note(let note) = action { #expect(!note.contains(Self.phrase), "\(text) shows the generic note \(note)") }
                        }
                    }
                }
            }
        }
    }

    @Test func everyRowWhoseVerdictStandsTakesItsForm() throws {
        let verdicts = try SpikeVerdicts.load()
        for row in try fixture().rows where !isInvalidated(row, verdicts) {
            let allowed: Set<String>
            switch (row.number, row.form) {
            case (25, _): allowed = ["action", "note"]  // passes: open the URL, or a note when not eligible (D-30)
            case (_, "card"): allowed = ["action"]  // the inline card starts through an app action
            case (_, "spike"): allowed = ["send", "action", "note"]
            default: allowed = [row.form]
            }
            for name in row.names {
                let word = form(SlashMenu.action(for: "/\(name)", slashCommands: [name]))
                #expect(allowed.contains(word), "row \(row.number) /\(name): \(word), want \(allowed)")
            }
        }
    }

    @Test func theHeadlessNamesAndOutputStyleNewKeepTheirNote() throws {
        let names = try fixture().noteOnly
        #expect(names.count == 6)
        for name in names {
            #expect(SlashMenu.noteOnly.contains(name))
            #expect(SlashMenu.action(for: "/\(name)") == .note("/\(name) is not available in headless sessions"))
        }
    }

    @Test func noteOnlyHoldsNoInventoryName() throws {
        let inventory = Set(try fixture().rows.flatMap(\.names))
        #expect(inventory.isDisjoint(with: SlashMenu.noteOnly), "\(inventory.intersection(SlashMenu.noteOnly))")
    }

    @Test func everyNameIsInTheMenuAndAGatedRowNamesNoHeadlessReasonWhenOff() throws {
        for row in try fixture().rows {
            for name in row.names {
                #expect(SlashMenu.entries(slashCommands: [], terminalCommands: [], text: "/\(name)").contains(name), "\(name) missing from the menu")
                #expect(SlashMenu.pick(name) == "/\(name) ")
                if (12...19).contains(row.number) {
                    guard case .note(let note) = SlashMenu.action(for: "/\(name)", slashCommands: []) else {
                        Issue.record("\(name) off in this session is not a note")
                        continue
                    }
                    #expect(!note.contains("headless"), "\(name): \(note)")
                }
            }
        }
    }
}
