import Foundation
import Testing
@testable import Helm

@Suite struct OptionalIntegrationsTests {
    /// A temporary home with every integration installed; each test breaks only what it needs.
    private struct Fixture {
        let root: URL
        var plugins: String { root.path + "/plugins.json" }
        var nodeFolder: String { root.path + "/bin" }
        var ergo: String { root.path + "/ergo.sh" }
        var agents: String { root.path + "/LaunchAgents" }
        var plist: String { agents + "/" + OptionalIntegrations.sleepAgentLabel + ".plist" }

        init() throws {
            let fm = FileManager.default
            root = fm.temporaryDirectory.appendingPathComponent("integrations-\(UUID().uuidString)")
            let install = root.appendingPathComponent("cadence")
            let bin = install.appendingPathComponent("cadence-core/bin")
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            for file in ["planning.mjs", "config.mjs", "agile.mjs"] {
                try "".write(to: bin.appendingPathComponent(file), atomically: true, encoding: .utf8)
            }
            try #"{"plugins":{"cadence@cadence":[{"installPath":"\#(install.path)"}]}}"#
                .write(toFile: plugins, atomically: true, encoding: .utf8)
            try fm.createDirectory(atPath: nodeFolder, withIntermediateDirectories: true)
            try "#!/bin/sh\n".write(toFile: nodeFolder + "/node", atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: nodeFolder + "/node")
            try "#!/bin/zsh\n".write(toFile: ergo, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ergo)
            try fm.createDirectory(atPath: agents, withIntermediateDirectories: true)
            try "<plist/>".write(toFile: plist, atomically: true, encoding: .utf8)
        }

        func check(nodeSearchPath: String? = nil) -> OptionalIntegrations.Status {
            OptionalIntegrations.check(
                pluginsFile: plugins, nodeSearchPath: nodeSearchPath ?? nodeFolder,
                ergoScript: ergo, launchAgentsFolder: agents)
        }
    }

    @Test func everythingInstalledReadsPresentWithNoReasons() throws {
        let status = try Fixture().check()
        #expect(status.cadence == .init(present: true, reason: nil))
        #expect(status.ergo == .init(present: true, reason: nil))
        #expect(status.sleepAgent == .init(present: true, reason: nil))
    }

    @Test func everythingMissingReadsAbsentWithThreeReasons() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: empty, withIntermediateDirectories: true)
        let status = OptionalIntegrations.check(
            pluginsFile: empty + "/none.json", nodeSearchPath: empty,
            ergoScript: empty + "/ergo.sh", launchAgentsFolder: empty)
        for flag in [status.cadence, status.ergo, status.sleepAgent] {
            #expect(!flag.present)
            #expect(!(flag.reason ?? "").isEmpty)
        }
        #expect(!status.showsWorkflow)
    }

    @Test func eachFlagChangesAloneWithItsOwnFixture() throws {
        let fm = FileManager.default
        let f = try Fixture()
        try fm.removeItem(atPath: f.plugins)
        var s = f.check()
        #expect(!s.cadence.present && s.ergo.present && s.sleepAgent.present)
        let g = try Fixture()
        try fm.removeItem(atPath: g.ergo)
        s = g.check()
        #expect(s.cadence.present && !s.ergo.present && s.sleepAgent.present)
        #expect(s.ergo.reason?.contains(g.ergo) == true)
        let h = try Fixture()
        try fm.removeItem(atPath: h.plist)
        s = h.check()
        #expect(s.cadence.present && s.ergo.present && !s.sleepAgent.present)
        #expect(s.sleepAgent.reason?.contains(h.plist) == true)
    }

    @Test func emptyNodeSearchPathReadsCadenceMissing() throws {
        let f = try Fixture()
        let empty = f.root.path + "/no-node"
        try FileManager.default.createDirectory(atPath: empty, withIntermediateDirectories: true)
        let s = f.check(nodeSearchPath: empty)
        #expect(!s.cadence.present)
        #expect(s.cadence.reason?.contains("node") == true)
        #expect(s.ergo.present && s.sleepAgent.present)
    }

    @Test func aNonExecutableErgoScriptReadsMissing() throws {
        let f = try Fixture()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.ergo)
        #expect(!f.check().ergo.present)
    }

    @Test func aDirectoryNamedLikeThePlistReadsSleepAgentMissing() throws {
        let f = try Fixture()
        try FileManager.default.removeItem(atPath: f.plist)
        try FileManager.default.createDirectory(atPath: f.plist, withIntermediateDirectories: true)
        #expect(!f.check().sleepAgent.present)
    }

    @Test func isInstalledAgreesWithStartOnMissingAndNonExecutable() throws {
        let f = try Fixture()
        let plain = f.root.path + "/plain.sh"
        try "#!/bin/zsh\ntouch \(plain).ran\n".write(toFile: plain, atomically: true, encoding: .utf8)
        for script in [f.root.path + "/missing.sh", plain] {
            #expect(!ErgoProxyLauncher.isInstalled(script: script))
            #expect(!ErgoProxyLauncher.start(script: script))
        }
        #expect(!FileManager.default.fileExists(atPath: plain + ".ran"))
        #expect(ErgoProxyLauncher.isInstalled(script: f.ergo))
    }

    @Test func showsWorkflowFollowsTheCadenceFlag() {
        let on = OptionalIntegrations.Flag(present: true, reason: nil)
        let off = OptionalIntegrations.Flag(present: false, reason: "x")
        #expect(OptionalIntegrations.Status(cadence: on, ergo: off, sleepAgent: off).showsWorkflow)
        #expect(!OptionalIntegrations.Status(cadence: off, ergo: on, sleepAgent: on).showsWorkflow)
    }
}
