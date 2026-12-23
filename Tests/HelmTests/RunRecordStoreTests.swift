import Foundation
import Testing
@testable import Helm

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ p: String) { lock.lock(); list.append(p); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return list }
}

private func okResult(_ file: String) -> RunRecordResult {
    RunRecordResult(render: RunRecordRender(file: file))
}

@MainActor @Suite(.serialized) struct RunRecordStoreTests {
    @Test func opensOnceThenRunsOnlyOnRefresh() async {
        let calls = Calls()
        let store = RunRecordStore(load: { calls.add($0); return okResult($0) })
        await store.open(project: "/p")?.value
        #expect(calls.all == ["/p"])
        await store.refresh()?.value
        #expect(calls.all == ["/p", "/p"])
        #expect(store.result?.render?.file == "/p")
    }

    @Test func aFailureCarriesReasonsAndNoFigures() async {
        let store = RunRecordStore(load: { _ in RunRecordResult(reasons: ["render broke"]) })
        await store.open(project: "/p")?.value
        #expect(store.result?.reasons == ["render broke"] && store.result?.render == nil)
    }

    @Test func aSlowFirstLoadNeverReplacesTheSecond() async {
        let gate = DispatchSemaphore(value: 0)
        let store = RunRecordStore(load: { project in
            if project == "/slow" { gate.wait() }
            return okResult(project)
        })
        let first = store.open(project: "/slow")
        await store.open(project: "/p")?.value
        gate.signal()
        await first?.value
        #expect(store.result?.render?.file == "/p")
    }

    @Test func noProjectRunsNothing() {
        let calls = Calls()
        let store = RunRecordStore(load: { calls.add($0); return okResult($0) })
        #expect(store.open(project: nil) == nil)
        #expect(calls.all.isEmpty)
    }

    @Test func loadingChangesNothingUnderPlanning() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory() + "rr-store-" + UUID().uuidString.prefix(8).lowercased())
        let planning = root.appendingPathComponent(".planning")
        try FileManager.default.createDirectory(at: planning, withIntermediateDirectories: true)
        try "{\"a\":1}\n".write(to: planning.appendingPathComponent("trace.jsonl"), atomically: true, encoding: .utf8)
        try "## Phases\n".write(to: planning.appendingPathComponent("ROADMAP.md"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: root) }
        func snapshot() throws -> [String: Data] {
            var out: [String: Data] = [:]
            for name in try FileManager.default.contentsOfDirectory(atPath: planning.path) {
                out[name] = try Data(contentsOf: planning.appendingPathComponent(name))
            }
            return out
        }
        let before = try snapshot()
        let store = RunRecordStore(load: { okResult($0) })
        await store.open(project: root.path)?.value
        await store.refresh()?.value
        #expect(try snapshot() == before)
    }
}
