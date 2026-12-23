import Foundation

/// What the board shows for one project.
struct WorkflowBoard: Equatable {
    var title: String
    /// Set only on a Cadence agile project (D-01); nil means not on the agile path. A failed `agile.mjs` run stays in here.
    var agile: Result<CadenceAgile, CadenceLocator.Failure>?
    /// The roles. A failure holds its reason and leaves the rest of the board alone, as the config check does.
    var config: Result<CadenceConfig, CadenceLocator.Failure>?
    /// The config check (CONFIG-01).
    var configCheck: Result<CadenceConfigCheck, CadenceLocator.Failure>?
    /// The suggested-skill chips.
    var chips: [CadenceChip] = []
}

/// One refresh for a project folder. Runs on the store's private queue, never on the main actor.
typealias WorkflowSource = @Sendable (String) -> Result<WorkflowBoard, CadenceLocator.Failure>

/// The selected project's workflow board. Modelled on `WorkerStore`: no timer, a generation counter drops results
/// of a replaced project, and a request during a refresh causes exactly one more refresh.
@MainActor
final class WorkflowStore: ObservableObject {
    @Published private(set) var board: WorkflowBoard?
    @Published private(set) var failure: String?
    /// The Next button and the routing as one value, rebuilt on each refresh. A press reads this, not the settings.
    @Published private(set) var panel: WorkflowPanel?
    /// The state of the held `cad-agile` worker, or nil.
    @Published private(set) var agileState: WorkflowOverlay.State?
    /// Why the last press sent nothing, or what it sent, or nil.
    @Published private(set) var message: String?
    /// Rows whose worker has no live window and is past the starting window, from all rows (the tree shows them as dead).
    @Published private(set) var deadLabels: Set<String> = []
    /// Rows of any state whose window tmux reports gone. Empty until tmux answers, so an unanswered poll counts as live.
    @Published private(set) var endedLabels: Set<String> = []
    /// The label a refused press found already held, for the Clear offer.
    @Published private(set) var held: String?

    private let labels: WorkflowLabels
    private let kill: WorkflowKill
    private let now: () -> Date
    private var rows: [WorkerRow] = []
    private var liveResult: Result<Set<String>, SessionCheckFailure>?
    private var clearing = false
    private let source: WorkflowSource
    private let liveness: WorkflowLiveness
    private let routing: StageRouting
    private let makeDeliver: (String) -> @Sendable (String) -> InboxDelivery.Outcome
    private var model: DispatchModel?
    /// Labels whose line was sent but whose worker row or window has not shown yet, with the send time.
    /// A second send of the same label is refused until the row or window shows, or `pendingTimeout` passes.
    private var pending: [String: Date] = [:]
    static let pendingTimeout: TimeInterval = 60
    private var live = WorkflowLive.checking
    private let queue = DispatchQueue(label: "WorkflowStore.refresh")
    private var project: String?
    private var base: String?
    /// Turns each change under `.planning/` into a refresh request. Released on re-point, which stops the stream.
    private var watcher: ProjectWatcher?
    /// Cadence 6 keeps settings outside `.planning/`.
    private var settingsWatcher: ProjectWatcher?
    private let settingsFile: String
    nonisolated static let liveSettingsFile = NSHomeDirectory() + "/.claude/cadence/config.json"
    private var generation = 0
    private var refreshing = false
    private var refreshAgain = false

    init(source: @escaping WorkflowSource = WorkflowStore.liveSource,
         liveness: @escaping WorkflowLiveness = WorkflowStore.liveLiveness,
         routing: StageRouting = StageRouting(defaults: .standard),
         makeDeliver: @escaping (String) -> @Sendable (String) -> InboxDelivery.Outcome = { base in { InboxDelivery.deliver($0, base: base) } },
         labels: @escaping WorkflowLabels = WorkflowStore.liveLabels,
         kill: @escaping WorkflowKill = WorkflowStore.liveKill,
         now: @escaping () -> Date = Date.init,
         settingsFile: String = WorkflowStore.liveSettingsFile) {
        self.settingsFile = settingsFile
        self.labels = labels
        self.kill = kill
        self.now = now
        self.source = source
        self.liveness = liveness
        self.routing = routing
        self.makeDeliver = makeDeliver
    }

