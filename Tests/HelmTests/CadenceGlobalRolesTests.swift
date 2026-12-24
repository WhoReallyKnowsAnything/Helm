import Foundation
import Testing
@testable import Helm

/// Runs the installed `config.mjs` against a temp global config, never the real one.
@Suite(.enabled(if: { if case .success = CadenceLocator.locate() { return true } else { return false } }(), "needs node and Cadence"))
struct CadenceGlobalRolesTests {
    private static let start = #"""
    {"roles":{"cad-executor":{"model":"opus","effort":"medium"},"cad-planner":{"model":"sonnet","effort":"xhigh"}},
     "projects":{"/x":{"roles":{"cad-executor":{"model":"haiku"}}}}}
    """#

    private func temp(_ text: String? = start) throws -> CadenceGlobalRoles {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("config.json")
        try text?.write(to: file, atomically: true, encoding: .utf8)
        return CadenceGlobalRoles(path: file.path)
    }

    private func json(_ store: CadenceGlobalRoles) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: store.path))) as? NSDictionary)
    }

    @Test func readsOnlyWhatTheGlobalLayerHolds() throws {
        let roles = try temp().read().get()
        #expect(roles["cad-executor"] == .init(model: "opus", effort: "medium"))
        #expect(roles["cad-verifier"] == .init(model: nil, effort: nil))
    }

    @Test func writesOneKeyAndKeepsTheRest() throws {
        let store = try temp()
        #expect(store.write("cad-executor", .effort, "low") == nil)
        let expected = Self.start.replacingOccurrences(of: #""medium""#, with: #""low""#)
        #expect(try json(store) == JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSDictionary)
    }

    @Test func clearingRemovesTheKey() throws {
        let store = try temp()
        #expect(store.write("cad-executor", .model, nil) == nil)
        let roles = try #require(try json(store)["roles"] as? [String: [String: String]])
        #expect(roles["cad-executor"] == ["effort": "medium"])
    }

    @Test(arguments: [("cad-executor", CadenceGlobalRoles.Field.effort, "xhigh"), ("cad-executor", .effort, "max"), ("cad-planner", .model, "opus"), ("cad-planner", .model, "claude-opus-5-6")])
    func refusesOpusAboveHigh(agent: String, field: CadenceGlobalRoles.Field, value: String) throws {
        let store = try temp()
        #expect(store.write(agent, field, value)?.contains("refused") == true)
        #expect(try String(contentsOfFile: store.path, encoding: .utf8) == Self.start)
    }

    @Test func aRoleWithNoModelTakesAnyEffort() throws {
        #expect(try temp().write("cad-verifier", .effort, "xhigh") == nil)
    }

    @Test func aFailedWriteGivesAReasonAndKeepsTheFile() throws {
        let store = try temp("not json")
        #expect(store.write("cad-executor", .model, "haiku") != nil)
        #expect(try String(contentsOfFile: store.path, encoding: .utf8) == "not json")
        guard case .failure = store.read() else { Issue.record("expected a read failure"); return }
    }

    @Test func aMissingConfigOrCadenceGivesAReason() throws {
        var store = try temp(nil)
        guard case .failure(let failure) = store.read() else { Issue.record("expected a read failure"); return }
        #expect(failure.reason.contains(store.path))
        store.pluginsFile = store.path + ".none"
        #expect(store.write("cad-executor", .model, "haiku") != nil)
        #expect(!FileManager.default.fileExists(atPath: store.path))
    }
}
