import Foundation
import Testing
@testable import Helm

/// D-02 of phase 2: the board has no decision control.
struct WorkflowBoardHoldTests {
    @Test func theBoardSourceHasNoApproveOrDenyControl() throws {
        let path = "Sources/Helm/WorkflowBoardView.swift"
        // Comment lines state the rule (D-02), so only code lines count.
        let text = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
            .filter { !$0.drop(while: \.isWhitespace).hasPrefix("//") }.joined(separator: "\n")
        for word in ["Approve", "Deny", "onDecide", "HoldChoice"] {
            #expect(!text.contains(word), "\(path) contains \(word)")
        }
    }
}
