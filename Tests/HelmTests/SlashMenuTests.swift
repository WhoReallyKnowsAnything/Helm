import Foundation
import Testing
@testable import Helm

struct SlashMenuTests {
    /// The init event recorded in the fixtures.
    private func recorded() throws -> (commands: [String], skills: [String]) {
        let line = try #require(try ConversationFixtures.lines("text-turn").first { $0.contains(#""subtype":"init""#) })
        let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        return (object["slash_commands"] as? [String] ?? [], object["skills"] as? [String] ?? [])
    }

    @Test func aBareSlashListsTheAllowedBuiltInsSkillsAndPluginCommands() throws {
        let init_ = try recorded()
        let names = SlashMenu.entries(slashCommands: init_.commands, text: "/")
        #expect(names.contains("config") && names.contains("mcp"))
        // The bare list is capped at 50 and sorted, so later names are checked by their own prefix.
        for name in ["permissions", "resume", "context", "model", "effort", "compact", "review"] {
            #expect(SlashMenu.entries(slashCommands: init_.commands, text: "/" + name).contains(name), "\(name)")
        }
        // The bare list is capped at 50, so names late in the sort are checked by their own prefix.
        for name in ["superpowers:brainstorm", "deploy-check"] {
            #expect(SlashMenu.entries(slashCommands: init_.commands, text: "/" + name).contains(name))
        }
    }

    @Test func mcpPromptsAndFormerlyHiddenBuiltInsAppear() {
        let cmds = ["clear", "usage", "recap", "init", "mcp__srv__prompt", "doctor", "vim", "color"]
        let names = SlashMenu.entries(slashCommands: cmds, terminalCommands: ["doctor", "color"], text: "/")
        // The bare list is capped at 50 and sorted, so late names are checked by their own prefix.
        #expect(names.contains("clear"))
        for name in ["recap", "init", "mcp__srv__prompt"] {
            #expect(SlashMenu.entries(slashCommands: cmds, terminalCommands: ["doctor", "color"], text: "/\(name)").contains(name))
        }
        // `doctor` is a Native sheet (plan 6), so it beats init's terminal list too.
        #expect(SlashMenu.entries(slashCommands: cmds, terminalCommands: ["doctor", "color"], text: "/doctor").contains("doctor"))
        // Table names beat init's terminal list (plan 4), so a routed `color` stays in the menu.
        #expect(names.contains("color"))
        for name in ["usage", "vim"] {
            #expect(SlashMenu.entries(slashCommands: cmds, terminalCommands: ["doctor", "color"], text: "/\(name)").contains(name))
        }
    }

    @Test func aPrefixFiltersAndKeepsConfig() throws {
        let init_ = try recorded()
        let names = SlashMenu.entries(slashCommands: init_.commands, text: "/con")
        // `remote-control` holds "con" mid-name, so it follows the prefix matches.
        #expect(names == ["config", "context", "continue", "remote-control"])
    }

    @Test func prefixMatchesComeBeforeContainsMatches() {
        let names = SlashMenu.entries(slashCommands: ["a:ctx", "context", "compact"], text: "/ctx")
        #expect(names == ["a:ctx"])
        #expect(SlashMenu.entries(slashCommands: ["a:con", "context"], text: "/con") == ["config", "context", "continue", "a:con", "remote-control"])
    }

    @Test func plainTextAndTextWithASpaceOpenNoMenu() throws {
        let init_ = try recorded()
        #expect(SlashMenu.entries(slashCommands: init_.commands, text: "hello").isEmpty)
        #expect(SlashMenu.entries(slashCommands: init_.commands, text: "/context run").isEmpty)
    }

    @Test func anEmptyInitGivesTheNativeAndRoutedCommands() {
        let expected = Set(SlashMenu.Native.allCases.map(\.rawValue)).union(SlashMenu.routes.keys)
        // The table plus the native sheets pass the 50 cap, so the bare list is a capped subset; each name is found by its own prefix.
        let names = SlashMenu.entries(slashCommands: [], text: "/")
        #expect(names.count == min(SlashMenu.maxEntries, expected.count) && Set(names).isSubset(of: expected))
        for name in expected { #expect(SlashMenu.entries(slashCommands: [], text: "/" + name).contains(name), "\(name)") }
        #expect(names.contains("cost") && names.contains("mcp"))
    }

    @Test func theListIsCappedAt50() {
        let many = (0..<221).map { "plugin:cmd\($0)" }
        #expect(SlashMenu.entries(slashCommands: many, text: "/").count == 50)
    }

    @Test func pickingReplacesWhatWasTyped() {
        #expect(SlashMenu.pick("context") == "/context ")
    }

    @Test func theFourNativeCommandsOpenTheirSheet() {
        #expect(SlashMenu.action(for: "/mcp") == .native(.mcp))
        #expect(SlashMenu.action(for: "/mcp ") == .native(.mcp))
        #expect(SlashMenu.action(for: "/MCP") == .native(.mcp))
        #expect(SlashMenu.action(for: "/permissions") == .native(.permissions))
        #expect(SlashMenu.action(for: "/resume") == .native(.resume))
        #expect(SlashMenu.action(for: "/config extra words") == .native(.config))
        #expect(SlashMenu.action(for: "/login") == .native(.login))
        #expect(SlashMenu.action(for: "/logout") == .native(.logout))
        #expect(SlashMenu.action(for: "/status") == .native(.status))
    }

    @Test func interactiveOnlyCommandsGiveTheNote() {
        #expect(SlashMenu.action(for: "/output-style-new") == .note("/output-style-new is not available in headless sessions"))
        #expect(SlashMenu.action(for: "/vim") == .note("/vim was removed from Claude Code; Helm's prompt box has no Vim mode"))
        #expect(SlashMenu.action(for: "/doctor") == .native(.doctor))
        #expect(SlashMenu.action(for: "/doctor", terminalCommands: ["doctor"]) == .native(.doctor))
    }

    @Test func commandsThatBreakHeadlessGiveTheNoteAndStayOutOfTheMenu() {
        for name in ["heapdump", "usage-credits", "extra-usage", "design-consent", "design-revoke"] {
            #expect(SlashMenu.action(for: "/\(name)") == .note("/\(name) is not available in headless sessions"))
            #expect(!SlashMenu.entries(slashCommands: [name], text: "/").contains(name))
        }
    }

    @Test func everythingElseSends() {
        for text in ["/agents", "/clear", "/rename x", "hello", "", "/"] { #expect(SlashMenu.action(for: text) == .send) }
    }

    @Test func movingClampsAtBothEnds() {
        #expect(SlashMenu.move(0, by: -1, count: 3) == 0)
        #expect(SlashMenu.move(0, by: 1, count: 3) == 1)
        #expect(SlashMenu.move(2, by: 1, count: 3) == 2)
        #expect(SlashMenu.move(0, by: 1, count: 0) == 0)
    }

    @Test func theHighlightedEntryIsClampedWhenTheListShrinks() {
        #expect(SlashMenu.highlighted(["a", "b", "c"], index: 1) == "b")
        #expect(SlashMenu.highlighted(["a"], index: 2) == "a")
        #expect(SlashMenu.highlighted([], index: 0) == nil)
    }
}
