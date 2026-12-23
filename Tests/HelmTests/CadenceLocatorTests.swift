import Foundation
import Testing
@testable import Helm

@Suite struct CadenceLocatorTests {
    private func makeInstall(_ root: URL, _ name: String, scripts: Bool = true) throws -> String {
        let bin = root.appendingPathComponent("\(name)/cadence-core/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        if scripts {
            for file in ["planning.mjs", "config.mjs", "agile.mjs"] {
                try "".write(to: bin.appendingPathComponent(file), atomically: true, encoding: .utf8)
            }
        }
        return root.appendingPathComponent(name).path
    }

    private func writePlugins(_ file: URL, installPath: String?) throws {
        let entry = installPath.map { #"[{"scope":"user","installPath":"\#($0)"}]"# } ?? "[]"
        try #"{"plugins":{"cadence@cadence":\#(entry)}}"#.write(to: file, atomically: true, encoding: .utf8)
    }

    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("locator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Without `CADENCE_CONVERT=off` a 6.0.1+ read moves the project's settings and deletes .planning/config.json.
    @Test func everyReadRunsWithConversionOff() throws {
        let dir = try temp()
        let script = dir.appendingPathComponent("env.sh").path
        let log = dir.appendingPathComponent("env.txt").path
        try "env | grep '^CADENCE_CONVERT=' >> '\(log)' || echo unset >> '\(log)'".write(toFile: script, atomically: true, encoding: .utf8)
        let scripts = CadenceLocator.Scripts(node: "/bin/sh", planning: script, config: script, agile: script)
        _ = CadenceAgile.run(scripts, project: dir.path)
        _ = CadenceConfig.run(scripts, project: dir.path)
        _ = CadenceConfigCheck.run(scripts, project: dir.path)
        _ = RunRecordSeam.run("render", scripts, project: dir.path, parse: { RunRecordSeam.object($0, name: "render") })
        let lines = try String(contentsOfFile: log, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 5)
        #expect(lines.allSatisfy { $0 == "CADENCE_CONVERT=off" }, "\(lines)")
    }

    @Test func nodeAbsentGivesReasonNamingTheList() throws {
        let dir = try temp()
        let result = CadenceLocator.locate(pluginsFile: dir.path + "/none.json", nodeSearchPath: dir.path)
        guard case .failure(let failure) = result else { Issue.record("expected failure"); return }
        #expect(failure.reason.contains(dir.path))
        #expect(failure.reason.contains("node"))
    }

    @Test func missingEntryGivesReason() throws {
        let dir = try temp()
        let file = dir.appendingPathComponent("p.json")
        try writePlugins(file, installPath: nil)
        guard case .failure(let failure) = CadenceLocator.locate(pluginsFile: file.path) else { Issue.record("expected failure"); return }
        #expect(failure.reason.contains("cadence@cadence"))
    }

    @Test func missingScriptGivesReason() throws {
        let dir = try temp()
        let install = try makeInstall(dir, "a", scripts: false)
        let file = dir.appendingPathComponent("p.json")
        try writePlugins(file, installPath: install)
        guard case .failure(let failure) = CadenceLocator.locate(pluginsFile: file.path) else { Issue.record("expected failure"); return }
        #expect(failure.reason.contains("planning.mjs"))
    }

    @Test func installWithoutAgileGivesReasonNamingIt() throws {
        let dir = try temp()
        let install = try makeInstall(dir, "a")
        try FileManager.default.removeItem(atPath: install + "/cadence-core/bin/agile.mjs")
        let file = dir.appendingPathComponent("p.json")
        try writePlugins(file, installPath: install)
        guard case .failure(let failure) = CadenceLocator.locate(pluginsFile: file.path) else { Issue.record("expected failure"); return }
        #expect(failure.reason.contains("agile.mjs"))
    }

    @Test func editedJsonGivesTheOtherInstallOnTheNextCall() throws {
        let dir = try temp()
        let one = try makeInstall(dir, "one")
        let two = try makeInstall(dir, "two")
        let file = dir.appendingPathComponent("p.json")
        try writePlugins(file, installPath: one)
        let first = try CadenceLocator.locate(pluginsFile: file.path).get()
        try writePlugins(file, installPath: two)
        let second = try CadenceLocator.locate(pluginsFile: file.path).get()
        #expect(first.planning == one + "/cadence-core/bin/planning.mjs")
        #expect(second.planning == two + "/cadence-core/bin/planning.mjs")
        #expect(second.config == two + "/cadence-core/bin/config.mjs")
        #expect(second.agile == two + "/cadence-core/bin/agile.mjs")
        #expect(second.node.hasSuffix("/node"))
    }
}
