import Foundation
import Testing
@testable import Helm

struct SessionForkTests {
    private struct Boom: Error {}

    @Test func newIdIsLowercaseUuidAndUnique() {
        let id = SessionFork.newId()
        #expect(id.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", options: .regularExpression) != nil)
        #expect(id != SessionFork.newId())
    }

    @Test func startRelaunchesThenDeliversThePrompt() async throws {
        var log: [String] = []
        try await SessionFork.start(parent: "p", newId: "n", prompt: "  write the tests ",
                                    relaunch: { log.append("relaunch \($0) \($1)") }, deliver: { log.append("deliver \($0)") })
        #expect(log == ["relaunch p n", "deliver write the tests"])
    }

    @Test func aBlankPromptDeliversNothing() async throws {
        var delivered = 0
        try await SessionFork.start(parent: "p", newId: "n", prompt: " \n ", relaunch: { _, _ in }, deliver: { _ in delivered += 1 })
        try await SessionFork.start(parent: "p", newId: "n", prompt: "", relaunch: { _, _ in }, deliver: { _ in delivered += 1 })
        #expect(delivered == 0)
    }

    @Test func aThrowingRelaunchDeliversNothingAndRethrows() async {
        var delivered = 0
        await #expect(throws: Boom.self) {
            try await SessionFork.start(parent: "p", newId: "n", prompt: "x", relaunch: { _, _ in throw Boom() }, deliver: { _ in delivered += 1 })
        }
        #expect(delivered == 0)
    }
}
