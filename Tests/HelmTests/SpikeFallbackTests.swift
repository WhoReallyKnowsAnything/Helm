import Foundation
import Testing
@testable import Helm

/// AC5 (plan 11): every row the spike recorded as invalidated shows its recorded fallback form, and nothing reaches the inbox.
@MainActor
struct SpikeFallbackTests {
    private final class Recorder: WorkspaceOpening {
        var opened: [URL] = []
        func applicationURL(bundleIdentifier: String) -> URL? { nil }
        func plainTextEditorURL() -> URL? { nil }
        func open(_ file: URL) { opened.append(file) }
        func open(_ file: URL, withApplicationAt app: URL) {}
    }

    /// The one place the verdict file is read; the mutation check in the plan points it at a temp copy.
    private static let verdictsFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/spike-verdicts.json")

    /// Invalidated rows that keep a Helm-native form by their own plan's decision. Each entry names the plan task that says so.
    /// Empty: every invalidated row today (stickers, powerup, subtask, workflows, web-setup, remote-env, autofix-pr, artifacts)
    /// is its recorded note or URL, and the plans for diff, hooks, memory, sandbox, skills, export and tasks all have validated verdicts.
    private static let nativeFallback: Set<String> = []

    @Test func everyInvalidatedRowShowsItsRecordedFallbackAndSendsNothing() async throws {
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: Self.verdictsFile)) as? [String: [String: Any]])
        var checked = 0
        for (name, row) in root.sorted(by: { $0.key < $1.key }) where row["verdict"] as? String == "invalidated" {
            checked += 1
            let fallback = try #require(row["fallback"] as? [String: Any], "\(name) is invalidated with no fallback")
            let text = fallback["text"] as? String ?? ""
            let url = (fallback["url"] as? String).flatMap(URL.init(string:))
            switch fallback["kind"] as? String {
            case "note": #expect(!text.isEmpty, "\(name): fallback note text is empty")
            case "openURL": #expect(url != nil, "\(name): fallback URL is missing")
            default: Issue.record("\(name): fallback kind is neither note nor openURL")
            }
            // A flag such as --resume-session-at is no slash command: its fallback is checked above, nothing more.
            guard SlashMenu.Native(rawValue: name) != nil || SlashMenu.routes[name] != nil else { continue }

            let inbox = NSTemporaryDirectory() + "inbox-" + UUID().uuidString + ".jsonl"
            FileManager.default.createFile(atPath: inbox, contents: Data())
            defer { try? FileManager.default.removeItem(atPath: inbox) }
            let recorder = Recorder()
            let model = ConversationHost.makeModel(inboxPath: inbox, workspace: recorder)
            await model.send("/\(name)")
            if Self.nativeFallback.contains(name) {
                if case .note = SlashMenu.action(for: "/\(name)") { Issue.record("\(name) keeps a native form but routes to a note") }
            } else if fallback["kind"] as? String == "note" {
                #expect(model.message?.contains(text) == true, "/\(name) does not show its fallback note")
                #expect(recorder.opened.isEmpty, "/\(name) opened a URL")
            } else {
                #expect(recorder.opened == url.map { [$0] }, "/\(name) did not open exactly its fallback URL")
            }
            #expect((try? FileManager.default.attributesOfItem(atPath: inbox)[.size] as? Int) == 0, "/\(name) wrote to the inbox")
        }
        print("SpikeFallbackTests: checked \(checked) invalidated rows")
    }
}
