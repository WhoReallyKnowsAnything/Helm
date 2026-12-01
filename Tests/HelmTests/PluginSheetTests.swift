import SwiftUI
import Testing
@testable import Helm

@MainActor
struct PluginSheetTests {
    static let list = #"[{"id":"a@m","version":"1.0","scope":"user","enabled":true},"#
        + #"{"id":"b@m","version":"2.1","scope":"project","enabled":false},{"id":"c@m","version":"0.3","scope":"local","enabled":true}]"#
    static let listCall = ["plugin", "list", "--json"]

    private func model(_ fake: FakeCLI) -> PluginModel { PluginModel(runner: fake.runner, cwd: "/tmp/proj", home: "/tmp/home") }

    private func loaded(_ fake: FakeCLI) async -> PluginModel {
        fake.answers[Self.listCall.joined(separator: " ")] = (0, Self.list, "")
        let model = model(fake)
        _ = await model.load()
        return model
    }

    @Test func theParserKeepsOrderScopeAndState() {
        let parsed = PluginModel.parse(Self.list)
        #expect(parsed.failure == nil)
        #expect(parsed.rows.map(\.id) == ["a@m", "b@m", "c@m"])
        #expect(parsed.rows.map(\.scope) == ["user", "project", "local"])
        #expect(parsed.rows.map(\.enabled) == [true, false, true])
    }