    /// `base` is the project's tmux session, the target of every press.
    func point(at folder: String?, base: String? = nil) {
        guard folder != project || base != self.base else { return }
        self.base = base
        model = base.map { DispatchModel(deliver: makeDeliver($0)) }
        live = .checking
        panel = nil
        message = nil
        rows = []
        liveResult = nil
        if !deadLabels.isEmpty { deadLabels = [] }
        if !endedLabels.isEmpty { endedLabels = [] }
        held = nil
        pending = [:]
        generation += 1
        refreshing = false
        refreshAgain = false
        project = folder
        watcher = folder.map { ProjectWatcher(planningOf: $0) { [weak self] in Task { @MainActor in self?.requestRefresh() } } }
        settingsWatcher = folder.map { _ in ProjectWatcher(file: settingsFile) { [weak self] in Task { @MainActor in self?.requestRefresh() } } }
        if board != nil { board = nil }
        if failure != nil { failure = nil }
        requestRefresh()
    }

    func requestRefresh() {
        guard let project else { return }
        if refreshing {
            refreshAgain = true
            return
        }
        refreshing = true
        let current = generation
        let source = source, liveness = liveness, base = base
        queue.async { [weak self] in
            let outcome = source(project)
            let off = liveness(base)
            Task { @MainActor in self?.finish(outcome, off: off, generation: current) }
        }
    }

    /// Checks the orchestrator window again with no status run (D-10). Called when the window list changes.
    func recheckLive() {
        guard project != nil else { return }
        let current = generation, liveness = liveness, base = base
        queue.async { [weak self] in
            let off = liveness(base)
            Task { @MainActor in
                guard let self, current == self.generation else { return }
                self.live = off.map(WorkflowLive.off) ?? .live
                self.rebuildPanel()
            }
        }
    }

    /// The loaded worker rows. A held label that is no longer held drops its Clear offer.
    func setRows(_ new: [WorkerRow]) {
        guard new != rows else { return }
        rows = new
        if let label = held, heldRow(label) == nil { held = nil }
        pending = pending.filter { heldRow($0.key) == nil }
        recheckWorkers()
    }

    /// Asks tmux which workers' windows are alive, off the main actor, with no status run and no timer.
    func recheckWorkers() {
        guard project != nil else { return }
        let current = generation, labels = labels, base = base
        queue.async { [weak self] in
            let result = labels(base)
            Task { @MainActor in
                guard let self, current == self.generation else { return }
                self.liveResult = result
                self.applyLive()
            }
        }
    }

    private func applyLive() {
        var dead: Set<String> = []
        var ended: Set<String> = []
        var assumed: Set<String>?
        var agile: WorkflowOverlay.State?
        switch liveResult {
        case .success(let live)?:
            assumed = live
            pending = pending.filter { !live.contains($0.key) }
            ended = Set(rows.map(\.agentId)).subtracting(live)
            dead = Set(rows.filter { WorkflowOverlay.state(of: $0, live: live.contains($0.agentId), now: now()) == .dead }.map(\.agentId))
        // Tmux has not answered yet: a held row still gates, so assume every row is live.
        case nil: assumed = Set(rows.map(\.agentId))
        case .failure?: break
        }
        if deadLabels != dead { deadLabels = dead }
        if endedLabels != ended { endedLabels = ended }
        if let live = assumed, board != nil {
            agile = WorkflowOverlay.heldState(label: Self.agileLabel, rows: rows, liveLabels: live, now: now())
        }
        if agileState != agile { agileState = agile }
        rebuildPanel()
    }

    private func rebuildPanel() {
        var liveError: String?
        if case .failure(let failure)? = liveResult { liveError = failure.reason }
        var next = board.map { WorkflowPanel.make(board: $0, live: live, routing: routing, liveError: liveError) }
        // A sent line keeps Next off. Other off reasons stay as they are.
        if case .enabled? = next?.button, isPending(Self.nextLabel) { next?.button = .off(Self.sentLine(Self.nextLabel)) }
        if case .success(let liveLabels)? = liveResult {
            next?.configHold = WorkflowOverlay.heldState(label: Self.configLabel, rows: rows, liveLabels: liveLabels, now: now())
        } else if heldRow(Self.configLabel) != nil {
            next?.configHold = .running
        }
        if panel != next { panel = next }
    }

    static let nextLabel = WorkflowDispatch.label(skill: WorkflowDispatch.nextSkill)
    static let configLabel = WorkflowDispatch.label(skill: WorkflowDispatch.configSkill)
    static let agileLabel = WorkflowDispatch.label(skill: WorkflowDispatch.agileSkill)

    private func heldRow(_ label: String) -> WorkerRow? {
        rows.first { $0.agentId == label && $0.status != "merged" && $0.status != "dead" }
    }

