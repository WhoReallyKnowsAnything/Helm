import Foundation

/// Publishes the optional-integration check. Runs once when built and again on `refresh()` (a project opening);
/// no timer, no watcher, no async work (D-06, D-17).
@MainActor
final class IntegrationStore: ObservableObject {
    @Published private(set) var status: OptionalIntegrations.Status
    private let check: () -> OptionalIntegrations.Status

    init(check: @escaping () -> OptionalIntegrations.Status = { OptionalIntegrations.check() }) {
        self.check = check
        status = check()
    }

    /// Re-runs the check. An unchanged result publishes nothing.
    func refresh() {
        let next = check()
        if next != status { status = next }
    }
}
