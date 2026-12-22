import Foundation
import Testing
@testable import Helm

/// Reports reach the store live and again after a restart, through the real store and a real file (D-13, D-15).
@MainActor
struct ReportStoreTests {
    private let user = #"{"type":"user","message":{"role":"user","content":"hi"}}"#

    private func folder() throws -> String {
        let path = NSTemporaryDirectory() + "gui-test-rst-" + UUID().uuidString.prefix(8).lowercased()
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    private func append(_ text: String, to path: String) throws {
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(nanoseconds: 50_000_000) }
    }

    private func ids(_ store: SessionStatusStore, _ path: String) -> [String] {
        store.entries[path]?.fold.reports.map(\.id) ?? []
    }

    /// Fixture lines: 0 is `toolu_rep_1`, 2 the `stream_event` partial, 3 is `toolu_rep_2`, the last is not JSON.
    private func fixture() throws -> [String] { try ConversationFixtures.lines("report-problem") }

    @Test func aReportAppendedToTheFollowedLogArrivesOnceEvenIfRepeated() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let out = dir + "/a.out.jsonl"
        let lines = try fixture()
        try append("", to: out)
        let store = SessionStatusStore()
        store.follow([out])
        try append(user + "\n", to: out)
        try append(lines[0] + "\n", to: out)
        try await wait { ids(store, out) == ["toolu_rep_1"] }
        #expect(ids(store, out) == ["toolu_rep_1"])
        try append(lines[0] + "\n", to: out)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(ids(store, out) == ["toolu_rep_1"])
    }

    @Test func aSecondStoreFollowingTheSameLogRebuildsTheSameReports() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let out = dir + "/a.out.jsonl"
        let lines = try fixture()
        try append(lines[0] + "\n" + lines[3] + "\n", to: out)
        let first = SessionStatusStore()
        first.follow([out])
        try await wait { ids(first, out).count == 2 }
        let restarted = SessionStatusStore()
        restarted.follow([out])
        try await wait { ids(restarted, out).count == 2 }
        #expect(ids(first, out) == ["toolu_rep_1", "toolu_rep_2"])
        #expect(ids(restarted, out) == ids(first, out))
        #expect(restarted.entries[out]?.fold.reports == first.entries[out]?.fold.reports)
    }

    @Test func aPartialAndAMalformedLineAddNothingAndLaterReportsStillArrive() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let out = dir + "/a.out.jsonl"
        let lines = try fixture()
        try append(user + "\n", to: out)
        let store = SessionStatusStore()
        store.follow([out])
        try append(lines[2] + "\n" + lines[lines.count - 1] + "\n", to: out)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(ids(store, out).isEmpty)
        try append(lines[3] + "\n", to: out)
        try await wait { ids(store, out) == ["toolu_rep_2"] }
        #expect(ids(store, out) == ["toolu_rep_2"])
    }
}
