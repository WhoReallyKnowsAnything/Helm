import Combine
import Foundation
import os

/// Renews a main chat's 1-hour prompt cache: after 55 idle minutes it runs one small read-only fork of the chat.
/// A turn that waits on an approval or question card has no `result` yet, so `waitsForUser` covers it. Callers pass
/// only live dashboard windows, so ended chats and workers never get here.
@MainActor final class WarmUp {
    static let shared = WarmUp()
    static let idle: TimeInterval = 55 * 60
    /// After this the 1-hour cache is gone and a warm-up would pay for a full write (the Mac slept, say).
    static let latest: TimeInterval = 59 * 60
    /// More than this means the fork missed the chat's cache, so the session gets no more warm-ups.
    static let writeLimit = 20_000
    static let timeout: TimeInterval = 120

    struct Chat: Equatable { let folder: String; let outLog: String }

    private struct Output: Decodable {
        struct Usage: Decodable { let cache_read_input_tokens: Int; let cache_creation_input_tokens: Int }
        let usage: Usage
    }

    private let defaults: UserDefaults
    private let runner: ClaudeCLI.Runner?
    private let log: (String) -> Void
    private var tasks: [String: Task<Void, Never>] = [:]
    private let forkFolder: String
    private var ticks: AnyCancellable?

    init(defaults: UserDefaults = .standard, runner: ClaudeCLI.Runner? = nil,
         log: @escaping (String) -> Void = { Logger(subsystem: "Helm", category: "warm-up").notice("\($0, privacy: .public)") },
         forkFolder: String = ForkLaunch.defaultFolder) {
        self.defaults = defaults
        self.runner = runner
        self.log = log
        self.forkFolder = forkFolder
    }

    /// On the store's tick, not a view's `onChange`, so it runs with the window hidden.
    func follow(_ sessions: SessionStore, _ logs: OpenProjectLogs, _ status: SessionStatusStore) {
        ticks = sessions.$tick.sink { [weak self] _ in
            self?.check(Self.chats(snapshot: sessions.snapshot, states: logs.states), entries: status.entries, now: Date())
        }
    }

    /// One per row with a `dashboard` window, whose path is the chat's folder.
    static func chats(snapshot: TmuxSnapshot, states: [String: WorkerState]) -> [Chat] {
        snapshot.rows.compactMap { row in
            guard let folder = snapshot.windows.first(where: { $0.session == row.id && $0.name == "dashboard" })?.path,
                  let outLog = row.isRootSession ? WorkerState.rootDashboardPaths().out : states[folder]?.dashboardOutPath
            else { return nil }
            return Chat(folder: folder, outLog: outLog)
        }
    }

    /// One warm-up per turn, kept in the defaults so an app restart does not send a second one.
    func check(_ chats: [Chat], entries: [String: SessionStatusStore.Entry], now: Date) {
        for chat in chats {
            guard let fold = entries[chat.outLog]?.fold, fold.waitsForUser, let turn = fold.lastTurn,
                  // A switched chat misses the cache at its next message anyway, and a fork on either model is waste.
                  fold.model == turn.model else { continue }
            let idle = now.timeIntervalSince(turn.ended)
            let sentKey = "warmUpSent:" + chat.outLog, stoppedKey = "warmUpStopped:" + chat.outLog
            guard idle >= Self.idle, idle < Self.latest,
                  defaults.double(forKey: sentKey) != turn.ended.timeIntervalSince1970,
                  defaults.string(forKey: stoppedKey) != turn.session,
                  let launch = ForkLaunch(outLog: chat.outLog, folder: forkFolder) else { continue }
            // Before the run: a later tick must not start a second one, and a failed run is not retried.
            defaults.set(turn.ended.timeIntervalSince1970, forKey: sentKey)
            let runner = runner ?? ClaudeCLI.real(adding: launch.environment)
            let arguments = launch.arguments(parent: turn.session, model: fold.model, effort: fold.effort)
                + ["--output-format", "json", "Reply with the single word OK. Do not use any tools."]
            tasks[chat.outLog] = Task {
                defer { tasks[chat.outLog] = nil }
                let name = (chat.folder as NSString).lastPathComponent
                do {
                    let result = try await runner(arguments, chat.folder, Self.timeout)
                    guard result.status == 0,
                          let usage = try? JSONDecoder().decode(Output.self, from: Data(result.stdout.utf8)).usage else {
                        return fail(name, ClaudeCLI.lastLine(result.stderr) ?? "no cache counts")
                    }
                    let wrote = usage.cache_creation_input_tokens
                    log("warm-up \(name): read \(usage.cache_read_input_tokens) wrote \(wrote)")
                    if wrote > Self.writeLimit {
                        log("warm-up \(name): wrote over \(Self.writeLimit), stopped for this session")
                        defaults.set(turn.session, forKey: stoppedKey)
                    }
                } catch {
                    fail(name, error.localizedDescription)
                }
            }
        }
    }

    private func fail(_ name: String, _ reason: String) {
        log("warm-up \(name) failed: " + reason.prefix(200))
    }

    /// Returns when the started runs have ended. For tests.
    func finished() async {
        for task in tasks.values { await task.value }
    }
}
