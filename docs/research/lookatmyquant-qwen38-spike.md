# Spike: Qwen3.8-27B (and Inkling-2-Mini) on LookAtMyQuant, 8-10 GiB
Date: 2026-12-17. Machine: MacBook Pro, Apple M5 Max, 36 GiB unified memory, macOS 27. LookAtMyQuant 0.8.7 (commit 1b114ad, repo ShinMegamiBoson/lookatmyquant), `lamq serve`, MLX 0.32.5. Follows [magnitude-qwen4-round2-spike.md](magnitude-qwen4-round2-spike.md). Measurement, not design. The research basis is in [local-models-magnitude-airllm-lookatmyquant.md](local-models-magnitude-airllm-lookatmyquant.md).

## Verdict
- **Qwen3.8-27B 7.2 GB, `--global-kv k8v8 --context 65536`: INVALIDATED for the 8-10 GiB budget.** The worker contract works (3 of 3 runs pass). But the model memory is 10.15 GiB at a 40K prompt and 10.80 GiB at a 61K prompt, not the 8.54 / 9.08 GiB the research estimated. It is also 3 to 4 times slower than Magnitude, and it has no prompt cache.
- **Inkling-2-Mini 5.4 GB, `--global-kv k2v1`: INCONCLUSIVE, and unsafe as served.** A 14K-token prompt peaked at 17.10 GB (15.9 GiB), pushed swap from 1.1 GB to 6.4 GB and held macOS in warn for about 17 s. I stopped the server. No worker run was done.

Memory units: `lamq` prints decimal GB from `mx.get_active_memory()` / peak. GiB below = GB / 1.0737. Process RSS is not used: weights are memory-mapped, so sampled RSS read only 1.4 to 4.4 GiB and understates the real load.

## Qwen3.8-27B results (single server, 64K context, k8v8, `--max-batch 1 --temp 0`)

| Item | Result |
|---|---|
| Install | `uv venv ~/.venvs/lamq` (Python 3.12) + `uv pip install` from a clone of the official repo. `lamq serve --help` runs |
| Download | 7.19 GB `weights.bin` (snapshot 08fd89b8), 2.5 min |
| Load | 6.3 to 7.6 s, 7.63 GB active after load. Warmup peak 9.35 GB (8.71 GiB) |
| Prefill, cold, no cache | 3,151 tok: 7.3 s (432 tok/s). 12,497 tok: 23.8 s (525 tok/s). 40,216 tok: 103.6 s (388 tok/s). 61,063 tok: 184.6 s (331 tok/s) |
| Decode | 16.6 tok/s (3K prompt), 15.9 (12K), 14.0 (40K), 12.8 (61K). Vendor figure is about 17 tok/s short-context |
| Peak model memory | 9.67 GB / 9.01 GiB (3K), 10.01 GB / 9.32 GiB (12.5K), **10.90 GB / 10.15 GiB (40K, the "48K" case)**, **11.60 GB / 10.80 GiB (61K, the "64K" case)** |
| Time to first token | Equals prefill: 8.9 to 11.6 s per worker turn (5.0K to 6.4K tokens), 22 s for an 11.9K request, 103 s at 40K, 185 s at 61K |
| Prompt cache | **None.** Same 40,216-token prompt sent twice: `cached 0` both times, 103.6 s then 100.7 s. No prefix reuse. This matches the research note that `opgraph-packed-1` sets its cache to `None` |
| macOS pressure | Level 1 (normal) during every request. Level 2 (warn) for one 2-s sample during each of the 3 model loads (see Safety) |
| Swap | 0 before the first load, then 410 MB, 1,022 MB, 1,096 MB after three loads. No growth during requests |
| `/v1/messages/count_tokens` | 404, route absent. Claude Code worked without it |

The model fits the 10 GiB line only for prompts under about 25K tokens by interpolation (10.01 GB = 9.32 GiB at 12.5K, 10.90 GB at 40K). The KV growth is larger than the estimate: about 0.8 GiB per 20K tokens against 8-bit KV, and the weights plus runtime base is about 8.7 GiB, not 7.08 GiB.

## Worker contract
Command (same shape as Magnitude round 2): `claude -p --settings /tmp/lamq-spike/claude-settings.json --setting-sources project --strict-mcp-config --mcp-config <{"mcpServers":{}}> --disable-slash-commands --tools "Read,Edit,Write,Bash,Grep,Glob" --effort medium --permission-mode dontAsk --allowedTools ...`, with `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`. Same task as round 2: `sum_to(n)` returns `sum(range(1, n))`, 3 tests (2 fail).

| Run | Wall | Turns | Test after edit | Tool errors |
|---|---|---|---|---|
| 1 | 101.4 s | 7 | pass | 1 (expected: first failing test run, exit 1) |
| 2 | 101.2 s | 7 | pass | 1 (same) |
| 3 | 100.5 s | 7 | pass | 1 (same) |

