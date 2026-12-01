import AppKit
import SwiftUI
import Testing
@testable import Helm

@MainActor
struct CwdSheetTests {
    private final class Calls {
        var sent: [(ControlLineWriter.Subtype, [String: Any])] = []
    }

    private func folder() throws -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("cwd-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    @Test func aPickedFolderSendsOneSetCwdWithThePathAndWordsTheSuccess() async throws {
        #expect(try SpikeVerdicts.verdict("cd").validated)
        let dir = try folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let calls = Calls()
        let outcome = await CwdSheet.apply(dir, call: { subtype, fields in
            calls.sent.append((subtype, fields))
            return AppAction.ControlAnswer(body: "{}", error: nil)
        })
        #expect(outcome == CwdSheet.Outcome(message: "Session folder is now \(dir)"))
        #expect(calls.sent.count == 1 && calls.sent[0].0 == .setCwd && calls.sent[0].1["path"] as? String == dir)
        // The request line keeps to the verdict's field names.
        #expect(ControlLineWriter.requestLine(.setCwd, fields: calls.sent[0].1) != nil)
    }

    @Test func aPathThatIsNotAFolderSendsNothingAndSetsTheFailureLine() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let file = dir + "/file.txt"
        FileManager.default.createFile(atPath: file, contents: Data())
        let calls = Calls()
        for path in [dir + "/missing", file] {
            let outcome = await CwdSheet.apply(path, call: { subtype, fields in
                calls.sent.append((subtype, fields))
                return nil
            })
            #expect(outcome.failure == "\(path) is not a folder." && outcome.message == nil)
        }
        #expect(calls.sent.isEmpty)
    }

    @Test func anErrorAnswerOrNoAnswerIsTheFailureLine() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        #expect(await CwdSheet.apply(dir, call: { _, _ in .init(body: nil, error: "denied") }) == CwdSheet.Outcome(failure: "denied"))
        #expect(await CwdSheet.apply(dir, call: { _, _ in nil }) == CwdSheet.Outcome(failure: AppAction.noAnswerMessage))
    }

    @Test func theSheetRendersWithAndWithoutAPickedFolder() throws {
        for chosen in [nil, "/tmp/x"] as [String?] {
            let sheet = CwdSheet(cwd: "/tmp/start", call: { _, _ in nil }, pickFolder: { nil }, failure: .constant(nil),
                                 progress: .constant(nil), onDone: { _ in }, chosen: chosen)
            let rep = try RenderSupport.render(sheet, .content(width: SheetWidth.medium))
            #expect(RenderSupport.distinctColours(rep) > 1, "\(String(describing: chosen))")
        }
    }

    @Test func cdRoutesToItsSheetWhileTheVerdictStands() throws {
        #expect(try SpikeVerdicts.verdict("cd").validated)
        #expect(SlashMenu.action(for: "/cd") == .native(.cd))
    }
}
