import Foundation
import Testing
@testable import Helm

@Suite struct CadenceAgileTests {
    private func project(state: String?) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agile-\(UUID().uuidString)")
        let records = dir.appendingPathComponent(".planning/records")
        try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
        if let state { try state.write(to: records.appendingPathComponent("state.json"), atomically: true, encoding: .utf8) }
        return dir.path
    }

    @Test func detectionReadsThePathMarker() throws {
        #expect(CadenceAgile.isAgile(project: try project(state: #"{"layout":2,"path":"agile"}"#)))
        #expect(!CadenceAgile.isAgile(project: try project(state: #"{"layout":2}"#)))
        #expect(!CadenceAgile.isAgile(project: try project(state: nil)))
        #expect(!CadenceAgile.isAgile(project: try project(state: "not json")))
        #expect(!CadenceAgile.isAgile(project: try project(state: #"{"path":"old"}"#)))
    }

    @Test func parsesNullRelease() throws {
        let value = try CadenceAgile.parse(#"{"ok":true,"release":null,"next":null}"#).get()
        #expect(value.release == nil && value.next == nil)
        #expect(value.display == ["no release open"])
    }

    @Test func parsesRefineStep() throws {
        let value = try CadenceAgile.parse(
            #"{"ok":true,"release":"Alpha","next":{"id":"E-01","name":"First epic","status":"backlog","step":"refine"}}"#).get()
        #expect(value.release == "Alpha")
        #expect(value.next?.step == "refine")
        #expect(value.display == ["Alpha", "E-01 First epic", "refine"])
    }

    @Test func parsesBuildStepWithStory() throws {
        let value = try CadenceAgile.parse(
            #"{"ok":true,"release":"Alpha","next":{"id":"E-01","name":"First epic","status":"active","step":"build","story":{"id":"S-02","title":"Do it","size":"S","status":"ready"}}}"#).get()
        #expect(value.next?.storyId == "S-02")
        #expect(value.display == ["Alpha", "S-02 Do it", "build"])
    }

    @Test func parsesCloseStepWithNoId() throws {
        let value = try CadenceAgile.parse(
            #"{"ok":true,"release":"Alpha","next":{"step":"close","requirements":["R-1"]},"closing":true}"#).get()
        #expect(value.next?.step == "close" && value.next?.id == nil)
        #expect(value.display == ["Alpha", "close"])
    }

    private func stub(_ body: String) throws -> CadenceLocator.Scripts {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("a.sh").path
        try body.write(toFile: path, atomically: true, encoding: .utf8)
        return CadenceLocator.Scripts(node: "/bin/sh", planning: path, config: path, agile: path)
    }

    @Test func runParsesStdoutAndPassesTheArguments() throws {
        let folder = try project(state: nil)
        let argsFile = folder + "/args.txt"
        let scripts = try stub("echo \"$*\" > '\(argsFile)'; echo '{\"ok\":true,\"release\":null,\"next\":null}'")
        let value = try CadenceAgile.run(scripts, project: folder).get()
        #expect(value.release == nil)
        let args = try String(contentsOfFile: argsFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(args == "next --dir \(folder)/.planning")
    }

    @Test func runFailuresCarryTheirReason() throws {
        let folder = try project(state: nil)
        let damaged = try stub(#"echo '{"ok":false,"reason":"release-damaged"}'; exit 1"#)
        guard case .failure(let failure) = CadenceAgile.run(damaged, project: folder) else { Issue.record("loaded"); return }
        #expect(failure.reason.contains("release-damaged"))
        guard case .failure = CadenceAgile.run(try stub("echo boom >&2; exit 1"), project: folder) else {
            Issue.record("garbage loaded"); return
        }
        let missing = CadenceLocator.Scripts(node: "/bin/sh", planning: "/x", config: "/x", agile: "/nonexistent/agile.mjs")
        guard case .failure(let none) = CadenceAgile.run(missing, project: folder) else { Issue.record("loaded"); return }
        #expect(none.reason.contains("/nonexistent/agile.mjs"))
    }

    @Test func failureCarriesItsReason() {
        let result = CadenceAgile.parse(#"{"ok":false,"reason":"release-damaged","detail":"d","hint":"h"}"#)
        guard case .failure(let failure) = result else { Issue.record("expected failure"); return }
        #expect(failure.reason.contains("release-damaged"))
        guard case .failure = CadenceAgile.parse("garbage") else { Issue.record("expected failure"); return }
    }
}
