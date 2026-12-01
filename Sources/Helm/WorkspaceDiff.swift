import Foundation

/// The read-only `/diff` data (D-46): a pure parser for unified diff text and a loader that reads the session folder's `git diff`.
enum WorkspaceDiff {
    enum Kind: Equatable { case hunk, added, removed, context, meta }

    struct Line: Equatable {
        let kind: Kind
        let text: String
    }

    struct Section: Equatable {
        let path: String
        /// Counts cover every line of the file, including ones cut by the line cap.
        var added = 0
        var removed = 0
        var lines: [Line] = []
    }

    struct Parsed: Equatable {
        var sections: [Section] = []
        /// Lines left out because the total passed `maxLines`.
        var more = 0
    }

    enum Result: Equatable {
        case sections(Parsed)
        case clean
        case failure(String)
    }

    struct GitFailure: Error { let reason: String }

    /// Same shape as `AuthFlow.Runner`, so tests start no process.
    typealias Git = @Sendable ([String]) async throws -> (status: Int32, stdout: String, stderr: String)

    /// A huge diff must not freeze the sheet: lines past this total are only counted.
    static let maxLines = 2000

    static let noFolder = "This session has no folder yet. Send a first message, then run /diff"

    static func parse(_ text: String, maxLines: Int = maxLines) -> Parsed {
        var parsed = Parsed()
        var kept = 0
        var inHunk = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("diff --git ") {
                parsed.sections.append(Section(path: path(of: line)))
                inHunk = false
                continue
            }
            guard !parsed.sections.isEmpty else { continue }
            let kind: Kind
            if line.hasPrefix("@@") { kind = .hunk; inHunk = true }
            else if !inHunk || line.hasPrefix("\\") { kind = .meta }
            else if line.hasPrefix("+") { kind = .added }
            else if line.hasPrefix("-") { kind = .removed }
            else { kind = .context }
            let last = parsed.sections.count - 1
            if kind == .added { parsed.sections[last].added += 1 }
            if kind == .removed { parsed.sections[last].removed += 1 }
            if kept < maxLines {
                parsed.sections[last].lines.append(Line(kind: kind, text: line))
                kept += 1
            } else {
                parsed.more += 1
            }
        }
        return parsed
    }

    /// `diff --git a/x b/y` names the file `y`.
    private static func path(of header: String) -> String {
        let rest = header.dropFirst("diff --git ".count)
        if let range = rest.range(of: " b/", options: .backwards) { return String(rest[range.upperBound...]) }
        return String(rest)
    }

    /// Git with arguments that never change the repo, run off the main actor.
    static let defaultGit: Git = { arguments in
        try await Task.detached {
            let result = FolderCheck.runGit(arguments)
            if let reason = result.startError { throw GitFailure(reason: reason) }
            if result.timedOut { throw GitFailure(reason: "git diff did not finish in time.") }
            return (result.status, result.stdout, result.stderr)
        }.value
    }

    /// `control` is the session's own answer (nil when it has none or it failed); text from it means git is not run.
    static func load(folder: String, git: Git = defaultGit, control: (() async -> String?)? = nil) async -> Result {
        guard !folder.isEmpty else { return .failure(noFolder) }
        if let control, let text = await control() { return result(of: text) }
        do {
            let run = try await git(["-C", folder, "diff", "--no-color", "--no-ext-diff"])
            guard run.status == 0 else { return .failure(lastLine(run.stderr) ?? "git exited \(run.status)") }
            return result(of: run.stdout)
        } catch let failure as GitFailure {
            return .failure(failure.reason)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private static func result(of text: String) -> Result {
        text.allSatisfy(\.isWhitespace) ? .clean : .sections(parse(text))
    }

    private static func lastLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init)
    }
}
