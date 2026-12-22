import Foundation
import Testing
@testable import Helm

/// The meter's store side (D-19): the file's start time, and how soon an appended line shows. `SessionStatusStoreTests` stays unedited.
@MainActor
struct SessionMeterStoreTests {
    private let initLine = #"{"type":"system","subtype":"init","model":"claude-haiku-5-5"}"#
    private let result = #"{"type":"result","result":"ok","queued_turn_count":0,"usage":{"iterations":[{"input_tokens":100000,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}]},"modelUsage":{"claude-haiku-5-5":{"contextWindow":1000000}}}"#

    private let delta = #"{"type":"stream_event","event":{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"input_tokens":100000,"output_tokens":50000,"cache_read_input_tokens":150000,"cache_creation_input_tokens":20000}},"parent_tool_use_id":null}"#

    private func folder() throws -> String {
        let path = NSTemporaryDirectory() + "gui-test-smt-" + UUID().uuidString.prefix(8).lowercased()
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

    /// Polls in short steps for a `seconds` budget; returns whether `done` held. The store publishes on the main actor,
    /// which the rest of a parallel suite can hold for many seconds, so a step is charged at most 0.1 s: a stall the
    /// store did not cause does not spend the budget (measured: a full run stalled it 23 s).
    private func within(_ seconds: Double, _ done: () -> Bool) async throws -> Bool {
        var budget = seconds
        while !done(), budget > 0 {
            let began = Date()
            try await Task.sleep(nanoseconds: 20_000_000)
            budget -= min(Date().timeIntervalSince(began), 0.1)
        }
        return done()
    }

    @Test func anAppendedDeltaChangesTheEntryWithinTwoSeconds() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let out = dir + "/a.out.jsonl"
        try append(initLine + "\n" + result + "\n", to: out)
        let store = SessionStatusStore()
        store.follow([out])
        #expect(try await within(5) { store.entries[out]?.fold.contextPercent == 10 })
        let before = store.entries[out]?.fold
        try append(delta + "\n", to: out)
        let followed = try await within(2) { store.entries[out]?.fold.contextPercent == 32 }
        #expect(followed, "the delta's 320000 of 1000000 tokens should show as 32%")
        #expect(store.entries[out]?.fold.spend != before?.spend)
    }

    @Test func thePublishedEntryCarriesTheFilesCreatedDate() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let out = dir + "/a.out.jsonl"
        try append(initLine + "\n", to: out)
        let created = try #require(try FileManager.default.attributesOfItem(atPath: out)[.creationDate] as? Date)
        let store = SessionStatusStore()
        store.follow([out])
        #expect(try await within(5) { store.entries[out] != nil })
        #expect(store.entries[out]?.started == created)
    }
}