    /// Stops a worker with `dispatch-task.sh --kill`, one run at a time. The branch stays as an orphaned session branch.
    func clear(_ label: String) async {
        guard !clearing, let project else { return }
        clearing = true
        defer { clearing = false }
        let kill = kill
        let run = await Task.detached { kill(label, project) }.value
        if run.failure == nil, run.status == 0 {
            message = nil
            recheckWorkers()
        } else {
            let output = run.output.trimmingCharacters(in: .whitespacesAndNewlines)
            message = "Clear failed for \(label): " + (output.isEmpty ? run.failure.map { "\($0)" } ?? "exit \(run.status)" : output)
        }
    }

    /// The Next button. cad-next runs in the orchestrator session, with the utility routing the board showed.
    func press() async {
        guard let panel, case .enabled = panel.button else { return }
        await deliver(label: Self.nextLabel, WorkflowDispatch.line(skill: WorkflowDispatch.nextSkill, routing: panel.utility))
    }

    /// A chip press. The line comes from the displayed chip and the displayed routing, never from the settings.
    func pressChip(_ chip: CadenceChip) async {
        guard let panel else { return }
        if let why = panel.chipsOff { message = why; return }
        let routing = chip.skill == WorkflowDispatch.agileSkill ? panel.agile : panel.utility
        await deliver(label: chip.label, WorkflowDispatch.line(skill: chip.skill, argument: chip.argument, routing: routing))
    }

    /// The cad-agile press. Blank text is no brief; a bad slug is refused by the line builder, never cleaned.
    func pressAgile(brief: String? = nil) async {
        guard let panel else { return }
        if let why = panel.chipsOff { message = why; return }
        let slug = brief.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let argument = slug.map { "--brief \(WorkflowDispatch.seldonRoot)/\($0)" }
        await deliver(label: Self.agileLabel,
                      WorkflowDispatch.line(skill: WorkflowDispatch.agileSkill, argument: argument, routing: panel.agile))
    }

    private func isPending(_ label: String) -> Bool {
        pending[label].map { now().timeIntervalSince($0) < Self.pendingTimeout } ?? false
    }

    private static func sentLine(_ label: String) -> String { "Sent the line for \(label)." }

