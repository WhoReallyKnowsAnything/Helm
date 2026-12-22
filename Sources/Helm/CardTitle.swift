import Foundation

/// Plain-words titles for approval cards. Pure functions: no disk, no state. A title is a label only (D-03): nil means the
/// card stays as it is today, and the raw command is always shown under any title.
enum CardTitle {
    /// The tools whose op text is a shell command line.
    private static let shellTools: Set<String> = ["Bash", "mcp__lean-ctx__ctx_shell"]

    /// `text` is a hold's `<tool>: <command>` as `GateHold.displayText` made it, so a title taken from it needs no second escape.
    static func hold(_ text: String) -> String? {
        // Only the first ": " splits the tool name; any other tool or a text without one gives no title.
        guard let split = text.range(of: ": "), shellTools.contains(String(text[..<split.lowerBound])) else { return nil }
        let command = String(text[split.upperBound...])
        guard let words = words(withoutCatHeredoc(command)) else { return chain(command) }
        if words.starts(with: ["gh", "pr", "create"]) { return create(Array(words.dropFirst(3))) }
        if words.starts(with: ["gh", "pr", "merge"]) { return merge(Array(words.dropFirst(3))) }
        if words.first == "git" { return push(Array(words.dropFirst())) }
        return nil
    }

    /// The one `$(` shape a title accepts: `--body "$(cat <<'EOF'` newline, text, newline `EOF` newline `)"`, with a quoted
    /// delimiter so the text is literal. The newlines are the two characters `\n` (GateHold.displayText). The whole value becomes
    /// the plain word `heredoc`; nothing else is rewritten, so any other `$(` still fails in `words`.
    /// shortcut: a body with a typed `\nEOF\n` (backslash-n, not a newline) is read as the end, so the card gets no title; upgrade if common.
    private static func withoutCatHeredoc(_ text: String) -> String {
        let open = #""$(cat <<"#
        guard let start = text.range(of: open),
              text[..<start.lowerBound].hasSuffix(" --body ") || text[..<start.lowerBound].hasSuffix(" -b ") else { return text }
        var rest = text[start.upperBound...]
        guard let quote = rest.first, quote == "'" || quote == "\"" else { return text }
        rest = rest.dropFirst()
        let delimiter = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        guard !delimiter.isEmpty else { return text }
        rest = rest.dropFirst(delimiter.count)
        guard rest.first == quote, rest.dropFirst().hasPrefix(#"\n"#) else { return text }
        let body = rest.dropFirst(3)
        // The shell ends the heredoc at the FIRST bare delimiter line, so `)"` must follow that line, not a later one.
        guard let close = body.range(of: #"\n"# + delimiter + #"\n"#), body[close.upperBound...].hasPrefix(#")""#) else { return text }
        let tail = body[close.upperBound...].dropFirst(2)
        return String(text[..<start.lowerBound]) + "heredoc" + String(tail)
    }

    /// A title for a command line with more than one program: every program word as written, never just the first, so the
    /// title cannot understate. The title lists, it does not vouch. Nil for a redirect, a bare `$`, an unquoted backslash, a
    /// comment, an open quote, a `$(` or backtick inside double quotes, or a segment that starts with `NAME=value`.
    /// shortcut: `2>&1` and other redirects give no title, and a `$(` inside double quotes gives none; upgrade if that is common.
    static func chain(_ command: String) -> String? {
        let chars = Array(command)
        var names: [String] = []
        var first: String?
        var word = ""
        var inWord = false
        var nested = false
        var i = 0
        func endWord() {
            if inWord, first == nil { first = word }
            word = ""
            inWord = false
        }
        func endSegment() -> Bool {
            endWord()
            defer { first = nil }
            guard let head = first else { return true }
            if let eq = head.firstIndex(of: "="), let lead = head.first, lead.isLetter || lead == "_",
               head[..<eq].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) { return false }
            // A keyword or grouping word hides the command after it, so the title would understate.
            if ["if", "then", "else", "elif", "fi", "while", "until", "for", "do", "done", "case", "esac", "select", "function",
                "time", "coproc", "{", "}", "!", "[["].contains(head) { return false }
            names.append(head)
            return true
        }
        while i < chars.count {
            let c = chars[i]
            i += 1
            switch c {
            case " ", "\t": endWord()
            case "'":
                inWord = true
                guard let end = chars[i...].firstIndex(of: "'") else { return nil }
                word += String(chars[i..<end])
                i = end + 1
            case "\"":
                inWord = true
                var closed = false
                while i < chars.count {
                    let d = chars[i]
                    i += 1
                    if d == "\"" { closed = true; break }
                    if d == "$" || d == "`" { return nil }
                    if d == "\\", i < chars.count, chars[i] == "\"" || chars[i] == "\\" { word.append(chars[i]); i += 1 } else { word.append(d) }
                }
                if !closed { return nil }
            case ";", "&", "|", "(", ")", "\n", "\r":
                if !endSegment() { return nil }
            case "$":
                guard i < chars.count, chars[i] == "(" else { return nil }
                nested = true
                i += 1
                if !endSegment() { return nil }
            case "`":
                nested = true
                if !endSegment() { return nil }
            case "<", ">", "\\": return nil
            case "#" where !inWord: return nil
            default:
                inWord = true
                word.append(c)
            }
        }
        if !endSegment() || names.isEmpty { return nil }
        if names.count == 1 && !nested { return "Run: \(names[0])" }
        return "Run \(names.count) commands: \(names.joined(separator: ", "))" + (nested ? " and a nested command" : "")
    }

    /// `rest` is what follows `gh pr merge`. The word is the number, URL or branch as written; the PR's real title is not looked up.
    private static func merge(_ rest: [String]) -> String {
        let takesValue: Set<String> = ["-b", "--body", "-t", "--subject", "-F", "--body-file", "-A", "--author-email",
                                       "--match-head-commit", "-R", "--repo"]
        var i = 0
        while i < rest.count {
            if takesValue.contains(rest[i]) { i += 2; continue }
            if !rest[i].hasPrefix("-") { return "Merge PR: \(rest[i])" }
            i += 1
        }
        return "Merge PR"
    }

    /// `rest` is what follows `git`. Nil unless the subcommand is `push` and every option is a known plain flag, so a delete is never hidden.
    private static func push(_ rest: [String]) -> String? {
        var i = 0
        // Skip `-C <path>` pairs. `-c <key=value>` can run a command (alias.push=!...), so it falls through to nil, as do --config and --git-dir.
        while i < rest.count, rest[i] == "-C" { i += 2 }
        guard i < rest.count, rest[i] == "push" else { return nil }
        i += 1
        let plain: Set<String> = ["-u", "--set-upstream", "-f", "--force", "--force-with-lease", "--no-verify", "-n", "--dry-run",
                                  "-q", "--quiet", "-v", "--verbose", "--tags", "--follow-tags", "--atomic", "--no-thin", "--thin",
                                  "--progress", "--delete", "-d"]
        // --receive-pack, --exec and --upload-pack run a program on the other side, so they are unlisted and give nil.
        let takesValue: Set<String> = ["-o", "--push-option", "--repo"]
        let valueForms = ["--push-option=", "--repo=", "--force-with-lease="]
        var deleteFlag = false
        var positional: [String] = []
        while i < rest.count {
            let word = rest[i]
            i += 1
            if takesValue.contains(word) { i += 1; continue }
            if word.hasPrefix("-") {
                // Combined short flags (-fd), abbreviations (--dele), --mirror and --prune are not listed, so they give nil.
                if word == "--delete" || word == "-d" { deleteFlag = true }
                else if !plain.contains(word) && !valueForms.contains(where: word.hasPrefix) { return nil }
            } else {
                positional.append(word)
            }
        }
        guard let remote = positional.first else { return deleteFlag ? nil : "Push" }
        let refs = positional.dropFirst().map { $0.hasPrefix("+") ? String($0.dropFirst()) : $0 }
        if refs.isEmpty { return deleteFlag ? nil : "Push to \(remote)" }
        let deletes = refs.map { deleteFlag || $0.hasPrefix(":") }
        let names = refs.map { $0.hasPrefix(":") ? String($0.dropFirst()) : $0 }
        if names.contains(where: \.isEmpty) { return nil }
        if deletes.allSatisfy({ $0 }) { return "Push: delete \(names.joined(separator: ", ")) from \(remote)" }
        if deletes.contains(true) { return nil }
        return "Push: \(names.joined(separator: ", ")) to \(remote)"
    }

    /// Shell words, or nil when the line is not one plain command: a chain, a pipe, a redirect, a substitution outside
    /// quotes, an unquoted backslash, a comment or an open quote. Nil, never a partial title (AC5).
    /// shortcut: a body holding a raw double quote inside a quoted heredoc can break the split and the card shows no title; upgrade if that is common.
    static func words(_ text: String) -> [String]? {
        let chars = Array(text)
        var out: [String] = []
        var current = ""
        var inWord = false
        var i = 0
        while i < chars.count {
            let c = chars[i]
            i += 1
            switch c {
            case " ", "\t":
                if inWord { out.append(current); current = ""; inWord = false }
            case "'":
                // Single quotes are literal up to the next single quote.
                inWord = true
                guard let end = chars[i...].firstIndex(of: "'") else { return nil }
                current += String(chars[i..<end])
                i = end + 1
            case "\"":
                // Double quotes: only backslash-quote and backslash-backslash are escapes; any other backslash stays as written,
                // which is how an escaped newline inside a quoted body survives.
                inWord = true
                var closed = false
                while i < chars.count {
                    let d = chars[i]
                    i += 1
                    if d == "\"" { closed = true; break }
                    // The shell expands `$` and a backtick inside double quotes, so the text is not what runs.
                    if d == "$" || d == "`" { return nil }
                    if d == "\\", i < chars.count, chars[i] == "\"" || chars[i] == "\\" {
                        current.append(chars[i])
                        i += 1
                    } else {
                        current.append(d)
                    }
                }
                if !closed { return nil }
            case ";", "&", "|", "(", ")", "<", ">", "`", "\\", "\n", "\r":
                return nil
            case "#" where !inWord:
                return nil
            default:
                inWord = true
                current.append(c)
            }
        }
        if inWord { out.append(current) }
        return out
    }

    /// `rest` is what follows `gh pr create`. A flag's value is the next word, so a body that reads `-t` is not a title.
    private static func create(_ rest: [String]) -> String {
        var i = 0
        while i < rest.count {
            let word = rest[i]
            if word == "--title" || word == "-t" {
                return titled("PR", rest.indices.contains(i + 1) ? rest[i + 1] : "")
            }
            if word.hasPrefix("--title=") { return titled("PR", String(word.dropFirst("--title=".count))) }
            i += ["--body", "-b", "--body-file", "-F"].contains(word) ? 2 : 1
        }
        return "Open PR"
    }

    /// `<head>: <value>`, or `Open PR` when the value is empty.
    private static func titled(_ head: String, _ value: String) -> String {
        value.isEmpty ? "Open PR" : "\(head): \(value)"
    }
}

extension GateHold {
    /// A plain title for the card, or nil when Helm cannot name the request.
    var title: String? { cap?.title(label: label) ?? CardTitle.hold(command) }
}

extension PermissionRequest {
    /// A plain title built from the tool and its input, or nil when Helm cannot name the request (D-03).
    /// A chained or nested shell command names every program in it: a title naming only its first word would understate what is approved.
    var title: String? {
        guard let fields = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else { return nil }
        func text(_ key: String) -> String? { fields[key] as? String }
        func file(_ key: String, _ verb: String) -> String? {
            guard let path = text(key) else { return nil }
            let name = (path as NSString).lastPathComponent
            return name.isEmpty ? nil : "\(verb): \(name)"
        }
        let made: String?
        switch toolName {
        case "Edit", "MultiEdit": made = file("file_path", "Edit")
        case "NotebookEdit": made = file("notebook_path", "Edit")
        case "Write": made = file("file_path", "Write")
        case "Read": made = file("file_path", "Read")
        case "Bash", "mcp__lean-ctx__ctx_shell":
            let command = text("command")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // Any shell metacharacter gives the chain title (CardTitle.chain). A single command whose first word is not on the plain-tool list (launchers and tools that run or delete other
            // things are never listed), gives no title. The word is matched as written, so a path to a tool is not a match.
            let chained = [";", "|", "&", "<", ">", "$", "`", "\n", "\r"].contains { command.contains($0) }
            let allowed: Set<String> = ["git", "swift", "xcodebuild", "ls", "cat", "head", "tail", "grep", "rg", "wc", "diff", "npm",
                                        "node", "make", "gh"]
            if chained { made = CardTitle.chain(command) } else if let first = command.split(whereSeparator: \.isWhitespace).first,
                                              allowed.contains(String(first)) {
                made = "Run: \(first)"
            } else { made = nil }
        case "WebFetch":
            made = text("url").flatMap { URL(string: $0)?.host }.flatMap { $0.isEmpty ? nil : "Fetch: \($0)" }
        default:
            let parts = toolName.components(separatedBy: "__")
            made = parts.count == 3 && parts[0] == "mcp" && !parts[1].isEmpty && !parts[2].isEmpty
                ? "MCP: \(parts[2]) (\(parts[1]))" : nil
        }
        return made.map { GateHold.displayText($0) }
    }
}

extension PermissionRequest {
    /// What the card shows as the raw part: the one field a person decides on (the command, the file path or the URL), escaped
    /// the same way as `text`. Any other tool, or a missing or empty field, shows `text`. `text` stays the whole input (D-02).
    var shown: String {
        let key: String
        switch toolName {
        case "Bash", "mcp__lean-ctx__ctx_shell": key = "command"
        case "Edit", "MultiEdit", "Write", "Read": key = "file_path"
        case "NotebookEdit": key = "notebook_path"
        case "WebFetch": key = "url"
        default: return text
        }
        guard let fields = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              let value = fields[key] as? String, !value.isEmpty else { return text }
        return GateHold.displayText(value)
    }
}
