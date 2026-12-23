import Foundation
@testable import Helm

/// A realistic agile board: a release open, a sprint in build, a Seldon design to hand off and one config key that
/// differs. Only constructs values.
enum WorkflowBoardFixture {
    static let chips = CadenceChips.make(release: "release/v1.2", seldonFolders: [".planning/seldon/board-rework"])

    static let config = CadenceConfig(roles: Dictionary(uniqueKeysWithValues: CadenceConfig.agents.map {
        ($0, CadenceConfig.Role(model: $0 == "cad-planner" ? "opus" : nil, effort: "medium"))
    }))

    static let configCheck = CadenceConfigCheck(rows: CadenceConfigCheck.recommended.enumerated().map { index, entry in
        CadenceConfigCheck.Row(key: entry.key, current: index == 0 ? nil : entry.value, recommended: entry.value,
                               differs: index == 0)
    }, warnings: [])

    static let board = WorkflowBoard(
        title: "Agile project", agile: .success(CadenceAgile(release: "release/v1.2", step: "build", sprint: 3)),
        config: .success(config), configCheck: .success(configCheck), chips: chips)

    static let panel = WorkflowPanel(button: .enabled)
}
