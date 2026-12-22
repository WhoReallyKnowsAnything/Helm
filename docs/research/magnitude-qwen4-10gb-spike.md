# Spike: Qwen4-35B-A3B on Magnitude with a 10 GiB RAM cap
Date: 2026-12-17. Machine: MacBook Pro, Apple M5 Max, 36 GiB unified memory, macOS 27. Magnitude CLI 0.3.36 at the start. It updated itself to 0.3.37 on the first server restart.
Follow-up to [local-models-magnitude-airllm-lookatmyquant.md](local-models-magnitude-airllm-lookatmyquant.md). This is a measurement, not a design.

## Verdict: INCONCLUSIVE
The model runs well at 10 GiB. A small Claude Code task completes through it. But it was not stable on this Mac, and the full Claude Code tool set is rejected. A Helm worker route is not safe to build yet.

| Question | Result |
|---|---|
| Runs with `--ram-max 10GiB`, Streamed mode | Yes. Load plan: Streamed, 27% of experts in RAM at 48K context, 32% at 128K |
| Peak RAM stays near 10 GiB | Mostly. Engine worker alone: 10,040 MiB (9.8 GiB). All Magnitude processes together: up to 11,853 MiB (11.6 GiB) |
| Context chosen by Magnitude | 48K (49,152 tokens). Magnitude shows it as "Auto". Claude Code's own prompt does not fit this |
| Prompt over 40K tokens | Works. 41,847 tokens |
| Decode speed | 51 tok/s short, 42 tok/s at 42K context (48K, DFlash2), 56-60 tok/s at 42K context (128K, no DFlash2) |
| First-turn (prefill) time | 34.9 s for 41,847 tokens at 48K. 47.1 s at 128K. About 900-1,200 tok/s |
| Second turn, same prefix | First token in 0.06 s. 41,846 of 41,847 tokens came from the cache |
| `claude -p` with a separate settings file | Completes a small tool-use task, but only with a trimmed Claude Code setup. See below |
| Stability | Poor. The model was unloaded or refused to load several times (4 worker kills, 2 `Unloaded(MemoryPressure)`, and about 10 refused loads) |

## Setup and what was installed
- Install: `curl -fsSL https://magnitude.dev/install.sh | sh` (the CLI-only route in the official docs). I read the script first. It verifies signatures and needs no sudo. Files are in `~/.magnitude`.
- Side effect: the installer added `~/.magnitude/bin` to PATH in `~/.zshrc` and `~/.zprofile`. It could not write `~/.bash_profile`.
- Cap: `magnitude memory set --ram-max 10GiB --ram-reserve 8GiB`. `magnitude memory show --json` showed `maxBytes` 10,737,418,240 and `reserveBytes` 8,589,934,592.
- Model: the catalog default for this cap. `ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF`, quant IQ2_S (2-bit), 36.8 GB on disk, 2 files. Model ID: `hf:ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF/Qwen4-35B-A3B-GSQ-RCO-IQ2_S-00001-of-00002.gguf`. It is a third-party quant from Magnitude's catalog, not an official Qwen or Unsloth file. The catalog also lists IQ3_XXS (3-bit, 39 GB), and Unsloth Q6/Q8. These were not tested.
- Download took about 27 minutes (about 8 MB/s).
- First load took 6.5 minutes (Metal kernel compile). Later loads took 30-60 s.
- The server listens on port 10100 with no key needed on loopback. `count_tokens` works.

## RAM measurements
Sampled every 2 s with `ps` (RSS), `memory_pressure`, `sysctl vm.swapusage` and `vm_stat`.
- 48K context, reserve 8 GiB: engine worker 10,040 MiB RSS. All Magnitude processes: 11,815 MiB peak (worker, engine host, service).
- 128K context, reserve 8 GiB: 8,889 MiB peak at load.
- 128K context, reserve 4 GiB: 11,853 MiB peak during the 42K cold prefill.
- macOS never reported pressure above normal (`vm.memory_pressure` 0). Swap stayed at 0. The lowest "free percentage" was 35%.
- RSS is not the same as Magnitude's own count. The cap is Magnitude's accounting, not an OS limit. Treat "near 10 GiB" as 10-11.6 GiB of total process memory.
- A separate `MTLCompilerService` process used 3-6 GB during kernel compiles. It is a system process and is not in the numbers above.

## Instability (important)
Magnitude's own supervisor, not macOS, removed the model several times.
- `Unloaded(MemoryPressure)` during a 42K cold prefill at 128K context (reserve 8 GiB), and again during a Claude Code request.
- HTTP 409 "Not enough system memory right now. This model needs 8 GB of system memory and N GB is available" on every reload attempt after that. N was 2.5-7.2 GB. The check counts something other than macOS free pages. At the same moments `magnitude hardware` showed 9-15 GB free.
- After a failed load, the engine host process kept 4-10 GB of RSS. Only stopping the server released it.
- Cause is probably the 8 GiB reserve rule. The 36 GiB Mac was busy (Claude sessions, a second worker, Notion, Discord, Steam, Headroom). The first load worked when the Mac was quieter.
- Lowering the reserve to 4 GiB made the load and the 42K test pass. Only one run was done, so this is not proven.
- Magnitude auto-updated from 0.3.36 to 0.3.37 on a server restart. That caused another round of kernel compiles and three failed loads. Use `magnitude update pin` for any real use.

