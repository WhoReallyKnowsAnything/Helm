import Foundation
import Testing
@testable import Helm

/// A report queues after the node's holds and requests and waits on no one (AC4, D-15).
struct ReportCardQueueTests {
    private static func reports() throws -> [ProblemReport] {
        var fold = SessionStatusFold()
        fold.feed(try ConversationFixtures.lines("report-problem"))
        return fold.reports
    }

    private static let hold = GateHold(id: "h1", label: "alpha", hash: String(repeating: "a", count: 64), epoch: 100,
                                       state: .live, command: "Bash: git push")

    private static var request: RequestStore.Entry {
        var fold = ControlRequests()
        fold.feed(#"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{},"tool_use_id":"t1"}}"#)
        return RequestStore.Entry(key: "request:alpha:r1", nodeKey: "alpha", request: fold.pending[0], live: true)
    }

    @Test func aReportQueuesAfterTheHoldAndTheRequest() throws {
        let report = try Self.reports()[0]
        let queue = CardQueue(holds: [Self.hold], requests: [Self.request], reports: [report])
        #expect(queue.items == [.hold(Self.hold), .request(Self.request), .report(report)])
        #expect(queue.note == "1 of 3")
    }

    @Test func aReportAloneIsFirstWithNoNote() throws {
        let report = try Self.reports()[0]
        let queue = CardQueue(holds: [], requests: [], reports: [report])
        #expect(queue.first == .report(report))
        #expect(queue.note == nil)
    }

    @Test func aHoldWithAReportShowsTheNoteAndDroppingItShowsTheReport() throws {
        let report = try Self.reports()[0]
        let queue = CardQueue(holds: [Self.hold], requests: [], reports: [report])
        #expect(queue.note == "1 of 2")
        let after = CardQueue(items: Array(queue.items.dropFirst()))
        #expect(after.first == .report(report))
        #expect(after.note == nil)
    }

    @Test func reportsKeepTheirFoldedOrder() throws {
        let reports = Array(try Self.reports().prefix(2))
        #expect(CardQueue(holds: [], requests: [], reports: reports).items == reports.map(StackCard.report))
    }

    @Test func theOldTwoArgumentCallBuildsTheSameQueue() {
        #expect(CardQueue(holds: [Self.hold], requests: [Self.request]).items
            == CardQueue(holds: [Self.hold], requests: [Self.request], reports: []).items)
    }
}
