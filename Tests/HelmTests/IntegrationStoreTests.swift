import Combine
import Testing
@testable import Helm

@MainActor
@Suite struct IntegrationStoreTests {
    private final class Probe {
        var calls = 0
        var status = OptionalIntegrations.Status(
            cadence: .init(present: true, reason: nil), ergo: .init(present: true, reason: nil),
            sleepAgent: .init(present: true, reason: nil))
    }

    @Test func checksOnceAtInitAndOncePerRefresh() {
        let probe = Probe()
        let store = IntegrationStore { probe.calls += 1; return probe.status }
        #expect(probe.calls == 1)
        #expect(store.status == probe.status)
        store.refresh()
        #expect(probe.calls == 2)
    }

    @Test func publishesOnlyWhenTheStatusChanges() {
        let probe = Probe()
        let store = IntegrationStore { probe.status }
        var events = 0
        let sink = store.objectWillChange.sink { events += 1 }
        defer { sink.cancel() }
        store.refresh()
        #expect(events == 0)
        probe.status.cadence = .init(present: false, reason: "gone")
        store.refresh()
        #expect(events == 1)
        #expect(store.status == probe.status)
        probe.status.cadence = .init(present: true, reason: nil)
        store.refresh()
        #expect(events == 2)
        #expect(store.status.cadence.present)
    }
}
