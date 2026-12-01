import SwiftUI

/// The `/design-login` sheet (D-82), in the style of `AuthSheet`: nothing is sent on open, and a press sends one
/// `claude_authenticate` (SPIKE.md row 77, validated from the binary, field `loginWithClaudeAi`). The verdict holds no sample
/// answer, so a body holding an `https` link is opened in the browser and any other body is shown as text.
struct DesignLoginSheet: View {
    struct Outcome: Equatable {
        var failure: String?
        var message: String?
    }

    /// The first `https` link among the string values of a JSON body (or in the text itself when it is not JSON).
    /// The scan is by value, never by field name: the verdict records none for the answer.
    static func link(in body: String) -> URL? {
        func strings(_ value: Any) -> [String] {
            if let text = value as? String { return [text] }
            if let list = value as? [Any] { return list.flatMap(strings) }
            if let object = value as? [String: Any] { return object.keys.sorted().flatMap { strings(object[$0]!) } }
            return []
        }
        let parsed = try? JSONSerialization.jsonObject(with: Data(body.utf8), options: [.fragmentsAllowed])
        for text in parsed.map(strings) ?? [body] {
            guard let range = text.range(of: #"https://[^\s"'<>\\]+"#, options: .regularExpression),
                  let url = URL(string: String(text[range])), url.scheme == "https", url.host() != nil else { continue }
            return url
        }
        return nil
    }

    /// Keeps one sign-in request out at a time.
    @MainActor final class Gate {
        private(set) var pending = false

        /// Sends one request and words the answer; nil, with nothing sent, while an earlier press is still out.
        func press(call: AppAction.ControlCall, workspace: WorkspaceOpening) async -> Outcome? {
            guard !pending else { return nil }
            pending = true
            defer { pending = false }
            guard let answer = await call(.claudeAuthenticate, ["loginWithClaudeAi": true]) else {
                return Outcome(failure: AppAction.noAnswerMessage)
            }
            if let error = answer.error { return Outcome(failure: error) }
            let body = answer.body ?? ""
            if let url = link(in: body) {
                workspace.open(url)
                return Outcome(message: "Opened \(url.host() ?? "the sign-in page") in your browser to finish signing in")
            }
            return Outcome(message: body.isEmpty || body == "{}" ? "Sign-in request sent" : body)
        }
    }

    let call: AppAction.ControlCall
    let workspace: WorkspaceOpening
    @Binding var failure: String?
    @Binding var progress: String?
    @State private var gate = Gate()
    @State private var running = false
    /// What the last press answered; tests pass one.
    @State var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            KitNotice(text: "Sign in for design features. If Claude Code answers with a sign-in link, it opens in your browser.") {
                Button("Sign In") { press() }.buttonStyle(.kitPrimary).disabled(running)
            }
            if let message {
                Text(verbatim: message).kitType(.meta).foregroundStyle(Ink.textSecondary)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func press() {
        guard !running else { return }
        running = true
        failure = nil
        message = nil
        progress = "Asking Claude Code to sign in"
        Task {
            defer { running = false; progress = nil }
            guard let outcome = await gate.press(call: call, workspace: workspace) else { return }
            failure = outcome.failure
            message = outcome.message
        }
    }
}