    @Test func badTextGivesAReasonOrNoRow() {
        #expect(PluginModel.parse("{}").failure != nil)
        #expect(PluginModel.parse("not json").failure != nil)
        let noId = PluginModel.parse(#"[{"version":"1"}]"#)
        #expect(noId.rows.isEmpty && noId.failure == nil)
    }

    @Test func theVerdictCommandIsTheListCall() throws {
        #expect(try SpikeVerdicts.verdict("plugin").validated)
        #expect(try VerdictFile.command("plugin") == ["claude"] + PluginModel.listArguments)
    }

    @Test func theFirstCallIsTheListAndRunsInTheSessionFolder() async {
        let fake = FakeCLI()
        let model = await loaded(fake)
        #expect(fake.argumentLists == [Self.listCall])
        #expect(fake.calls[0].folder == "/tmp/proj")
        #expect(model.rows?.count == 3)
    }

    @Test func disableRunsTheVerbWithTheRowScopeThenReadsTheListAgain() async throws {
        let fake = FakeCLI()
        let model = await loaded(fake)
        let row = try #require(model.rows?.first)
        #expect(await model.change(.disable, row) == nil)
        #expect(fake.argumentLists == [Self.listCall, ["plugin", "disable", "a@m", "--scope", "user"], Self.listCall])
        #expect(model.note == "Applies to new sessions, or run /reload-plugins")
    }

    @Test func uninstallNeedsASecondPress() async throws {
        let fake = FakeCLI()
        let model = await loaded(fake)
        let row = try #require(model.rows?.first)
        _ = await model.change(.uninstall, row)
        #expect(fake.argumentLists == [Self.listCall] && model.confirming == row.key)
        _ = await model.change(.uninstall, row)
        #expect(fake.argumentLists.dropFirst().first == ["plugin", "uninstall", "a@m", "--scope", "user"])
        #expect(model.confirming == nil)
    }

    @Test func cancelDropsTheConfirmation() async throws {
        let fake = FakeCLI()
        let model = await loaded(fake)
        let row = try #require(model.rows?.first)
        _ = await model.change(.uninstall, row)
        model.cancelUninstall()
        _ = await model.change(.uninstall, row)
        #expect(fake.argumentLists == [Self.listCall])
    }

    @Test func idsAndScopesThatCouldBeFlagsNeverReachTheRunner() async {
        let fake = FakeCLI()
        let model = model(fake)
        for id in ["--all", "a b", "-x", "a;b", "a\n"] {
            for verb in [PluginModel.Verb.enable, .disable, .uninstall] {
                #expect(await model.change(verb, PluginRow(id: id, version: "", scope: "user", enabled: true)) != nil)
            }
        }
        #expect(await model.change(.enable, PluginRow(id: "a@m", version: "", scope: "--all", enabled: true)) != nil)
        #expect(fake.calls.isEmpty)
    }

    @Test func aFailedCallShowsTheLastStderrLine() async throws {
        let fake = FakeCLI()
        let model = await loaded(fake)
        fake.answers["plugin enable b@m --scope project"] = (1, "ignored", "warn\nboom\n")
        let row = try #require(model.rows?[1])
        #expect(await model.change(.enable, row) == "boom")
        #expect(fake.argumentLists.last == ["plugin", "enable", "b@m", "--scope", "project"])
    }

    static let browseCall = ["plugin", "list", "--available", "--json"]
    static let available = #"{"installed":[{"id":"a@m"}],"available":[{"pluginId":"a@m","name":"Alpha","description":"First"},"#
        + #"{"pluginId":"x@m","name":"Xray","description":"Second one"},{"name":"no id"}]}"#

    @Test func theAvailableParserGivesRowsAndMarksTheInstalledOne() {
        let parsed = PluginModel.parseAvailable(Self.available)
        #expect(parsed.rows.map(\.id) == ["a@m", "x@m"])
        #expect(parsed.rows.map(\.installed) == [true, false])
        #expect(parsed.rows[1].name == "Xray" && parsed.rows[1].description == "Second one")
        #expect(PluginModel.parseAvailable("[]").failure != nil)
    }

    @Test func theFilterShowsFiftyAndCountsTheRest() {
        let rows = (0..<120).map { AvailablePlugin(id: "p\($0)@m", name: "Name \($0)", description: "d", installed: false) }
        let all = PluginModel.matching(rows, filter: "")
        #expect(all.shown.count == 50 && all.more == 70)
        let two = PluginModel.matching(rows, filter: "NAME 11")
        #expect(two.shown.count == 11 && two.more == 0)
        let byDescription = PluginModel.matching(rows + [AvailablePlugin(id: "z@m", name: "z", description: "Needle here", installed: false)], filter: "needle")
        #expect(byDescription.shown.map(\.id) == ["z@m"])
        // The id is not searched, only name and description.
        #expect(PluginModel.matching(rows, filter: "p1").shown.isEmpty)
    }

    @Test func openingNeverReadsTheAvailableListAndBrowseReadsItOnce() async {
        let fake = FakeCLI()
        let model = await loaded(fake)
        #expect(!fake.argumentLists.contains(Self.browseCall))
        fake.answers[Self.browseCall.joined(separator: " ")] = (0, Self.available, "")
        #expect(await model.browse() == nil)
        #expect(fake.argumentLists.filter { $0 == Self.browseCall }.count == 1)
        #expect(fake.calls.last?.timeout == 60 && model.available?.count == 2)
    }

    @Test func installRunsUserScopeWithNoYesFlagThenReadsTheInstalledList() async throws {
        let fake = FakeCLI()
        let model = await loaded(fake)
        let plugin = AvailablePlugin(id: "x@m", name: "Xray", description: "", installed: false)
        #expect(await model.install(plugin) == nil)
        #expect(fake.argumentLists.dropFirst().first == ["plugin", "install", "x@m", "--scope", "user"])
        #expect(fake.argumentLists.last == Self.listCall)
        #expect(!fake.argumentLists.contains { $0.contains("-y") || $0.contains("--accept-command") })
    }

    @Test func aRefusedInstallShowsItsTextAndReadsNoList() async {
        let fake = FakeCLI()
        let model = await loaded(fake)
        fake.answers["plugin install x@m --scope user"] = (1, "", "needs approval\n")
        #expect(await model.install(AvailablePlugin(id: "x@m", name: "", description: "", installed: false)) == "needs approval")
        #expect(fake.argumentLists.filter { $0 == Self.listCall }.count == 1)
        #expect(await model.install(AvailablePlugin(id: "--all", name: "", description: "", installed: false)) != nil)
        #expect(fake.argumentLists.filter { $0.first == "plugin" && $0.dropFirst().first == "install" }.count == 1)
    }

    @Test func theBrowseSectionDraws() async throws {
        let fake = FakeCLI()
        let model = await loaded(fake)
        fake.answers[Self.browseCall.joined(separator: " ")] = (0, Self.available, "")
        _ = await model.browse()
        let sheet = PluginSheet(model: model, failure: .constant(nil), progress: .constant(nil))
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.large))) > 1)
    }

    @Test func theSheetDraws() async throws {
        let model = await loaded(FakeCLI())
        let sheet = PluginSheet(model: model, failure: .constant(nil), progress: .constant(nil))
        #expect(RenderSupport.distinctColours(try RenderSupport.render(sheet, .content(width: SheetWidth.large))) > 1)
    }
}
