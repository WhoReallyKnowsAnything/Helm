import Foundation

/// What one load of the run record gives: the `trace render` figures, or the reason and no figures (D-01).
struct RunRecordResult: Equatable {
    var render: RunRecordRender?
    var reasons: [String] = []
}

enum RunRecordLoader {
    typealias Load = @Sendable (_ project: String) -> RunRecordResult

    /// Runs `trace render` on the whole record.
    static let live: Load = { project in
        switch CadenceLocator.locate() {
        case .failure(let failure): return RunRecordResult(reasons: [failure.reason])
        case .success(let scripts):
            switch RunRecordRender.run(scripts, project: project) {
            case .success(let render): return RunRecordResult(render: render)
            case .failure(let failure): return RunRecordResult(reasons: [failure.reason])
            }
        }
    }
}

/// Loads the run record on open and on `refresh`, and at no other time (D-07): no watcher, no
/// timer, no file read or write. A newer load drops the result of an older one.
@MainActor
final class RunRecordStore: ObservableObject {
    @Published private(set) var result: RunRecordResult?

    private let load: RunRecordLoader.Load
    private var project: String?
    private var generation = 0

    init(load: @escaping RunRecordLoader.Load = RunRecordLoader.live) { self.load = load }

    /// Opens the screen for a project. The returned task is for tests.
    @discardableResult
    func open(project: String?) -> Task<Void, Never>? {
        self.project = project
        result = nil
        return reload()
    }

    @discardableResult
    func refresh() -> Task<Void, Never>? { reload() }

    private func reload() -> Task<Void, Never>? {
        generation += 1
        let current = generation
        guard let project else { return nil }
        let load = load
        return Task { [weak self] in
            let loaded = await Task.detached { load(project) }.value
            self?.finish(loaded, generation: current)
        }
    }

    private func finish(_ loaded: RunRecordResult, generation done: Int) {
        guard done == generation else { return }
        result = loaded
    }
}
