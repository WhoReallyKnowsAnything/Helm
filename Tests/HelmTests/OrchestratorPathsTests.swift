import Foundation
import Testing
@testable import Helm

@Suite struct OrchestratorPathsTests {
    @Test func tmuxPathIsAbsoluteAndExecutable() throws {
        let tmux = try #require(OrchestratorPaths.tmuxPath())
        #expect(tmux.hasPrefix("/"))
        #expect(FileManager.default.isExecutableFile(atPath: tmux))
    }


    @Test func nodePathFollowsTheGivenListOrder() throws {
        let node = try #require(OrchestratorPaths.nodePath())
        #expect(node.hasPrefix("/"))
        #expect(FileManager.default.isExecutableFile(atPath: node))
        #expect(OrchestratorPaths.nodePath(searchPath: "/nonexistent-dir") == nil)
    }

    @Test func bundledAppUsesTheApplicationSupportCopy() throws {
        let res = FileManager.default.temporaryDirectory.appendingPathComponent("res-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: res.appendingPathComponent("orchestration"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: res) }
        let support = URL(fileURLWithPath: "/tmp/fake-support")
        #expect(OrchestratorPaths.orchestratorRoot(bundleResourceURL: res, applicationSupport: support) == "/tmp/fake-support/Helm")
    }

    @Test func unbundledRunUsesTheRepoCheckout() {
        let root = OrchestratorPaths.orchestratorRoot(bundleResourceURL: nil, applicationSupport: URL(fileURLWithPath: "/tmp/fake-support"))
        #expect(FileManager.default.fileExists(atPath: root + "/orchestration/lib/tmux-session.sh"))
    }

    @Test func priceTableExists() {
        #expect(OrchestratorPaths.priceTablePath.hasSuffix("/orchestration/price-table.json"))
        #expect(FileManager.default.fileExists(atPath: OrchestratorPaths.priceTablePath))
    }

    @Test func libraryFileExists() {
        #expect(FileManager.default.fileExists(atPath: OrchestratorPaths.orchestratorRepo + "/orchestration/lib/tmux-session.sh"))
    }
}
