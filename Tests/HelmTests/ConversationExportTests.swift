import Foundation
import Testing
@testable import Helm

@MainActor
struct ConversationExportTests {
    private let items: [ConversationItem] = [
        .user(id: "1", text: "list files"),
        .tool(id: "2", name: "Bash", input: .null, result: nil),
        .assistant(id: "3", text: "two files", inProgress: false),
        .status(id: "4", text: "Set model to opus"),
    ]
    private let expected = "you: list files\n\ntool Bash\n\nclaude: two files\n\nSet model to opus"

    private func tempURL() -> URL { URL(fileURLWithPath: NSTemporaryDirectory() + "export-" + UUID().uuidString + ".txt") }

    @Test func theFormatterGivesTheExactText() {
        #expect(ConversationExport.text(items) == expected)
    }

    @Test func theHandlerWritesTheFormatterTextWhenTheSessionDoesNotAnswer() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let message = await AppAction.export(items: items, remote: { nil }, panel: { _ in url })
        #expect(try String(contentsOf: url, encoding: .utf8) == expected)
        #expect(message == "Exported to \(url.lastPathComponent)")
    }

    @Test func theSessionsOwnTextWinsWhenItAnswers() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        _ = await AppAction.export(items: items, remote: { "from session" }, panel: { _ in url })
        #expect(try String(contentsOf: url, encoding: .utf8) == "from session")
    }

    @Test func aCancelledPanelWritesNothingAndAFailedWriteShowsItsReason() async {
        var wrote = false
        let cancelled = await AppAction.export(items: items, remote: { nil }, panel: { _ in nil }, write: { _, _ in wrote = true })
        #expect(cancelled == nil && !wrote)
        struct Boom: LocalizedError { var errorDescription: String? { "disk full" } }
        let failed = await AppAction.export(items: items, remote: { nil }, panel: { _ in URL(fileURLWithPath: "/x") }, write: { _, _ in throw Boom() })
        #expect(failed == "Could not export: disk full")
    }

    @Test func exportRoutesToTheAction() {
        #expect(SlashMenu.action(for: "/export") == .app(AppAction.Request(name: .export, arguments: "")))
    }
}
