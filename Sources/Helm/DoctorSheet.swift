import SwiftUI

/// One `claude doctor` run behind `/doctor` and `/checkup` (D-58). The runner is injected, so tests start no process.
@MainActor final class DoctorRun: ObservableObject {
    /// SPIKE.md row 53 (validated): the verdict's `command` is `claude doctor`; the runner supplies `claude`.
    static let arguments = ["doctor"]
    static let timeout: TimeInterval = 30

    @Published private(set) var output: String?
    /// "claude doctor exited with status N" after a non-zero exit.
    @Published private(set) var statusLine: String?
    @Published private(set) var running = false
    private let runner: ClaudeCLI.Runner
    private let folder: String

    /// The session folder, the home folder when the session has none yet.
    init(runner: @escaping ClaudeCLI.Runner, cwd: String, home: String) {
        self.runner = runner
        folder = cwd.isEmpty ? home : cwd
    }

    /// Runs doctor once. A press while a run is out does nothing. Returns the failure line, nil on success.
    func run() async -> String? {
        guard !running else { return nil }
        running = true
        defer { running = false }
        do {
            let result = try await runner(Self.arguments, folder, Self.timeout)
            let text = DoctorSheet.clean(result.stdout)
            output = text.isEmpty ? DoctorSheet.clean(result.stderr) : text
            statusLine = result.status == 0 ? nil : "claude doctor exited with status \(result.status)"
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// The `/doctor` content: the text `claude doctor` prints in the session folder, with a Run again button.
struct DoctorSheet: View {
    private static let escapes = try! NSRegularExpression(
        pattern: "\u{1B}\\[[0-?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)")

    /// Output without ANSI escape sequences (CSI and OSC) and without trailing blanks on any line or at the end.
    static func clean(_ text: String) -> String {
        let plain = escapes.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        let lines = plain.components(separatedBy: "\n").map { line -> String in
            var line = line
            while let last = line.last, last.isWhitespace { line.removeLast() }
            return line
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @StateObject private var model: DoctorRun
    @Binding var failure: String?
    @Binding var progress: String?

    init(model: DoctorRun, failure: Binding<String?>, progress: Binding<String?>) {
        _model = StateObject(wrappedValue: model)
        _failure = failure
        _progress = progress
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if let output = model.output {
                if output.isEmpty {
                    Text("claude doctor printed nothing.").kitType(.body).foregroundStyle(Ink.muted)
                } else {
                    OutputArea(text: output)
                }
                if let line = model.statusLine { Text(line).kitType(.meta).foregroundStyle(Ink.textSecondary) }
            }
            HStack {
                Spacer()
                Button("Run Again") { Task { await run() } }.buttonStyle(.kit).disabled(model.running)
            }
        }
        .task { if model.output == nil { await run() } }
    }

    private func run() async {
        guard !model.running else { return }
        failure = nil
        progress = "Running claude doctor"
        failure = await model.run()
        progress = nil
    }
}
