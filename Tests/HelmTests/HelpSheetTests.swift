import SwiftUI
import Testing
@testable import Helm

@MainActor
struct HelpSheetTests {
    @Test func rowsCarryTableSummariesAndInitNamesOnceEach() throws {
        let rows = HelpSheet.rows(slashCommands: ["clear", "usage", "cost"])
        let cost = try #require(rows.first { $0.name == "cost" })
        #expect(cost.detail == SlashMenu.routes["cost"]?.summary)
        let clear = try #require(rows.first { $0.name == "clear" })
        #expect(clear.detail == "sent to Claude as typed")
        #expect(Set(rows.map(\.name)).count == rows.count)
        #expect(rows.map(\.name) == rows.map(\.name).sorted())
        for name in SlashMenu.routes.keys { #expect(rows.contains { $0.name == name }, "\(name)") }
        for native in SlashMenu.Native.allCases { #expect(rows.contains { $0.name == native.rawValue }, "\(native)") }
        #expect(rows.first { $0.name == "heapdump" }?.detail == "not available in headless sessions")
    }

    @Test func theFilterMatchesNameOrDetail() {
        let rows = HelpSheet.rows(slashCommands: ["clear"])
        #expect(HelpSheet.filtered(rows, by: "  CLEA ").map(\.name) == ["clear"])
        #expect(HelpSheet.filtered(rows, by: "").count == rows.count)
        #expect(HelpSheet.filtered(rows, by: "zzzz").isEmpty)
    }

    @Test func helpOpensTheSheetAndItDraws() throws {
        #expect(SlashMenu.action(for: "/help") == .native(.help))
        let rep = try RenderSupport.render(HelpSheet(slashCommands: ["clear"]), .content(width: SheetWidth.medium))
        #expect(RenderSupport.distinctColours(rep) > 1)
    }
}