    private func deliver(label: String, _ built: Result<String, WorkflowDispatch.Refusal>) async {
        guard let model else { message = "No project session to send to."; return }
        // A stale view must never start a second worker: the rows decide, not the overlay.
        if let row = heldRow(label) {
            held = label
            message = "\(label) is already held (\(row.status)). Nothing was sent. Clear the old worker first."
            return
        }
        switch built {
        case .failure(let refusal):
            message = refusal.message
        case .success(let line):
            if isPending(label) {
                message = "The line for \(label) was already sent. Nothing more was sent."
                return
            }
            await model.sendLine(line)
            if model.sent {
                pending[label] = now()
                message = Self.sentLine(label)
                rebuildPanel()
                // The button returns at the timeout with no other event.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Self.pendingTimeout + 1))
                    self?.rebuildPanel()
                }
            } else {
                message = model.message
            }
        }
    }

    private func finish(_ outcome: Result<WorkflowBoard, CadenceLocator.Failure>, off: String?, generation done: Int) {
        guard done == generation else { return }
        refreshing = false
        live = off.map(WorkflowLive.off) ?? .live
        defer { applyLive() }
        switch outcome {
        case .success(let next):
            if board != next { board = next }
            if failure != nil { failure = nil }
        case .failure(let problem):
            // On any failure the board shows the reason and nothing else.
            if board != nil { board = nil }
            if failure != problem.reason { failure = problem.reason }
        }
        if refreshAgain {
            refreshAgain = false
            requestRefresh()
        }
    }

    /// The live stage-worker windows of the base session, or the reason tmux could not be asked.
    nonisolated static let liveLabels: WorkflowLabels = { base in
        guard let base else { return .failure(.init(reason: "No project session to ask about workers.")) }
        return WorkerLiveness.liveLabels(base: base)
    }

    nonisolated static let liveKill: WorkflowKill = { label, folder in
        do {
            return MergeReview.kill(label: label, folder: folder, environment: try MergeReview.environment())
        } catch {
            return MergeReview.Run(output: "", status: -1, failure: .didNotStart(error.localizedDescription))
        }
    }

    /// A dashboard window must be live in the base session. Nil means yes, else the reason the button is off.
    nonisolated static let liveLiveness: WorkflowLiveness = { base in
        guard let base else { return "No orchestrator window to send to." }
        do {
            guard let windows = try ProjectSession.liveWindows(base: base), windows.contains(where: { $0.name == "dashboard" }) else {
                return "No orchestrator window to send to for \(base)."
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// The `.planning` check, then the locator, then the board.
    static let liveSource: WorkflowSource = { project in
        guard FileManager.default.fileExists(atPath: project + "/.planning") else {
            return .failure(.init(reason: "This project has no .planning folder, so it has no Cadence workflow."))
        }
        return CadenceLocator.locate().map { liveBoard($0, project: project) }
    }

    /// `agile.mjs` runs only on an agile project (D-03). The config and its check run for every project.
    nonisolated static func liveBoard(_ scripts: CadenceLocator.Scripts, project: String) -> WorkflowBoard {
        let agile = CadenceAgile.isAgile(project: project) ? CadenceAgile.run(scripts, project: project) : nil
        let release = agile.flatMap { try? $0.get().release }
        return WorkflowBoard(
            title: agile == nil ? "Cadence project" : "Agile project", agile: agile,
            config: CadenceConfig.run(scripts, project: project),
            configCheck: CadenceConfigCheck.run(scripts, project: project),
            chips: CadenceChips.make(release: release, seldonFolders: CadenceChips.seldonFolders(project: project)))
    }
}


/// Whether the project's orchestrator window is there to receive a line. Checked on each refresh (D-10).
enum WorkflowLive: Equatable {
    case checking, live
    case off(String)
}

/// Asks tmux about one base session, off the main actor. Nil means a dashboard window exists; else the reason.
typealias WorkflowLiveness = @Sendable (_ base: String?) -> String?

/// The fix chips of the displayed config check. A fix is a chip press: the line comes from the chip table, so the
/// app writes no config and builds no second line shape.
extension CadenceConfigCheck {
    private func chip(_ rows: [Row]) -> CadenceChip {
        CadenceChip(skill: WorkflowDispatch.configSkill,
                    argument: rows.map { "\($0.key)=\($0.recommended.text)" }.joined(separator: " "),
                    rule: "config check: " + rows.map(\.key).joined(separator: ", "))
    }

    /// The fix for one flagged key, nil for a key that is not flagged.
    func fixChip(key: String) -> CadenceChip? {
        rows.first { $0.key == key && $0.differs }.map { chip([$0]) }
    }

    /// One chip holding every flagged pair in table order, nil unless 2 or more are flagged.
    func fixAllChip() -> CadenceChip? {
        let flagged = rows.filter(\.differs)
        return flagged.count >= 2 ? chip(flagged) : nil
    }
}

/// The live stage-worker window names of one base session, or why tmux could not be asked.
typealias WorkflowLabels = @Sendable (_ base: String?) -> Result<Set<String>, SessionCheckFailure>

/// Runs the `--kill` for one label in one project folder.
typealias WorkflowKill = @Sendable (_ label: String, _ folder: String) -> MergeReview.Run

/// What the board shows beside the Next button, as one value. A press reads this value, never the settings.
struct WorkflowPanel: Equatable {
    enum Button: Equatable {
        case enabled
        case off(String)
    }

    var button: Button
    /// The routing of every press but cad-agile, as read when the panel was built.
    var utility = StageRouting.utilityFallback
    /// The cad-agile routing, as read when the panel was built.
    var agile = StageRouting.agileFallback
    /// Why every chip is off (no live orchestrator window), or nil.
    var chipsOff: String?
    /// The state of a held `cad-config` worker, or nil. While set, the config fix buttons are off.
    var configHold: WorkflowOverlay.State?

    var utilityText: String {
        "utility: \(utility.model ?? "default model")" + (utility.effort.map { " / \($0)" } ?? "")
    }

    static func make(board: WorkflowBoard, live: WorkflowLive, routing: StageRouting, liveError: String? = nil) -> WorkflowPanel {
        var chipsOff = liveError
        if chipsOff == nil {
            switch live {
            case .live: break
            case .checking: chipsOff = "Checking for the orchestrator window."
            case .off(let why): chipsOff = why
            }
        }
        let button: Button
        switch board.agile {
        case nil: button = .off("This project is not on Cadence's agile path.")
        case .failure(let problem): button = .off(problem.reason)
        case .success(let found) where found.step == "nothing": button = .off("Nothing waits.")
        case .success: button = chipsOff.map(Button.off) ?? .enabled
        }
        return WorkflowPanel(button: button, utility: routing.utilityEntry(), agile: routing.agileEntry(), chipsOff: chipsOff)
    }
}
