import Foundation

/// One suggested skill on the board, with the rule that raised it (D-04). Display data only: a press builds its line
/// from the skill table in `WorkflowDispatch`.
struct CadenceChip: Equatable {
    var skill: String
    var argument: String?
    var rule: String

    var label: String { WorkflowDispatch.label(skill: skill) }
}

/// The chip rules as pure functions of the board state. No state is kept, so a chip stays while its rule holds.
enum CadenceChips {
    static func make(release: String?, seldonFolders: [String]) -> [CadenceChip] {
        var chips: [CadenceChip] = []
        if let release {
            chips.append(CadenceChip(skill: WorkflowDispatch.releaseSkill, rule: "board rule: \(release) is open"))
        }
        chips.append(CadenceChip(skill: WorkflowDispatch.landSkill, rule: "board rule: lands the work from the main checkout"))
        chips.append(CadenceChip(skill: WorkflowDispatch.docsVerifySkill, rule: "board rule: reports docs claims as accurate, stale or unverifiable"))
        // The idea is typed on the board, so this chip has no argument until a press.
        chips.append(CadenceChip(skill: WorkflowDispatch.seldonSkill, rule: "board rule: designs the project with Seldon"))
        for folder in seldonFolders {
            chips.append(CadenceChip(skill: WorkflowDispatch.agileSkill, argument: "--brief " + folder,
                                     rule: "board rule: \(folder) holds an epics.md"))
        }
        return chips
    }

    /// The design folders that hold an `epics.md`: `.planning/seldon` itself, then each `.planning/seldon/<slug>` in name
    /// order. A folder name outside `[a-z0-9-]+` is skipped, since the hand-off would refuse it.
    static func seldonFolders(project: String) -> [String] {
        let root = WorkflowDispatch.seldonRoot
        let fm = FileManager.default
        var found: [String] = []
        if fm.fileExists(atPath: "\(project)/\(root)/epics.md") { found.append(root) }
        let names = ((try? fm.contentsOfDirectory(atPath: "\(project)/\(root)")) ?? []).sorted()
        for name in names where WorkflowDispatch.isSeldonFolder("\(root)/\(name)") && fm.fileExists(atPath: "\(project)/\(root)/\(name)/epics.md") {
            found.append("\(root)/\(name)")
        }
        return found
    }
}
