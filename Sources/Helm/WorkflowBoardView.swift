import SwiftUI

/// The Board tab: the title and the agile panel, the stage action row (Next is the one primary), then the skills. On a
/// failure it shows the reason and nothing else.
struct WorkflowBoardView: View {
    let board: WorkflowBoard?
    let failure: String?
    var panel: WorkflowPanel?
    var message: String?
    /// A label a refused press found held: the Clear offer.
    var held: String?
    var onClear: (String) -> Void = { _ in }
    var onPress: () -> Void = {}
    var onChip: (CadenceChip) -> Void = { _ in }
    /// The state of the held `cad-agile` worker, or nil. Running or waiting for merge turns the agile button off.
    var agileState: WorkflowOverlay.State?
    var onAgile: (String) -> Void = { _ in }
    @State private var brief = ""
    @State private var skill = "/cadence:cad-task"
    @State private var typed = ""
    @State private var idea = ""
    @State private var showDetails = false
    @State private var showConfig = false

    /// Seldon takes text too, but has its own field.
    private static let typedSkills = WorkflowDispatch.skills.filter {
        [.text, .optionalText, .path].contains($0.shape) && $0.skill != WorkflowDispatch.seldonSkill
    }

    private var agileOffReason: String? {
        if let why = panel?.chipsOff { return why }
        if agileState == .running || agileState == .waitingForMerge { return "cad-agile is \(agileState!.holdText)." }
        return nil
    }

    private var primaryReason: String? {
        guard let panel else { return "no next step" }
        if case .off(let why) = panel.button { return why }
        return nil
    }

    private var menuChips: [CadenceChip] {
        board?.chips.filter { $0.skill != WorkflowDispatch.seldonSkill && $0.skill != WorkflowDispatch.agileSkill } ?? []
    }

