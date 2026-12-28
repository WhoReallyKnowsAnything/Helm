import SwiftUI

/// What the bar above every project terminal lists: per worker (the window name), its gate holds and its pending requests.
/// Nil when nothing is pending. A root session lists its requests but never gate holds (D-17). The stores are already per project, so no other project's data reaches it.
struct ProjectHoldBar {
    struct Entry {
        let worker: String
        let holds: [GateHold]
        var requests: [RequestStore.Entry] = []
    }

    /// One card of the bar's global queue, with the worker whose section title it draws.
    struct BarCard: Equatable {
        let worker: String
        let card: StackCard
    }

    let entries: [Entry]
    /// The stores' own order: holds oldest first globally, then requests in session order. `entries` groups and sorts
    /// by worker for the model, but the queue must not, or a new hold of an earlier-alphabetical worker would jump ahead.
    private let holdsInOrder: [GateHold]
    private let requestsInOrder: [RequestStore.Entry]

    /// One queue for the whole bar: holds oldest first, then requests, all workers together. The bar draws only
    /// `queue.first`, so several workers still show exactly one card (D-19).
    var queue: CardQueue<BarCard> {
        CardQueue(items: holdsInOrder.map { BarCard(worker: $0.label, card: .hold($0)) }
            + requestsInOrder.map { BarCard(worker: $0.nodeKey, card: .request($0)) })
    }

    init?(holds: [GateHold], requests: [RequestStore.Entry] = [], root: Bool) {
        let holds = root ? [] : holds
        let requests = requests.notCovered(by: holds)
        let workers = Set(holds.map(\.label)).union(requests.map(\.nodeKey)).sorted()
        guard !workers.isEmpty else { return nil }
        entries = workers.map { worker in
            Entry(worker: worker, holds: holds.filter { $0.label == worker },
                  requests: requests.filter { $0.nodeKey == worker })
        }
        holdsInOrder = holds
        requestsInOrder = requests
    }
}

/// The bar above the pane. It draws one shared card at a time for the whole project (D-19), so a click decides only
/// the hold or request of its own card. The stack sizes to its one card: no scroll box and no height cap.
struct ProjectHoldBarView: View {
    let bar: ProjectHoldBar
    let card: (GateHold) -> HoldStore.Card
    let onDecide: (_ key: String, _ choice: HoldChoice) -> Void
    var requestCard: (RequestStore.Entry) -> RequestStore.Card = { _ in
        RequestStore.Card(command: "", stateLine: nil, outcome: nil, showsButtons: false, enabled: false)
    }
    var onRequestAnswer: (_ key: String, _ allow: Bool, _ source: RequestStore.DenySource) -> Void = { _, _, _ in }
    var questionBinding = QuestionBinding.none
    var requestStamp = 0
    /// Escape on a focused request card interrupts the node's session (D-08). Nil draws cards that ignore Escape.
    var onRequestEscape: ((_ worker: String) -> Void)?

    var body: some View {
        let queue = bar.queue
        return VStack(alignment: .leading, spacing: Space.sm) {
            if let first = queue.first {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(verbatim: first.worker).kitType(.section).foregroundStyle(Ink.textSecondary)
                    switch first.card {
                    case .hold(let hold):
                        HoldCards(holds: [hold], card: card, onDecide: onDecide, queueNote: queue.note)
                    case .request(let request):
                        RequestCards(entries: [request], card: requestCard, onAnswer: onRequestAnswer,
                                     question: questionBinding, stamp: requestStamp, queueNote: queue.note,
                                     onEscape: onRequestEscape.map { escape in { escape(first.worker) } })
                    case .report:
                        // The bar lists what waits on a person and a report waits on no one: `queue` never holds one.
                        EmptyView()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The column also holds the greedy conversation: without this a short window squeezes the card's text to one line.
        .fixedSize(horizontal: false, vertical: true)
        .padding(Space.sm)
    }
}