- Every edit was `range(1, n + 1)`. Each reply was one correct sentence. No bad tool calls.
- **`--effort medium` is required.** Claude Code's default sends `output_config.effort: "high"`. The Qwen3.8 chat template in `lamq serve` cannot render that, so every request fails with `400 chat template could not render messages and tools`. I found this by capturing a real request and bisecting: removing `output_config`, or setting effort to `medium` or `low`, fixes it. A plain `tools` request without it worked. Helm would have to pass an effort flag or env var for local-model workers.
- Request size on this worker: 5.0K tokens on turn 1, 6.4K on the last turn (6 tools, thinking `adaptive`). With `ENABLE_TOOL_SEARCH=true` Claude Code adds a `DeferredToolPlaceholder` tool. It did no harm.
- Default-tool request (24 built-in tools, no MCP, no CLAUDE.md): 11.9K tokens, prefill 22.2 s, accepted, returned `OK`. The full 47-tool, 59K-token request was not run through Claude Code (it needs the user's MCP servers). A raw 61K-token prompt was accepted at 64K context: 184.6 s, peak 11.60 GB, no unload and no error.

## Side by side with Magnitude round 2 (Qwen4-35B-A3B, 64K, `--ram-max 10GiB`)

| Item | Magnitude, Qwen4 at 64K | LookAtMyQuant, Qwen3.8 at 64K |
|---|---|---|
| Worker runs (off-by-one fix) | 6 of 6 pass, 20 to 27 s, 6 to 7 turns | 3 of 3 pass, about 101 s, 7 turns |
| Decode | 42 to 60 tok/s | 12.8 to 16.6 tok/s |
| Cold 42K prefill | 36 s | 103.6 s (40K) |
| Prompt cache, second turn | 0.06 s to first token | none, full re-prefill every turn |
| Total memory | 10.7 to 11 GiB worker RSS (own 10 GiB cap) | 10.15 GiB at 40K, 10.80 GiB at 61K (MLX peak) |
| Memory failures | 5 unloads at 96K/128K (FloorShort), none at 64K | none at 64K, but swap grew at each load |
| Claude Code gotcha | grammar error with many tools | needs `--effort medium` |
| Larger context (96K+) | unloads | not tried |

Each worker turn re-reads the whole prompt at about 330 to 520 tok/s, so a 7-turn task costs about 100 s. Magnitude's cache makes the same task 20 to 27 s.

## Inkling-2-Mini 5.4 GB (`--global-kv k2v1`, no drafter)
- Download 6.0 GB, load 2.1 s, 5.28 GB active, warmup peak 5.59 GB (5.2 GiB). Plain requests worked.
- Prefill: 14,092 tokens in 18.8 s, **peak 17.10 GB**. That one-pass prefill drove macOS to level 2 (warn) for about 17 s with 8% memory free. Swap went from 1.08 GB to 6.4 GB. A 45,241-token prompt then ran in 47.6 s with peak 10.00 GB (chunked under pressure). Decode 26.8 and 42.9 tok/s on these short outputs. Prefill time: 748 tok/s and 950 tok/s.
- I killed the server and the probe loop. No cache test (the repeat prompt did not run) and no worker run.
- Untested fix: `--prefill-chunk N` may cap the 14K spike. The README says Inkling prefill chunks only "under pressure", so the default is a risk for any 8-10 GiB claim.

## Safety and honesty notes
- **Swap rule.** Swap rose from 0 to 410 MB on load 1 and to 1,022 MB on load 2. I stopped the server each time and asked. The user first allowed the 410 MB, then raised the limit to 2 GB. Swap stayed at 1,096 MB for all Qwen runs.
- **Warn samples.** The 2-s sampler logged `kern.memorystatus_vm_pressure_level` 2 for one sample during each Qwen3.8 load (free memory 33 to 38% at that moment), and I only saw it afterwards. All inference ran at level 1. The Inkling 14K prefill held level 2 for 17 s and I stopped it about 75 s late, because my own probe loop ran in the background and I was not watching the sampler. Swap was at 6.3 GB when I stopped it, and macOS releases it slowly.
- Football Manager 27 (1.6 GB), Notion, Discord, Headroom and several Claude sessions were open the whole time. Some of the swap growth may come from them, not only from the model.
- Single task, `--temp 0`, 3 runs. Code quality of the 2.1-bit quant is not tested beyond a 1-line fix.

## What a route would need
1. `--effort medium` (or low) on every local-model worker, and a check at startup that the template renders.
2. A cap on the prompt size well under 40K, or a larger memory budget (about 11 GiB for Qwen3.8 at 64K).
3. Accept about 100 s per small task, or add a prompt cache to the server. The README mentions `--prompt-cache` and `--prompt-cache-dir` for other formats. This format's server ignores them. I did not look at whether the packed-model loader can support them.
4. For Inkling: test `--prefill-chunk` first, with swap and pressure watched live.

## Cleanup state
- Both servers stopped by PID. No `lamq` processes. Port 8090 closed. Free memory back to 78%. Swap file grew to 7 GB total, 6.3 GB used at stop time.
- md5 of `~/.claude/settings.json` (72d038b6...) and `~/.claude/settings.local.json` (26af36b0...) match before and after. The project has no `.claude/settings*.json`. Nothing under `orchestration/` changed. `~/.zshrc` and `~/.zprofile` untouched.
- Left on disk: venv `~/.venvs/lamq`, both models in `~/.cache/huggingface/hub` (7.2 GB and 6.0 GB), the Magnitude model (kept). Scratch files, run logs, the sampler and captures are in `/tmp/lamq-spike` (source clone in `/tmp/lamq-spike/src`). The scratch repos were removed from the worktree. The settings file for the worker is `/tmp/lamq-spike/claude-settings.json`, not under `~/.config/helm-lamq/`, because the shell guard blocks agent writes to `~/.config`.
