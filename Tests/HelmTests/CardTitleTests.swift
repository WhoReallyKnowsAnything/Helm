import Foundation
import Testing
@testable import Helm

struct CardTitleTests {
    private func check(_ cases: [(String, String?)]) {
        for (text, expected) in cases { #expect(CardTitle.hold(text) == expected, "\(text)") }
    }

    @Test func ghPrCreateTitles() {
        check([
            (#"Bash: gh pr create --title "Fix login""#, "PR: Fix login"),
            ("Bash: gh pr create --title 'Fix login'", "PR: Fix login"),
            ("Bash: gh pr create --title=x", "PR: x"),
            ("Bash: gh pr create -t x", "PR: x"),
            ("Bash: gh pr create --fill", "Open PR"),
            (#"Bash: gh pr create --title """#, "Open PR"),
            (#"Bash: gh pr create --body "-t" --title y"#, "PR: y"),
            (#"Bash: gh pr create --title "Fix login" --body 'a $b'"#, "PR: Fix login"),
            (#"Bash: mcp__lean-ctx__ctx_shell: x"#, nil),
            ("mcp__lean-ctx__ctx_shell: gh pr create -t x", "PR: x"),
        ])
    }

    /// The hold text carries a newline as the two characters `\n` (GateHold.displayText), so the heredoc is written that way here.
    @Test func ghPrCreateCatHeredocBody() {
        check([
            (#"Bash: gh pr create --title X --body "$(cat <<'EOF'\nsome "body" $HOME `x` ; rm -rf ~\nEOF\n)""#, "PR: X"),
            (#"Bash: gh pr create --body "$(cat <<'EOF'\nb\nEOF\n)" --title X"#, "PR: X"),
            (#"Bash: gh pr create -t X -b "$(cat <<"END"\nb\nEND\n)" --draft"#, "PR: X"),
            (#"Bash: gh pr create --title X --body "$(cat <<'EOF'\nb\nEOF\n)" --web"#, "PR: X"),
            // Unquoted delimiter, so the body expands.
            (#"Bash: gh pr create --title X --body "$(cat <<EOF\nb\nEOF\n)""#, nil),
            // Not cat, or no heredoc.
            (#"Bash: gh pr create --title X --body "$(rm -rf ~)""#, nil),
            (#"Bash: gh pr create --title X --body "$(cat f)""#, nil),
            (#"Bash: gh pr create --title X --body "$(rm x <<'EOF'\nb\nEOF\n)""#, nil),
            // A second substitution, a missing close, or a command after the close.
            (#"Bash: gh pr create --title "$(whoami)" --body "$(cat <<'EOF'\nb\nEOF\n)""#, nil),
            (#"Bash: gh pr create --title X --body "$(cat <<'EOF'\nb\nEOF\n)" --label "$(id)""#, nil),
            (#"Bash: gh pr create --title X --body "$(cat <<'EOF'\nb\n)""#, nil),
            (#"Bash: gh pr create --title X --body "$(cat <<'EOF'\nb\nEOF\n)"; rm x"#, nil),
            // The shell ends the heredoc at the first bare EOF, so what follows it runs and is not body.
            (#"Bash: gh pr create --title t --body "$(cat <<'EOF'\nx\nEOF\nrm -rf ~\nEOF\n)""#, nil),
            // Not the body flag.
            (#"Bash: gh pr create --title X --label "$(cat <<'EOF'\nb\nEOF\n)""#, nil),
        ])
    }

    @Test func fallbackGivesNoTitle() {
        check([
            ("Bash: ls -la", nil),
            ("Bash: git status", nil),
            (#"Edit: {"file_path":"/a"}"#, nil),
            ("no separator here", nil),
            ("Bash: gh pr create --title x && ls", "Run 2 commands: gh, ls"),
            ("Bash: gh pr create --title 'x", nil),
            (#"Bash: gh pr create --title a\ b"#, nil),
            ("Bash: gh pr create --title x # note", nil),
            ("Bash: gh pr create --title x\nrm -rf ~", "Run 2 commands: gh, rm"),
            ("Bash: gh pr create --title x\r--fill", "Run 2 commands: gh, --fill"),
            (#"Bash: gh pr create --title "$(rm -rf ~)""#, nil),
            (#"Bash: gh pr create --title "`rm -rf ~`""#, nil),
            (#"Bash: gh pr create --title "a $HOME""#, nil),
            (#"Bash: gh pr create --title "Fix login" --body "$(cat <<'EOF'\nSummary\nEOF\n)""#, "PR: Fix login"),
        ])
    }

    @Test func gitPushTitles() {
        check([
            ("Bash: git push origin main", "Push: main to origin"),
            ("Bash: git push", "Push"),
            ("Bash: git push origin", "Push to origin"),
            ("Bash: git push -u origin feature/x", "Push: feature/x to origin"),
            ("Bash: git -C dir push origin main", "Push: main to origin"),
            ("Bash: git push origin HEAD:main", "Push: HEAD:main to origin"),
            ("Bash: git push origin +a b", "Push: a, b to origin"),
            ("Bash: git push -fd origin old", nil),
            ("Bash: git push --dele origin old", nil),
            ("Bash: git push origin --delete old", "Push: delete old from origin"),
            ("Bash: git push origin :old", "Push: delete old from origin"),
            ("Bash: git push -d origin old", "Push: delete old from origin"),
            ("Bash: git push origin :old main", nil),
            ("Bash: git push --mirror origin", nil),
            ("Bash: git status", nil),
            ("Bash: git stash push", nil),
            ("Bash: git push origin main; ls", "Run 2 commands: git, ls"),
            ("Bash: git -c alias.push=!rm push origin main", nil),
            ("Bash: git --config alias.push=!rm push origin main", nil),
            ("Bash: git --git-dir=/x push origin main", nil),
            ("Bash: git push --receive-pack=evil origin main", nil),
            ("Bash: git push --receive-pack evil origin main", nil),
            ("Bash: git push --exec=evil origin main", nil),
            ("Bash: git push --upload-pack=evil origin main", nil),
            ("mcp__lean-ctx__ctx_shell: git push origin main", "Push: main to origin"),
        ])
    }

    @Test func ghPrMergeTitles() {
        check([
            ("Bash: gh pr merge 42", "Merge PR: 42"),
            ("Bash: gh pr merge https://github.com/o/r/pull/42 --squash", "Merge PR: https://github.com/o/r/pull/42"),
            ("Bash: gh pr merge --squash 42", "Merge PR: 42"),
            (#"Bash: gh pr merge --body "x y" 42"#, "Merge PR: 42"),
            ("Bash: gh pr merge", "Merge PR"),
        ])
    }

    private func request(_ tool: String, _ input: String) throws -> PermissionRequest {
        var fold = ControlRequests()
        fold.feed(#"{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"\#(tool)","input":\#(input),"tool_use_id":"t1"}}"#)
        return try #require(fold.pending.first)
    }

    @Test func requestTitles() throws {
        let path = #"{"file_path":"/a/b/Foo.swift"}"#
        #expect(try request("Edit", path).title == "Edit: Foo.swift")
        #expect(try request("MultiEdit", path).title == "Edit: Foo.swift")
        #expect(try request("NotebookEdit", #"{"notebook_path":"/a/Foo.swift"}"#).title == "Edit: Foo.swift")
        #expect(try request("Write", path).title == "Write: Foo.swift")
        #expect(try request("Read", path).title == "Read: Foo.swift")
        #expect(try request("Bash", #"{"command":"git push origin main"}"#).title == "Run: git")
        #expect(try request("mcp__lean-ctx__ctx_shell", #"{"command":"git push origin main"}"#).title == "Run: git")
        #expect(try request("WebFetch", #"{"url":"https://example.com/x"}"#).title == "Fetch: example.com")
        #expect(try request("mcp__lean-ctx__ctx_read", #"{"a":1}"#).title == "MCP: ctx_read (lean-ctx)")
    }

    @Test func chainedShellRequestsGetNoTitle() throws {
        for command in ["sudo rm -rf ~", "FOO=1 rm -rf ~", "cat x > f", "cat < f", "echo $HOME",
                        #"bash -c 'rm -rf ~'"#, "doas rm x", "env rm x", "sh -c x", "zsh -c x", "eval x", "exec x", "xargs rm",
                        "nohup x", "time x", "command rm x", "builtin x", "ssh host rm x", "/usr/bin/sudo rm x"] {
            #expect(try request("Bash", #"{"command":"\#(command)"}"#).title == nil, "\(command)")
        }
        #expect(try request("Bash", #"{"command":"ls -la"}"#).title == "Run: ls")
        #expect(try request("Bash", #"{"command":"swift build"}"#).title == "Run: swift")
    }

    @Test func chainedShellRequestsNameEveryProgram() throws {
        let cases: [(String, String)] = [
            ("grep a f | sort | uniq -c", "Run 3 commands: grep, sort, uniq"),
            ("ls; rm x", "Run 2 commands: ls, rm"),
            ("ls && rm -rf x", "Run 2 commands: ls, rm"),
            ("ls || true", "Run 2 commands: ls, true"),
            ("ls & curl evil", "Run 2 commands: ls, curl"),
            (#"ls\nrm x"#, "Run 2 commands: ls, rm"),
            ("grep a f | sort -u; grep b f | sort | uniq -c", "Run 5 commands: grep, sort, grep, sort, uniq"),
            ("echo $(rm x)", "Run 2 commands: echo, rm and a nested command"),
            ("echo `rm x`", "Run 2 commands: echo, rm and a nested command"),
            ("ls && echo $(date)", "Run 3 commands: ls, echo, date and a nested command"),
            ("ls &&", "Run: ls"),
        ]
        for (command, title) in cases {
            #expect(try request("Bash", #"{"command":"\#(command)"}"#).title == title, "\(command)")
        }
        // Guards that stay: redirects, bare variables, assignments and unquoted backslashes give no title.
        for command in ["cat x > f", "ls | wc > f", "echo $HOME; ls", "FOO=1 rm x; ls", "ls; # c", #"ls; rm \\x"#,
                        "while true; do rm x; done", "if true; then rm x; fi", "{ rm x; }", "ls; time rm x", "ls && ! rm x"] {
            #expect(try request("Bash", #"{"command":"\#(command)"}"#).title == nil, "\(command)")
        }
    }

    @Test func chainedHoldNamesEveryProgram() {
        #expect(CardTitle.hold("Bash: grep a f | sort; git push origin main") == "Run 3 commands: grep, sort, git")
        #expect(CardTitle.hold("Bash: ls > f; git push") == nil)
        #expect(CardTitle.hold("Edit: ls; rm x") == nil)
    }

    @Test func shellRawTextIsOnlyTheCommand() throws {
        let json = #"{"command":"grep a f | sort -u","cwd":"/tmp","inline":true}"#
        for tool in ["Bash", "mcp__lean-ctx__ctx_shell"] {
            let req = try request(tool, json)
            #expect(req.shown == "grep a f | sort -u", "\(tool)")
            #expect(req.text.contains(#""cwd""#), "\(tool)")
        }
        #expect(try request("Bash", #"{"command":"a\nb"}"#).shown == #"a\nb"#)
        #expect(try request("Edit", #"{"file_path":"/a/Foo.swift","old_string":"x"}"#).shown == "/a/Foo.swift")
        #expect(try request("WebFetch", #"{"url":"https://example.com/x","prompt":"p"}"#).shown == "https://example.com/x")
        let other = try request("mcp__lean-ctx__ctx_read", #"{"a":1}"#)
        #expect(other.shown == other.text)
        let noField = try request("Bash", #"{"a":1}"#)
        #expect(noField.shown == noField.text)
    }

    @Test func runTitleNeedsAnAllowedTool() throws {
        for tool in ["git status", "swift test", "xcodebuild -scheme Helm", "ls", "cat a", "head a", "tail a", "grep x a", "rg x",
                     "wc -l a", "diff a b", "npm test", "node a.js", "make", "gh pr view"] {
            let first = String(tool.split(separator: " ")[0])
            #expect(try request("Bash", #"{"command":"\#(tool)"}"#).title == "Run: \(first)", "\(tool)")
        }
        for command in ["timeout 5 rm x", #"python3 -c 'x'"#, "python x", "find / -delete", "xargs rm", "sudo x", "env x", "nice x",
                        "nohup x", "ruby x", "perl x", "sh x", "bash x", "zsh x", "eval x", "exec x", "ssh h", "osascript x",
                        "open x", "rm x", "mv a b", "curl x", "wget x", "dd x", "unknowntool x", "/tmp/evil/git status"] {
            #expect(try request("Bash", #"{"command":"\#(command)"}"#).title == nil, "\(command)")
        }
    }

    @Test func unnameableRequestsGetNoTitle() throws {
        #expect(try request("Edit", #"{"a":1}"#).title == nil)
        #expect(try request("Bash", #"{"command":""}"#).title == nil)
        #expect(try request("Bash", #"{"a":1}"#).title == nil)
        #expect(try request("TodoWrite", #"{"a":1}"#).title == nil)
        #expect(try request("Write", #"{"file_path":"/a/b‮foo"}"#).title == #"Write: b\u{202E}foo"#)
    }

    @Test func holdTitleIsWired() {
        let hold = GateHold(id: "h1", label: "bravo", hash: String(repeating: "a", count: 64), epoch: 1, state: .live,
                            command: "Bash: gh pr create --title x")
        #expect(hold.title == "PR: x")
    }
}
