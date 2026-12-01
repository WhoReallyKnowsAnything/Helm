import Foundation
import Testing
@testable import Helm

struct IdeStatusTests {
    /// A temp home whose `.claude/ide` holds `files` (name to text). Nothing outside the temp folder is read.
    private func makeHome(_ files: [String: String]) throws -> String {
        let home = NSTemporaryDirectory() + "ide-status-" + UUID().uuidString
        let dir = home + "/.claude/ide"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(toFile: dir + "/" + name, atomically: true, encoding: .utf8) }
        return home
    }

    private let token = "token-must-not-appear"

    private func lock(name: String?, folders: [String], pid: Int) -> String {
        let nameField = name.map { "\"ideName\":\"\($0)\"," } ?? ""
        let list = folders.map { "\"\($0)\"" }.joined(separator: ",")
        return "{\(nameField)\"workspaceFolders\":[\(list)],\"pid\":\(pid),\"authToken\":\"\(token)\",\"transport\":\"ws\"}"
    }

    @Test func liveConnectionsComeFirstWithTheirNamesFoldersAndPids() throws {
        #expect(try SpikeVerdicts.verdict("ide").validated)
        let home = try makeHome([
            "1001.lock": lock(name: "Alpha IDE", folders: ["/tmp/proj-a", "/tmp/proj-b"], pid: 111),
            "1002.lock": lock(name: "Beta IDE", folders: ["/tmp/proj-c"], pid: 222),
        ])
        defer { try? FileManager.default.removeItem(atPath: home) }
        // Alpha's process is dead and Beta's is live, so Beta sorts first although its name is later.
        let rows = IdeStatus.connections(home: home, isAlive: { $0 == 222 })
        #expect(rows == [
            IdeConnection(id: "1002", name: "Beta IDE", folders: ["/tmp/proj-c"], pid: 222, isAlive: true),
            IdeConnection(id: "1001", name: "Alpha IDE", folders: ["/tmp/proj-a", "/tmp/proj-b"], pid: 111, isAlive: false),
        ])
    }

    @Test func aFileThatIsNotJsonOrLacksAKeyIsSkipped() throws {
        let home = try makeHome([
            "1.lock": "not json", "2.lock": lock(name: nil, folders: ["/tmp/x"], pid: 5), "3.lock": "[1,2]",
            "4.lock": "{\"ideName\":\"No Pid\"}", "5.txt": lock(name: "Wrong Extension", folders: [], pid: 6),
            "6.lock": lock(name: "Kept", folders: [], pid: 7),
        ])
        defer { try? FileManager.default.removeItem(atPath: home) }
        #expect(IdeStatus.connections(home: home, isAlive: { _ in true }).map(\.name) == ["Kept"])
    }

    @Test func noFieldOfAnyValueHoldsTheAuthToken() throws {
        let home = try makeHome(["1.lock": lock(name: "Alpha IDE", folders: ["/tmp/proj-a"], pid: 9)])
        defer { try? FileManager.default.removeItem(atPath: home) }
        let rows = IdeStatus.connections(home: home, isAlive: { _ in true })
        #expect(rows.count == 1)
        for row in rows {
            // Mirror reads every stored field, so a field added later is covered too.
            let text = Mirror(reflecting: row).children.map { "\($0.value)" }.joined(separator: "|")
            #expect(!text.contains(token) && !text.contains("authToken") && !text.contains("ws"))
        }
    }

    @Test func aMissingIdeFolderGivesAnEmptyList() throws {
        let home = NSTemporaryDirectory() + "ide-status-" + UUID().uuidString
        #expect(IdeStatus.connections(home: home).isEmpty)
    }

    @Test func theDefaultCheckSeesThisProcessAndNotAnImpossiblePid() {
        #expect(IdeStatus.processExists(Int(ProcessInfo.processInfo.processIdentifier)))
        #expect(!IdeStatus.processExists(0) && !IdeStatus.processExists(-1))
    }
}
