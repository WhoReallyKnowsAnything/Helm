import Foundation
import Testing
@testable import Helm

@Suite struct WorkflowOverlayTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func stamp(secondsAgo: TimeInterval) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return format.string(from: now.addingTimeInterval(-secondsAgo))
    }

    private func row(_ label: String, _ status: String, event: String? = nil, age: TimeInterval = 3600) -> WorkerRow {
        WorkerRow(agentId: label, status: status, taskTitle: nil, lastEvent: event, createdAt: stamp(secondsAgo: age))
    }

    private func held(_ rows: [WorkerRow], live: Set<String> = []) -> WorkflowOverlay.State? {
        WorkflowOverlay.heldState(label: "cad-config", rows: rows, liveLabels: live, now: now)
    }

    @Test func runningRowWithLiveLabelIsRunning() {
        #expect(held([row("cad-config", "running")], live: ["cad-config"]) == .running)
    }

    @Test func oldRunningRowWithNoLiveLabelIsDead() {
        #expect(held([row("cad-config", "running")]) == .dead)
        #expect(WorkflowOverlay.State.dead.holdText == "dead worker")
    }

    @Test func youngRunningRowWithNoLiveLabelIsStartingNotDead() {
        #expect(held([row("cad-config", "running", age: 2)]) == .running)
    }

    @Test func doneRowWaitsForMergeWithOrWithoutLiveLabel() {
        #expect(held([row("cad-config", "done")]) == .waitingForMerge)
        #expect(held([row("cad-config", "done")], live: ["cad-config"]) == .waitingForMerge)
        #expect(held([row("cad-config", "running", event: "done")]) == .waitingForMerge)
    }

    @Test func mergedDeadAndNoRowsGiveNone() {
        #expect(held([row("cad-config", "merged"), row("cad-config", "dead")]) == nil)
        #expect(held([], live: ["cad-config"]) == nil)
    }

    @Test func onlyTheExactLabelHolds() {
        #expect(held([row("cad-config-p1", "running")], live: ["cad-config-p1"]) == nil)
    }

    @Test func precedenceIsWaitingThenRunningThenDead() {
        let dead = row("cad-config", "running"), running = row("cad-config", "running", age: 1)
        #expect(held([dead, running, row("cad-config", "done")]) == .waitingForMerge)
        #expect(held([dead, running]) == .running)
    }

    @Test func missingCreatedAtCountsAsOld() {
        let bare = WorkerRow(agentId: "cad-config", status: "running", taskTitle: nil, lastEvent: nil)
        #expect(held([bare]) == .dead)
    }
}
