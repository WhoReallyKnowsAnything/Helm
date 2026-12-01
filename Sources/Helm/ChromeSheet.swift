import SwiftUI

/// The `/chrome` sheet (D-83), in the style of `ResumeSheet`: one `get_chrome_browsers` request on open (SPIKE.md row 78,
/// validated), one row per browser in the answer, and a Connect button that relaunches the session on its own id with `--chrome`.
/// The only recorded answer is the error "Claude in Chrome is not connected in this session", which is what a session started
/// without `--chrome` says, so an error draws its reason and keeps Connect: Connect is the way out of that state.
struct ChromeSheet: View {
    typealias Relaunch = TeleportSheet.Relaunch

    /// Rows drawn at most; a browser list is a handful.
    static let maxRows = 20

    struct Browser: Equatable, Identifiable {
        let id: Int
        let label: String
    }

    enum Listing: Equatable {
        case browsers([Browser])
        case unavailable(String)
    }

    /// The labels of the first list in a JSON body: a string entry is its own label, an object entry is its string values in
    /// key order. shortcut: the verdict records no success body, so no field name is assumed; pin the browser field once one is recorded.
    static func labels(in body: String) -> [String] {
        func firstList(_ value: Any) -> [Any]? {
            if let list = value as? [Any] { return list }
            guard let object = value as? [String: Any] else { return nil }
            return object.keys.sorted().lazy.compactMap { firstList(object[$0]!) }.first
        }
        func label(_ entry: Any) -> String? {
            if let text = entry as? String { return text.isEmpty ? nil : text }
            guard let object = entry as? [String: Any] else { return nil }
            let parts = object.keys.sorted().compactMap { object[$0] as? String }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(body.utf8), options: [.fragmentsAllowed]),
              let list = firstList(parsed) else { return [] }
        return Array(list.compactMap(label).prefix(maxRows))
    }

    static func listing(_ answer: AppAction.ControlAnswer?) -> Listing {
        guard let answer else { return .unavailable(AppAction.noAnswerMessage) }
        if let error = answer.error { return .unavailable(error) }
        let labels = labels(in: answer.body ?? "")
        return labels.isEmpty ? .unavailable("Claude Code reported no browsers") : .browsers(labels.enumerated().map { Browser(id: $0, label: $1) })
    }

    /// Sends the one `get_chrome_browsers` request.
    static func load(call: AppAction.ControlCall) async -> Listing {
        listing(await call(.getChromeBrowsers, [:]))
    }

    /// The failure line for a refused or failed connect; nil once the relaunch went through. The session's own id is kept, so its
    /// history is. `--chrome` takes no value (row 78's `command` records none), so no browser identifier reaches the launcher.
    @MainActor static func connect(sessionId: String?, relaunch: Relaunch) async -> String? {
        guard let sessionId, !sessionId.isEmpty else { return "Send a first message, then run /chrome" }
        do {
            let flags = try ProjectLauncher.claudeFlagArguments([ProjectLauncher.chromeFlag])
            try await relaunch(sessionId, flags, RelaunchNote(message: "Claude in Chrome is on for this session"))
        } catch {
            return error.localizedDescription
        }
        return nil
    }

    let call: AppAction.ControlCall
    let sessionId: String?
    /// Nil for a session that cannot relaunch (a worker).
    let relaunch: Relaunch?
    @Binding var failure: String?
    @Binding var progress: String?
    let onDone: () -> Void
    /// Nil while the request is out; tests pass one.
    @State var listing: Listing?
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            switch listing {
            case nil: EmptyView()
            case .browsers(let rows)?:
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(rows) { Text($0.label).kitType(.body).foregroundStyle(Ink.text).lineLimit(1) }
                }
                connectControl
            case .unavailable(let reason)?:
                KitNotice(text: reason) { connectControl }
            }
        }
        .task { await load() }
    }

    @ViewBuilder private var connectControl: some View {
        if relaunch == nil {
            Text("Connect is not available for worker sessions.").kitType(.meta).foregroundStyle(Ink.textSecondary)
        } else {
            Button("Connect") { press() }.buttonStyle(.kitPrimary).disabled(running)
        }
    }

    private func load() async {
        guard listing == nil else { return }
        progress = "Asking Claude Code for browsers"
        listing = await Self.load(call: call)
        progress = nil
    }

    private func press() {
        guard let relaunch, !running else { return }
        running = true
        failure = nil
        progress = "Restarting the session"
        let id = sessionId
        Task {
            defer { running = false; progress = nil }
            if let reason = await Self.connect(sessionId: id, relaunch: relaunch) { failure = reason; return }
            onDone()
        }
    }
}
