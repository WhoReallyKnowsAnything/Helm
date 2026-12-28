import AppKit
import CryptoKit
import Foundation
import SwiftUI
import Testing
@testable import Helm

/// The one-at-a-time stack: only the first card is drawn, with a "1 of N" note while more wait.
@MainActor
struct CardQueueTests {
    private static func hold(_ id: String, _ label: String = "bravo", epoch: Int? = 100, command: String? = nil) -> GateHold {
        GateHold(id: id, label: label, hash: String(repeating: "a", count: 64), epoch: epoch, state: .live,
                 command: command ?? "Bash: git push \(id)")
    }

    private static func permissionRequest(_ id: String) -> PermissionRequest {
        var fold = ControlRequests()
        fold.feed("{\"type\":\"control_request\",\"request_id\":\"\(id)\",\"request\":{\"subtype\":\"can_use_tool\",\"tool_name\":\"Bash\",\"input\":{},\"tool_use_id\":\"t1\"}}")
        return fold.pending[0]
    }

    private static func request(_ id: String, _ node: String = "bravo") -> RequestStore.Entry {
        RequestStore.Entry(key: "request:\(node):\(id)", nodeKey: node, request: permissionRequest(id), live: true)
    }

    private static func question(_ id: String = "q1", _ node: String = "bravo") -> RequestStore.Entry {
        var fold = ControlRequests()
        fold.feed(#"{"type":"control_request","request_id":"\#(id)","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"Which?","header":"H","multiSelect":false,"options":[{"label":"A","description":"a"},{"label":"B","description":"b"}]}]},"tool_use_id":"toolu_1"}}"#)
        return RequestStore.Entry(key: "request:\(node):\(id)", nodeKey: node, request: fold.pending[0], live: true)
    }

    /// A hold as `permission-hold.sh` writes it for the op text.
    nonisolated static func permHold(_ op: String, id: String = "perm-1", label: String = "bravo", state: GateHold.State = .live) -> GateHold {
        let hash = SHA256.hash(data: Data(op.utf8)).map { String(format: "%02x", $0) }.joined()
        return GateHold(id: id, label: label, hash: hash, epoch: 100, state: state, command: GateHold.displayText(op))
    }

    /// `input` is raw JSON.
    static func call(_ input: String, id: String = "r1", node: String = "bravo", tool: String = "Bash") -> RequestStore.Entry {
        var fold = ControlRequests()
        fold.feed(#"{"type":"control_request","request_id":"\#(id)","request":{"subtype":"can_use_tool","tool_name":"\#(tool)","input":\#(input),"tool_use_id":"t1"}}"#)
        return RequestStore.Entry(key: "request:\(node):\(id)", nodeKey: node, request: fold.pending[0], live: true)
    }

    nonisolated static let push = #"{"command":"git push origin main"}"#
    nonisolated static let pushOp = "Bash: git push origin main"

    /// The tree queue and the bar queue must list the same cards.
    private static func expectCards(_ cards: [StackCard], holds: [GateHold], requests: [RequestStore.Entry]) {
        let bar = ProjectHoldBar(holds: holds, requests: requests, root: false)
        for (place, items) in [("tree", CardQueue(holds: holds, requests: requests).items), ("bar", bar?.queue.items.map(\.card) ?? [])] {
            #expect(items.count == cards.count, "\(place)")
            #expect(items == cards, "\(place)")
        }
    }

    @Test func aHoldAndItsOwnRequestAreOneCard() throws {
        let hold = Self.permHold(Self.pushOp), request = Self.call(Self.push)
        let tree = CardQueue(holds: [hold], requests: [request])
        #expect(tree.count == 1)
        #expect(tree.note == nil)
        #expect(tree.first == .hold(hold))
        let bar = try #require(ProjectHoldBar(holds: [hold], requests: [request], root: false)).queue
        #expect(bar.count == 1)
        #expect(bar.note == nil)
        #expect(bar.first == ProjectHoldBar.BarCard(worker: "bravo", card: .hold(hold)))
    }

    @Test(arguments: [
        ("Bash: git status", push, "bravo"),
        (pushOp, push, "alpha"),
        // A literal backslash-n and a real newline look the same on the card.
        (#"Bash: a\nb"#, #"{"command":"a\nb"}"#, "bravo"),
        ("Bash: a\nb", #"{"command":"a\\nb"}"#, "bravo"),
    ])
    func aRequestOfAnotherCallKeepsItsCard(op: String, input: String, node: String) {
        let hold = Self.permHold(op), request = Self.call(input, node: node)
        Self.expectCards([.hold(hold), .request(request)], holds: [hold], requests: [request])
        #expect(CardQueue(holds: [hold], requests: [request]).note == "1 of 2")
    }

    @Test func eachHoldHidesAtMostOneRequest() {
        let one = Self.permHold(Self.pushOp), two = Self.permHold(Self.pushOp, id: "perm-2")
        let requests = [Self.call(Self.push), Self.call(Self.push, id: "r2")]
        Self.expectCards([.hold(one), .request(requests[1])], holds: [one], requests: requests)
        Self.expectCards([.hold(one), .hold(two)], holds: [one, two], requests: requests)
    }

    @Test func aQuestionIsNeverHidden() {
        let hold = Self.permHold(#"AskUserQuestion: {"questions":[]}"#)
        let request = Self.call(#"{"questions":[]}"#, tool: "AskUserQuestion")
        #expect(request.request.holdHash == hold.hash)
        Self.expectCards([.hold(hold), .request(request)], holds: [hold], requests: [request])
    }

    @Test(arguments: [
        permHold(pushOp, state: .decided), permHold(pushOp, state: .ghost), permHold(pushOp, state: .tampered),
        permHold(pushOp, id: "toolu_1"),
    ])
    func onlyALivePermissionHoldHidesARequest(hold: GateHold) {
        let request = Self.call(Self.push)
        Self.expectCards([.hold(hold), .request(request)], holds: [hold], requests: [request])
    }

    @Test func aRequestShowsWhenItsHoldIsGone() {
        let request = Self.call(Self.push)
        Self.expectCards([.request(request)], holds: [], requests: [request])
    }

    @Test(arguments: [
        ("Bash", push, pushOp),
        ("Bash", #"{"command":"ls\n\n"}"#, "Bash: ls"),
        ("Bash", #"{"command":"ls\r\n"}"#, "Bash: ls\r"),
        ("WebFetch", #"{"prompt":"p","url":"https://example.com/a"}"#, "WebFetch: https://example.com/a"),
        ("Write", #"{"file_path":"/tmp/a","content":"x\n"}"#, #"Write: {"file_path":"/tmp/a","content":"x\n"}"#),
        ("Bash", #"{"command":1}"#, nil), ("WebFetch", #"{"url":null}"#, nil),
    ] as [(String, String, String?)])
    func theHoldHashIsTheOneTheHookWrites(tool: String, input: String, op: String?) {
        #expect(Self.call(input, tool: tool).request.holdHash == op.map { Self.permHold($0).hash })
    }

    @Test(arguments: [
        ("Bash", #"{"command":"ls","description":"d","timeout":1000,"run_in_background":true}"#, "Bash: ls", 1),
        ("WebFetch", #"{"url":"https://example.com/a","prompt":"p"}"#, "WebFetch: https://example.com/a", 1),
        ("Bash", #"{"command":"ls","dangerouslyDisableSandbox":true}"#, "Bash: ls", 2),
        ("mcp__x__edit", #"{"command":"create","path":"/a"}"#, "mcp__x__edit: create", 2),
        ("Bash", #"{"command":"ls","url":"https://example.com/a"}"#, "Bash: ls", 2),
    ])
    func aRequestThatSaysMoreThanItsHoldKeepsItsCard(tool: String, input: String, op: String, count: Int) {
        let hold = Self.permHold(op), request = Self.call(input, tool: tool)
        Self.expectCards(count == 1 ? [.hold(hold)] : [.hold(hold), .request(request)], holds: [hold], requests: [request])
    }

    @Test func oneCardHasNoNote() {
        let queue = CardQueue(items: [Self.hold("h1")])
        #expect(queue.first == Self.hold("h1"))
        #expect(queue.count == 1)
        #expect(queue.note == nil)
    }

    @Test func twoCardsShowTheFirstAndCountBoth() {
        let a = Self.hold("h1"), b = Self.hold("h2")
        let queue = CardQueue(items: [a, b])
        #expect(queue.first == a)
        #expect(queue.count == 2)
        #expect(queue.note == "1 of 2")
    }

    /// The decision path removes the first card from the store; the queue of what is left shows the next one.
    @Test func decidingTheFirstShowsTheSecondAndDropsTheNote() {
        let a = Self.hold("h1"), b = Self.hold("h2")
        let queue = CardQueue(items: [a, b])
        let after = CardQueue(items: Array(queue.items.dropFirst()))
        #expect(after.first == b)
        #expect(after.count == 1)
        #expect(after.note == nil)
    }

    /// Two identical cards are still two: deciding one leaves the other, with no note.
    @Test func identicalCardsAreDecidedOneAtATime() {
        let a = Self.hold("h1")
        let queue = CardQueue(items: [a, a])
        #expect(queue.first == a)
        #expect(queue.count == 2)
        #expect(queue.note == "1 of 2")
        let after = CardQueue(items: Array(queue.items.dropFirst()))
        #expect(after.count == 1)
        #expect(after.note == nil)
        #expect(after.first == a)
    }

    /// The helper never sorts: the stores hand holds and requests over oldest first, and a new card appends at the end.
    @Test func oldestFirstOrderIsPreservedForHoldsAndRequests() {
        let old = Self.hold("h1", epoch: 100), new = Self.hold("h2", epoch: 200)
        let queue = CardQueue(items: [old, new])
        #expect(queue.items == [old, new])
        #expect(queue.first == old)
        let first = Self.request("r1"), second = Self.request("r2")
        let requests = CardQueue(items: [first, second])
        #expect(requests.items.map(\.key) == [first.key, second.key])
        #expect(requests.first == first)
        // A card that arrives later appends: it cannot jump the queue.
        let arrived = CardQueue(items: queue.items + [Self.hold("h3", epoch: 300)])
        #expect(arrived.first == old)
        #expect(arrived.note == "1 of 3")
    }

    /// The bar has one global queue across workers: it keeps the given order (the stores' oldest-first holds, then
    /// requests), so [bravo, alpha] keeps bravo first, not the alphabetically first worker. Per worker the order
    /// stays holds (oldest) then requests (oldest).
    @Test func theBarQueuesAllWorkersIntoOneStack() throws {
        let alpha = Self.hold("h1", "alpha", epoch: 100)
        let bravo = Self.hold("h2", "bravo", epoch: 200)
        let bar = try #require(ProjectHoldBar(holds: [bravo, alpha], root: false))
        #expect(bar.queue.count == 2)
        #expect(bar.queue.note == "1 of 2")
        #expect(bar.queue.first == ProjectHoldBar.BarCard(worker: "bravo", card: .hold(bravo)))
        // The visible card's worker label, not one label per entry.
        #expect(bar.queue.items.map(\.worker) == ["bravo", "alpha"])
        // Per worker the order stays holds (oldest) then requests (oldest), and deciding the first reveals the next.
        let old = Self.hold("h3", "alpha", epoch: 10), new = Self.hold("h4", "alpha", epoch: 20)
        let request = Self.request("r1", "alpha")
        let mixed = try #require(ProjectHoldBar(holds: [old, new], requests: [request], root: false))
        let queue = mixed.queue
        #expect(queue.items == [
            ProjectHoldBar.BarCard(worker: "alpha", card: .hold(old)),
            ProjectHoldBar.BarCard(worker: "alpha", card: .hold(new)),
            ProjectHoldBar.BarCard(worker: "alpha", card: .request(request)),
        ])
        #expect(queue.first == ProjectHoldBar.BarCard(worker: "alpha", card: .hold(old)))
        #expect(queue.note == "1 of 3")
        let after = CardQueue(items: Array(queue.items.dropFirst()))
        #expect(after.first == ProjectHoldBar.BarCard(worker: "alpha", card: .hold(new)))
        #expect(after.note == "1 of 2")
        let onlyRequest = try #require(ProjectHoldBar(holds: [], requests: [request], root: false))
        #expect(onlyRequest.queue.first == ProjectHoldBar.BarCard(worker: "alpha", card: .request(request)))
        #expect(onlyRequest.queue.note == nil)
    }

    /// Oldest card first across workers, not alphabetical: a new hold for an earlier-alphabetical worker appends
    /// after the existing holds, so the visible first card never changes when a card arrives.
    @Test func theGlobalBarQueueKeepsOldestFirstAndDoesNotJumpOnArrival() throws {
        let bravo = Self.hold("h1", "bravo", epoch: 100)
        let alpha = Self.hold("h2", "alpha", epoch: 200)
        let bar = try #require(ProjectHoldBar(holds: [bravo, alpha], root: false))
        #expect(bar.queue.first == ProjectHoldBar.BarCard(worker: "bravo", card: .hold(bravo)))
        #expect(bar.queue.items.map(\.worker) == ["bravo", "alpha"])
        let arrived = Self.hold("h3", "alpha", epoch: 300)
        let later = try #require(ProjectHoldBar(holds: [bravo, alpha, arrived], root: false))
        #expect(later.queue.first == bar.queue.first)
        #expect(later.queue.items.map(\.worker) == ["bravo", "alpha", "alpha"])
        #expect(later.queue.note == "1 of 3")
    }

    /// Two card-demo workers, one hold each: the bar draws one card with "1 of 2", not one card per worker.
    @Test func twoWorkersWithOneHoldEachDrawOneCardAndCountBoth() throws {
        let alpha = Self.hold("h1", "card-demo-1", epoch: 100)
        let bravo = Self.hold("h2", "card-demo-2", epoch: 200)
        let bar = try #require(ProjectHoldBar(holds: [alpha, bravo], root: false))
        let found = try CardFrames.frames(ProjectHoldBarView(bar: bar, card: Self.state, onDecide: { _, _ in }))
        let note = try #require(found[ApprovalCard<EmptyView>.queueNoteID])
        let buttons = try #require(found[ApprovalCard<EmptyView>.buttonRowID])
        #expect(note.maxY <= buttons.minY)
        // The first worker's card is the one drawn; the second worker's card adds no height to the bar.
        let onlyFirst = try #require(ProjectHoldBar(holds: [alpha], root: false))
        let single = try CardFrames.frames(ProjectHoldBarView(bar: onlyFirst, card: Self.state, onDecide: { _, _ in }))
        let command = try #require(found[HoldCommandText.commandID])
        #expect(command.size == (try #require(single[HoldCommandText.commandID])).size)
    }

    /// No scroll box and no height cap around the stack: the one card draws at its natural full height.
    @Test func theBarAndTheTreeWrapNoScrollViewAroundTheStack() throws {
        for name in ["ProjectHoldBar.swift", "WorkerTreeView.swift"] {
            let text = try String(contentsOfFile: ApprovePathScan.sources + "/" + name, encoding: .utf8)
            #expect(!text.contains("ScrollView"), "\(name) still wraps the card stack in a scroll box")
            #expect(!text.contains("cardsMaxHeight"), "\(name) still caps the card stack height")
        }
    }

    private static let state: (GateHold) -> HoldStore.Card = { hold in
        HoldStore.Card(command: hold.command, stateLine: nil, outcome: nil, showsButtons: true, enabled: true)
    }

    private static func decisionY(_ view: some View) throws -> (note: CGRect?, buttons: CGRect) {
        let found = CardFrames.frames(view)
        let buttons = try #require(found[ApprovalCard<EmptyView>.buttonRowID])
        return (found[ApprovalCard<EmptyView>.queueNoteID], buttons)
    }

    /// The permission card and the question card move their decision row up the same way when the note is gone.
    @Test func theNextPermissionAndQuestionCardsAreNotUnderTheClickedSpot() throws {
        let entry = Self.request("r1")
        func permission(_ note: String?) -> RequestCards {
            RequestCards(entries: [entry],
                         card: { _ in RequestStore.Card(command: "Bash {}", stateLine: nil, outcome: nil, showsButtons: true, enabled: true) },
                         onAnswer: { _, _, _ in }, queueNote: note)
        }
        let firstPermission = try Self.decisionY(permission("1 of 2"))
        let nextPermission = try Self.decisionY(permission(nil))
        let permissionNote = try #require(firstPermission.note)
        #expect(permissionNote.maxY <= firstPermission.buttons.minY)
        #expect(nextPermission.note == nil)
        #expect(firstPermission.buttons.minY > nextPermission.buttons.minY)

        let question = Self.question()
        func questionCard(_ note: String?) -> QuestionCard {
            QuestionCard(entry: question,
                         state: RequestStore.Card(command: "", stateLine: nil, outcome: nil, showsButtons: true, enabled: true),
                         binding: .none, onDecline: { _ in }, queueNote: note)
        }
        let firstQuestion = try Self.decisionY(questionCard("1 of 2"))
        let nextQuestion = try Self.decisionY(questionCard(nil))
        let questionNote = try #require(firstQuestion.note)
        #expect(questionNote.maxY <= firstQuestion.buttons.minY)
        #expect(nextQuestion.note == nil)
        #expect(firstQuestion.buttons.minY > nextQuestion.buttons.minY)
    }

    /// Two identical cards: after the first is decided the next one has no note, so its buttons sit higher than the
    /// ones just clicked. A double-click cannot hit the next Approve (D-19, no arming delay).
    @Test func theNextCardsDecisionRowIsNotUnderTheClickedSpot() throws {
        let a = Self.hold("h1", command: "Bash: git push origin main")
        let b = Self.hold("h2", command: "Bash: git push origin main")
        let first = try Self.decisionY(HoldCards(holds: [a], card: Self.state, onDecide: { _, _ in }, queueNote: "1 of 2"))
        let next = try Self.decisionY(HoldCards(holds: [b], card: Self.state, onDecide: { _, _ in }))
        let note = try #require(first.note)
        #expect(note.maxY <= first.buttons.minY, "the note is not above the buttons")
        #expect(next.note == nil)
        #expect(first.buttons.minY > next.buttons.minY,
                "the next card's buttons are still under the clicked spot: \(first.buttons.minY) vs \(next.buttons.minY)")
    }

    /// The note is drawn above the decision row, inside the card's own frame.
    @Test func theNoteSitsAboveTheDecisionRowAndOnlyOnTheFirstCard() throws {
        let a = Self.hold("h1")
        let found = try CardFrames.frames(HoldCards(holds: [a], card: Self.state, onDecide: { _, _ in }, queueNote: "1 of 2"))
        let note = try #require(found[ApprovalCard<EmptyView>.queueNoteID])
        let decision = try #require(found[ApprovalCard<EmptyView>.decisionID])
        let buttons = try #require(found[ApprovalCard<EmptyView>.buttonRowID])
        #expect(note.maxY <= buttons.minY)
        #expect(buttons.maxY <= decision.maxY)
        let single = try CardFrames.frames(HoldCards(holds: [a], card: Self.state, onDecide: { _, _ in }))
        #expect(single[ApprovalCard<EmptyView>.queueNoteID] == nil)
    }
}
