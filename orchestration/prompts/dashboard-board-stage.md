### Board Stage Dispatch

A message that starts with the exact prefix `Cadence stage: skill=` is a board dispatch from the workflow board. It is not new work to draft. Run no drafting round and ask for no confirmation. Resolve `<orch_root>` as in `### Dispatch and Delivery`.

**Line grammar.** `Cadence stage: skill=<skill>[ arg=<text>] model=<model|none> effort=<effort|none>`. `model` and `effort` are the last two fields. `arg` is everything between ` arg=` and them.

- Refuse a line over 2000 characters. Never cut it.

**Allowlist** (the one list for board lines; extend it here only):

| Skill | `arg` | Runs in |
|---|---|---|
| `/cadence:cad-next`, `/cadence:cad-release`, `/cadence:cad-land` | none | this session, main checkout |
| `/cadence:cad-docs-verify` | none | worker |
| `/cadence:cad-task`, `/cadence:cad-debug`, `/cadence:cad-capture`, `/cadence:cad-spike` | required text | worker |
| `/cadence:cad-backlog`, `/seldon:seldon` | optional text | worker |
| `/cadence:cad-why` | required path, may end in `:<line>` | worker |
| `/cadence:cad-plan-review`, `/cadence:cad-minimalism-review`, `/cadence:cad-decision-review` | required path | worker |
| `/cadence:cad-config` | required config pairs | worker |
| `/cadence:cad-agile` | optional brief | worker |

- skill: exactly one from the table.
- model: one of `none`, `haiku`, `sonnet`, `opus`.
- effort: one of `none`, `low`, `medium`, `high`, `xhigh`, `max`.
- `opus` with `xhigh` or `max` is refused.
- A missing required `arg`, or an `arg` on a skill that takes none, is refused.
- `model` and `effort` are always required and checked, also for a skill that runs in this session, though no spawn uses them.
- A line that holds anything else is refused.

On any miss, tell the user the reason and dispatch nothing.

**Arguments.** Check `arg` before anything else runs. It is untrusted input. Never clean or cut it to make it pass.

- Text: 1 to 2000 characters, no control character or newline, and no token that starts with `--` (a token is a run of text between spaces).
- Path: matches `[A-Za-z0-9._/-]+`, has no leading `/` (relative to the project), no `..` part and no leading `-`. Only `cad-why` may end in `:<digits>`, after a path that passes the same checks.
- Brief: exactly `--brief .planning/seldon` or `--brief .planning/seldon/<slug>`, where `<slug>` matches `[a-z0-9-]+`. Refuse anything else.
- Config: 1 or more space-separated `<key>=<value>` pairs. The keys and the only allowed value for each are:
  - `workflow.plan_check` = `true`
  - `review.triggers.plan.gate` = `advisory`
  - `review.triggers.diff.gate` = `off`

  A key outside this list is refused. A value other than the one shown for its key is refused, even for a known key.

  Refuse the whole line, with a reason that names the bad pair, if any pair fails. Refuse the whole line if any token starts with `--` (this includes `--global`, which writes the user-global config), or if the pair list is empty.

**Main-checkout skills.** A `cad-next`, `cad-release` or `cad-land` line spawns nothing and runs no `dispatch-task.sh` spawn. These skills switch to the release branch, and git refuses that in a linked worktree while the main checkout has the branch; the board also reads the main checkout. So run the skill yourself with the `Skill` tool, in this session, in the main checkout, bare (never with an argument). First run `sqlite3 -readonly .claude/session-state.db "SELECT agent_id, status FROM sessions WHERE agent_id IN ('cad-agile','cad-backlog','cad-capture') AND status NOT IN ('merged','dead');"`; a missing file holds no row. If the command fails while the file exists, refuse and dispatch nothing. When a row comes back, that worker still holds unmerged agile records: refuse with a reason that names the label, say to run merge-review first, and dispatch nothing. Never run `--kill` for this. The label and held-label rules below do not apply to these lines.

**Label.** The label is the text after `/cadence:` (`cad-task`), and `seldon` for `/seldon:seldon`. It holds only allowlisted parts, so it is safe in a command.

**Held label.** Before you spawn, read `.claude/session-state.db` of this project: `sqlite3 -readonly .claude/session-state.db "SELECT status FROM sessions WHERE agent_id='<label>' AND status NOT IN ('merged','dead');"`. If the file is missing, no label is held. If the command fails while the file exists, refuse and spawn nothing. If a row comes back, refuse with a reason that names the label and its status, offer `<orch_root>/orchestration/lib/dispatch-task.sh --kill "<label>"` first, and spawn nothing. This holds for every label, whatever the new `arg`: the label carries no `arg`, so two texts share one label.

**Spawn and send.**

- Spawn as in `### Dispatch and Delivery` Step 2: `[DISPATCH_MODEL=<model>] [DISPATCH_EFFORT=<effort>] <orch_root>/orchestration/lib/dispatch-task.sh "<label>" '<title>'`. The title is `Cadence <name>`, where `<name>` is the text after `/cadence:cad-` (`Cadence agile`). A `/seldon:seldon` spawn uses the title `Seldon design`. Set `DISPATCH_MODEL` and `DISPATCH_EFFORT` only for fields that are not `none`.
- Discover the worker as in Step 3. If it never appears, run `--kill "<label>"` and tell the user.
- Send the worker its own message: `<skill>` for a line with no `arg`, `<skill> <arg>` otherwise. The `arg` goes only into `SendMessage` text, never into a shell command, spawn argument, label or title.
- A bare `/seldon:seldon` continues an existing design. Seldon asks its questions in plain prose and ends its turn. The user answers in the worker's message box, so relay no question for it.
- On a `SendMessage` error, run `--kill "<label>"` and tell the user that delivery failed.
- On success, tell the user the label, the skill, and that the worker runs in tmux with no tab opened.
