import XCTest
@testable import Helm

final class StageRoutingTests: XCTestCase {
    private func routing() -> StageRouting {
        StageRouting(defaults: UserDefaults(suiteName: "StageRoutingTests.\(UUID().uuidString)")!)
    }

    func testOpusWithXhighOrMaxIsRefused() {
        XCTAssertNotNil(StageRouting.Entry(model: "opus", effort: "xhigh").refusal)
        XCTAssertNotNil(StageRouting.Entry(model: "opus", effort: "max").refusal)
        XCTAssertNil(StageRouting.Entry(model: "opus", effort: "high").refusal)
        XCTAssertNil(StageRouting.Entry(model: "sonnet", effort: "max").refusal)
    }

    /// The stored keys of earlier versions must still be read.
    func testKeysAreUnchanged() {
        XCTAssertEqual(StageRouting.modelKey(StageRouting.agile), "stageRouting.agile.model")
        XCTAssertEqual(StageRouting.effortKey(StageRouting.utility), "stageRouting.utility.effort")
    }

    func testUtilityDefaultIsOpusWithMediumEffort() {
        XCTAssertEqual(routing().utilityEntry(), .init(model: "opus", effort: "medium"))
    }

    func testStoredModelAloneDoesNotGainTheDefaultEffort() {
        let r = routing()
        r.defaults.set("haiku", forKey: StageRouting.modelKey(StageRouting.utility))
        XCTAssertEqual(r.utilityEntry(), .init(model: "haiku", effort: nil))
    }

    func testNoModelWithXhighOrMaxIsRefused() {
        XCTAssertNotNil(StageRouting.Entry(model: nil, effort: "xhigh").refusal)
        XCTAssertNotNil(StageRouting.Entry(model: nil, effort: "max").refusal)
        XCTAssertNil(StageRouting.Entry(model: nil, effort: "high").refusal)
    }

    func testUtilityChangeIsReadBackAndLeavesAgileAlone() {
        let r = routing()
        r.setUtility(.init(model: "haiku", effort: "low"))
        XCTAssertEqual(r.utilityEntry(), .init(model: "haiku", effort: "low"))
        XCTAssertEqual(r.agileEntry(), StageRouting.agileFallback)
    }

    func testStoredNoneNamesNothing() {
        let r = routing()
        r.setUtility(.init(model: nil, effort: nil))
        XCTAssertEqual(r.utilityEntry(), .init(model: nil, effort: nil))
    }

    func testUtilityOpusMaxIsRefused() {
        let r = routing()
        r.setUtility(.init(model: "opus", effort: "max"))
        XCTAssertNotNil(r.utilityEntry().refusal)
    }

    func testAgileDefaultNamesNothing() {
        XCTAssertEqual(routing().agileEntry(), .init(model: nil, effort: nil))
    }

    func testAgileChangeIsReadBackAndIsolated() {
        let r = routing()
        r.setAgile(.init(model: "sonnet", effort: "low"))
        XCTAssertEqual(r.agileEntry(), .init(model: "sonnet", effort: "low"))
        XCTAssertEqual(r.utilityEntry(), StageRouting.utilityFallback)
    }

    func testAgileOpusMaxIsRefused() {
        let r = routing()
        r.setAgile(.init(model: "opus", effort: "max"))
        XCTAssertNotNil(r.agileEntry().refusal)
    }
}
