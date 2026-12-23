import Foundation
import Testing
@testable import Helm

/// AC5 of phase 6: Board and Run record each show exactly one primary-style button. The count is structural (source
/// text), like the Board check of phase 5: no pixel comparison.
struct WorkflowPrimaryCountTests {
    @Test func structuralEachTabSourceHoldsOneActionRowAndNoOtherPrimary() throws {
        for name in ["WorkflowBoardView", "RunRecordView"] {
            let text = try String(contentsOfFile: "Sources/Helm/\(name).swift", encoding: .utf8)
            #expect(text.components(separatedBy: "KitStageActionRow(").count - 1 == 1, "\(name) must draw one KitStageActionRow")
            #expect(!text.contains("kitPrimary"), "\(name) has a kitPrimary button")
            #expect(!text.contains("kind: .primary"), "\(name) has a primary-kind button")
        }
    }
}