    var body: some View {
        if let failure {
            KitFooterLine { Text(failure).fixedSize(horizontal: false, vertical: true) }
        } else if let board {
            VStack(alignment: .leading, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(board.title).kitType(.title).foregroundStyle(Ink.text)
                    if let agile = board.agile {
                        WorkflowAgilePanelView(agile: agile)
                    } else {
                        Text("This project is not on Cadence's agile path. Run cad-agile to move it.")
                            .kitType(.body).foregroundStyle(Ink.text)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.md)
                .padding(.top, Space.sm)
                KitStageActionRow(primaryTitle: nextTitle(board), primaryReason: primaryReason,
                                  menuTitle: menuChips.isEmpty ? nil : "Suggested", onPrimary: onPress,
                                  secondary: { EmptyView() }, menu: { chipItems(menuChips) })
                controls(board).padding(.horizontal, Space.md)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func nextTitle(_ board: WorkflowBoard) -> String {
        if case .success(let found)? = board.agile { return "Next: \(found.step)" }
        return "Next"
    }

    @ViewBuilder private func chipItems(_ chips: [CadenceChip]) -> some View {
        ForEach(chips, id: \.label) { chip in
            Button { onChip(chip) } label: {
                Text([chip.label, chip.rule, panel?.utilityText].compactMap { $0 }.joined(separator: "  |  "))
            }
            .disabled(panel?.chipsOff != nil)
        }
    }

    private func controls(_ board: WorkflowBoard) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Button { onAgile(brief) } label: { Text("cad-agile") }
                    .buttonStyle(.kit).disabled(agileOffReason != nil).help(agileOffReason ?? "Run cad-agile")
                TextField("Brief: Seldon design folder (optional)", text: $brief).textFieldStyle(.roundedBorder)
            }
            skillRow
            seldonRows(board)
            if let check = board.configCheck { configCheck(check) }
            details(board)
            if let message { Text(message).kitType(.body).foregroundStyle(Ink.textSecondary) }
            if let held { clearButton(held) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var skillRow: some View {
        let shape = Self.typedSkills.first { $0.skill == skill }?.shape
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let hint = shape == .path ? "Path" : skill == "/cadence:cad-spike" ? "Question" : "Text"
        return HStack(spacing: Space.sm) {
            Picker("Skill", selection: $skill) {
                ForEach(Self.typedSkills, id: \.skill) { Text(WorkflowDispatch.label(skill: $0.skill)).tag($0.skill) }
            }
            .labelsHidden().fixedSize().accessibilityLabel("Skill")
            TextField(shape == .optionalText ? "\(hint) (optional)" : hint, text: $typed).textFieldStyle(.roundedBorder)
            Button { onChip(CadenceChip(skill: skill, argument: text.isEmpty ? nil : text, rule: "")) } label: { Text("Run") }
                .buttonStyle(.kit).disabled(panel?.chipsOff != nil || (text.isEmpty && shape != .optionalText))
                .help([WorkflowDispatch.label(skill: skill), panel?.utilityText].compactMap { $0 }.joined(separator: " | "))
        }
    }

    private func details(_ board: WorkflowBoard) -> some View {
        DisclosureGroup(isExpanded: $showDetails) {
            VStack(alignment: .leading, spacing: Space.xs) {
                switch board.config {
                case .success(let config):
                    ForEach(CadenceConfig.agents, id: \.self) { name in
                        let role = config.roles[name]
                        Text("\(name): \(role.map { "\($0.model ?? "session model") / \($0.effort ?? "default effort")" } ?? "unknown")")
                    }
                case .failure(let problem): Text(problem.reason)
                case nil: EmptyView()
                }
                if let why = panel?.chipsOff { Text(why) }
            }
            .kitType(.meta).foregroundStyle(Ink.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Space.xs)
        } label: {
            Text("Details").kitType(.body).foregroundStyle(Ink.text)
        }
        .kitAnimation(.reveal, value: showDetails)
    }

    /// The Seldon idea field and button (empty text continues a design), then one hand-off button per design folder with an epics.md.
    @ViewBuilder private func seldonRows(_ board: WorkflowBoard) -> some View {
        if let seldon = board.chips.first(where: { $0.skill == WorkflowDispatch.seldonSkill }) {
            HStack(spacing: Space.sm) {
                Button {
                    var chip = seldon
                    let text = idea.trimmingCharacters(in: .whitespacesAndNewlines)
                    chip.argument = text.isEmpty ? nil : text
                    onChip(chip)
                } label: { Text("Seldon") }
                    .buttonStyle(.kit).disabled(panel?.chipsOff != nil)
                    .help([seldon.rule, panel?.utilityText].compactMap { $0 }.joined(separator: " | "))
                TextField("Idea or notes (empty continues the design)", text: $idea).textFieldStyle(.roundedBorder)
            }
        }
        ForEach(board.chips.filter { $0.skill == WorkflowDispatch.agileSkill }, id: \.argument) { chip in
            Button { onChip(chip) } label: { Text("Hand Off \(chip.argument?.components(separatedBy: " ").last ?? "")") }
                .buttonStyle(.kit).disabled(panel?.chipsOff != nil)
                .help(chip.rule)
        }
    }

    @ViewBuilder
    private func configCheck(_ check: Result<CadenceConfigCheck, CadenceLocator.Failure>) -> some View {
        let differing: Int? = { if case .success(let found) = check { return found.rows.filter(\.differs).count } else { return nil } }()
        DisclosureGroup(isExpanded: $showConfig) {
          VStack(alignment: .leading, spacing: Space.xs) {
            switch check {
            case .failure(let problem):
                Text(problem.reason).kitType(.meta).foregroundStyle(Ink.textSecondary)
            case .success(let found):
                let fixOff = panel?.chipsOff != nil || panel?.configHold != nil
                ForEach(found.rows, id: \.key) { row in
                    HStack(spacing: Space.sm) {
                        Text("\(row.differs ? "!" : " ") \(row.key): \(row.current?.text ?? "unset") (recommended \(row.recommended.text))")
                            .kitType(.meta)
                            .foregroundStyle(row.differs ? Ink.waiting : Ink.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let fix = found.fixChip(key: row.key) {
                            Button { onChip(fix) } label: { Text("Fix") }.buttonStyle(.kit).disabled(fixOff)
                        }
                    }
                }
                if let fixAll = found.fixAllChip() {
                    Button { onChip(fixAll) } label: { Text("Fix All") }.buttonStyle(.kit).disabled(fixOff)
                }
                if let hold = panel?.configHold {
                    Text("\(WorkflowStore.configLabel): \(hold.holdText). Fix is off until it is merged or cleared.")
                        .kitType(.meta).foregroundStyle(Ink.textSecondary)
                    clearButton(WorkflowStore.configLabel)
                }
                ForEach(found.warnings, id: \.self) { Text($0).kitType(.meta).foregroundStyle(Ink.waiting) }
            }
          }
          .padding(.top, Space.xs)
        } label: {
            let text = differing.map { $0 == 0 ? "Config: all as recommended" : "Config: \($0) differ" } ?? "Config: unreadable"
            Text(text).kitType(.body).foregroundStyle((differing ?? 1) > 0 ? Ink.waiting : Ink.text)
        }
        .kitAnimation(.reveal, value: showConfig)
    }

    private func clearButton(_ label: String) -> some View {
        Button { onClear(label) } label: { Text("Clear \(label)") }
            .buttonStyle(.kit)
            .help("Stops the worker and frees the label. The branch stays as an orphaned session branch.")
    }
}
