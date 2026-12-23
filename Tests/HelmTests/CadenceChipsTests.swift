import XCTest
@testable import Helm

final class CadenceChipsTests: XCTestCase {
    func testReleaseShowsOnlyWithAnOpenRelease() {
        XCTAssertEqual(CadenceChips.make(release: nil, seldonFolders: []).map(\.label), ["cad-land", "cad-docs-verify", "seldon"])
        XCTAssertEqual(CadenceChips.make(release: "release/1.0", seldonFolders: []).map(\.label),
                       ["cad-release", "cad-land", "cad-docs-verify", "seldon"])
    }

    func testSeldonChipHasNoArgumentAndHandoffFollowsFolders() {
        let chips = CadenceChips.make(release: nil, seldonFolders: [".planning/seldon", ".planning/seldon/a"])
        XCTAssertNil(chips.first { $0.skill == WorkflowDispatch.seldonSkill }?.argument)
        let handoffs = chips.filter { $0.skill == WorkflowDispatch.agileSkill }
        XCTAssertEqual(handoffs.compactMap(\.argument), ["--brief .planning/seldon", "--brief .planning/seldon/a"])
    }

    func testSeldonFoldersNeedEpicsMd() throws {
        let root = NSTemporaryDirectory() + "seldon-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        func touch(_ path: String) throws {
            try FileManager.default.createDirectory(atPath: (root + "/" + path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: root + "/" + path, contents: Data())
        }
        XCTAssertEqual(CadenceChips.seldonFolders(project: root), [])
        try touch(".planning/seldon/prd.md")
        try touch(".planning/seldon/b/epics.md")
        try touch(".planning/seldon/a/epics.md")
        try touch(".planning/seldon/c/prd.md")
        try touch(".planning/seldon/Bad Name/epics.md")
        XCTAssertEqual(CadenceChips.seldonFolders(project: root), [".planning/seldon/a", ".planning/seldon/b"])
        try touch(".planning/seldon/epics.md")
        XCTAssertEqual(CadenceChips.seldonFolders(project: root), [".planning/seldon", ".planning/seldon/a", ".planning/seldon/b"])
    }
}