## Direct API tests (port 10100, `/inference/anthropic/v1/messages`)
- Short stream: 129 output tokens, first token 0.42 s, 50.8 tok/s.
- Tool use (`get_weather`): `stop_reason: tool_use`, input `{"city":"Paris"}`.
- `count_tokens` is correct: 41,847 for the long prompt. A request over the context gets a clean HTTP 400 ("leave no generation capacity").
- Long prompt with `cache_control` on the system block: cold 34.9 s (48K) or 47.1 s (128K). The same prompt again: first token 0.06 s, `cache_read_input_tokens` 41,846. A new question on the same prefix: 0.22 s.
- Thinking is on by default (`default_effort: high`). Output starts with the model's reasoning text.

## Claude Code through Magnitude
Settings file: `~/.config/helm-magnitude/claude-settings.json`, passed with `--settings`. It has the same shape as the Ergo file. Base URL `http://127.0.0.1:10100/inference/anthropic`, token `local`, the model ID in all model keys and `CLAUDE_CODE_SUBAGENT_MODEL`. I did not run Magnitude's Connect step. `~/.claude/settings.json` and `settings.local.json` have the same md5 as before. No project settings file was touched.

Results (task: read a file, count lines, write the number to `count.txt`, in a scratch folder):

| Setup | Result |
|---|---|
| `--setting-sources project --strict-mcp-config --disable-slash-commands --tools Read,Write,Bash` | Completed. 5 turns, 24 s, `count.txt` held `3`. Prompt about 23K tokens, caching worked between turns |
| User settings and plugins loaded, 3 tools | Ran 4 turns in 26 s. It did not finish the task, because my own `enforce-lean-ctx` hook blocked the native tools. That is a hook issue, not a Magnitude issue |
| Full harness (47 tools, hook text of 90 KB) | Failed |

Why the full harness failed:
- The captured request was 224 KB and 59,255 tokens by `count_tokens`. That does not fit the default 48K context. It fits in 128K.
- At 128K it still failed with HTTP 400: `grammar binding failed: parser error: Too many items (limit 50000; mask)`. Magnitude builds a grammar for tool calls. Tests with the captured request: 15 tools worked (60.6 s cold), 30 tools failed. The limit is somewhere between.
- The server also logged `prompt is too long: 230398 tokens` for some full-harness requests, while `count_tokens` said 59,255 for the main request. I did not find the cause.
- Claude Code treats an unknown model as a 1M-token window (`contextWindow: 1000000`). It will not compact before Magnitude's 48K or 128K limit. A worker would need a compaction setting.
- Claude Code printed `unrecognized_model` for the long model ID. It still worked.
- I tested the plain `/inference/anthropic` base URL. I did not test the documented `/inference/anthropic/proxies/claude-code` gateway.

## What this means for Helm workers
- The Ergo spike measured a fixed worker prompt of about 40K tokens. That is above the 48K default once tools and a task are added. A route needs a context of at least 96K.
- Helm workers use the user's full settings. A route must cut the tool list to under about 15-30 tools (`--tools` or `ENABLE_TOOL_SEARCH`) and cut the SessionStart hook text.
- The IQ2_S quant is the smallest in the catalog. Code quality was not measured. Only a 3-line file task ran.
- An 8 GiB reserve plus a 10 GiB cap leaves 18 GiB for everything else. On this Mac that is not enough while several Claude sessions run.

## Next step
Per the task plan, the LookAtMyQuant fallback spike (Qwen3.8-27B) runs next. One more short Magnitude round is worth doing in parallel or first:
1. Pin the version (`magnitude update pin`), `--ram-reserve 4GiB`, context 96K-128K, with nothing else heavy running.
2. Run the 6-task Ergo bench with a tool list under 15 and a compaction limit. Compare with the Sonnet baseline.
3. Try the IQ3_XXS quant for quality.
Do not add a `magnitude` route in `orchestration/` before that run passes without an unload.

## Cleanup state
- Server stopped by PID. No `magnitude` processes remain. Port 10100 is closed. Free memory returned from about 3 GB to about 13 GB. Swap 0.
- Left in place: the CLI in `~/.magnitude`, the 36.8 GB model in `~/.magnitude/models`, `~/.config/helm-magnitude/claude-settings.json`, the PATH lines in `~/.zshrc` and `~/.zprofile`. Remove the model with `magnitude models rm <id>` if the space is needed.
- Memory settings are now `--ram-max 10GiB --ram-reserve 4GiB` (stored by Magnitude).
- Scratch files (sampler, test scripts, request captures) are in `/tmp/mag-run`. They are not in the repo.
