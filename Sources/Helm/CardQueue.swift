import Foundation

/// One card of a node's stack, in draw order: holds oldest first, then requests oldest first, then reports in folded order.
enum StackCard: Equatable {
    case hold(GateHold)
    case request(RequestStore.Entry)
    /// A problem report waits on no one, so it queues last (D-15).
    case report(ProblemReport)
}

/// The one-at-a-time queue of a card stack. The view draws only `first`; the note says where it sits in the stack.
/// It never sorts: callers pass holds and requests in the order the stores gave them, so a new card appends at the end.
struct CardQueue<Item> {
    let items: [Item]

    var first: Item? { items.first }
    var count: Int { items.count }
    /// "1 of N" while more cards wait. Nil for one card: there is nothing to count.
    var note: String? { count > 1 ? "1 of \(count)" : nil }
}

extension CardQueue where Item == StackCard {
    /// Holds first (oldest first), then requests (oldest first), then reports (folded order), as the tree draws them.
    init(holds: [GateHold], requests: [RequestStore.Entry], reports: [ProblemReport] = []) {
        self.init(items: holds.map(StackCard.hold) + requests.map(StackCard.request) + reports.map(StackCard.report))
    }
}
