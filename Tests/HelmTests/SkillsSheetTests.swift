import SwiftUI
import Testing
@testable import Helm

@MainActor
struct SkillsSheetTests {
    private func temp() throws -> String {
        let path = NSTemporaryDirectory() + "skills-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    private func skill(_ root: String, dir: String, _ text: String) throws {
        let folder = root + "/.claude/skills/" + dir
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try text.write(toFile: folder + "/SKILL.md", atomically: true, encoding: .utf8)
    }

    @Test func frontmatterReadsSingleLineValuesAndTheFirstLineOfAFoldedOne() {
        let plain = SkillsSheet.frontmatter("---\nname: a\ndescription: \"Does a\"\n---\nbody\ndescription: no")
        #expect(plain.name == "a" && plain.description == "Does a")
        let folded = SkillsSheet.frontmatter("---\nname: b\ndescription: >\n  First line\n  second\n---\n")
        #expect(folded.description == "First line")
        #expect(SkillsSheet.frontmatter("no frontmatter").name == nil)
        #expect(SkillsSheet.frontmatter("---\nname: unterminated").name == nil)
    }

    @Test func initNamesGetFileDescriptionsAndSources() throws {
        let home = try temp(), cwd = try temp()
        defer { try? FileManager.default.removeItem(atPath: home); try? FileManager.default.removeItem(atPath: cwd) }
        try skill(home, dir: "a", "---\ndescription: Does a\n---\n")
        try skill(cwd, dir: "folder-x", "---\nname: c\ndescription: Does c\n---\n")
        let rows = SkillsSheet.rows(initNames: ["a", "b", "c"], cwd: cwd, home: home)
        #expect(rows == [SkillRow(name: "a", description: "Does a", source: "user"),
                         SkillRow(name: "b", description: "", source: "session"),
                         SkillRow(name: "c", description: "Does c", source: "project")])
    }

    @Test func emptyInitGivesTheFilesAloneAndTheMetaLineIsTheRecordedOne() throws {
        let home = try temp()
        defer { try? FileManager.default.removeItem(atPath: home) }
        try skill(home, dir: "only", "---\ndescription: Just me\n---\n")
        #expect(SkillsSheet.rows(initNames: [], cwd: "", home: home) == [SkillRow(name: "only", description: "Just me", source: "user")])
        #expect(SkillsSheet.filesOnlyLine == "From files. The session lists its own after the first message.")
    }

    @Test func theFilterNarrowsByNameAndDescription() {
        let rows = [SkillRow(name: "a", description: "Does a", source: "user"), SkillRow(name: "b", description: "", source: "session")]
        #expect(SkillsSheet.filtered(rows, by: "does").map(\.name) == ["a"])
        #expect(SkillsSheet.filtered(rows, by: "B").map(\.name) == ["b"])
        #expect(SkillsSheet.filtered(rows, by: "").count == 2)
    }

    @Test func aValidatedVerdictAddsTheSessionsExtraNamesAndAnInvalidatedOneNeverAsks() async throws {
        #expect(try SpikeVerdicts.verdict("skills").validated)
        let home = try temp()
        defer { try? FileManager.default.removeItem(atPath: home) }
        var asked: [String] = []
        // The recorded body is `{"skills":[]}`; the entry shape is unrecorded, so names and {name} objects are both read.
        let body = #"{"skills":["a",{"name":"extra"},{"name":"b"}]}"#
        let rows = await SkillsSheet.load(initNames: ["a"], cwd: "", home: home, asks: true, query: { asked.append($0); return body })
        #expect(asked == ["get_skills_dialog"])
        #expect(rows.map(\.name) == ["a", "extra", "b"])
        let nil_ = await SkillsSheet.load(initNames: ["a"], cwd: "", home: home, asks: true, query: { _ in nil })
        #expect(nil_.map(\.name) == ["a"])
        var calls = 0
        _ = await SkillsSheet.load(initNames: ["a"], cwd: "", home: home, asks: false, query: { _ in calls += 1; return nil })
        #expect(calls == 0)
        #expect(SkillsSheet.sessionNames(#"{"skills":[]}"#).isEmpty)
    }

    @Test func theSheetDraws() throws {
        let rows = [SkillRow(name: "a", description: "Does a", source: "user"), SkillRow(name: "b", description: "", source: "session")]
        let sheet = SkillsSheet(initNames: ["a", "b"], cwd: "", home: "/nonexistent", asksSession: false, query: { _ in nil },
                                progress: .constant(nil), rows: rows)
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.large))) > 1)
    }
}
