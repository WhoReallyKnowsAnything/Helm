# Spike round 3: Qwen4-35B-A3B on Magnitude, 12 GiB cap, 96K context
Date: 2026-12-17. Machine: MacBook Pro, Apple M5 Max, 36 GiB unified memory, macOS 27. Magnitude CLI 0.3.37, pinned (re-checked in `~/.magnitude/config.json` and `magnitude --version` before the run). Follows [magnitude-qwen4-round2-spike.md](magnitude-qwen4-round2-spike.md) (round 2) and [magnitude-qwen4-10gb-spike.md](magnitude-qwen4-10gb-spike.md) (round 1). Measurement, not design.

## Verdict: INVALIDATED for "stable at 96K with a 12 GiB cap"
Raising the cap from 10 GiB to 12 GiB did not make 96K stable. Four of six model loads unloaded under Magnitude's own memory rule, two of them with no request at all. When a load was up, it worked well: every small worker run that ran passed, 11 of 11 (10 at 96K, 1 at 128K) and the 58K-token prefill that failed in round 2 passed. So the model is usable at 12 GiB only behind a watchdog that detects an unload and reloads. This is not a go for a Helm route yet, and one open point needs a user decision (see Next).

| Question | Result |
|---|---|
| Pin | 0.3.37 still pinned. Version unchanged after 6 loads and 1 server start |
| 12 GiB cap, 96K, reserve 4 GiB | Loaded (3 min 50 s with the one-time optimise pass), then `Unloaded(MemoryPressure)` 3 s after Ready, with no request (load A) |
| 12 GiB cap, 96K, reserve 2 GiB | 3 loads: unloaded during the first 58K prefill (B), unloaded 30 s after Ready while idle (C), unloaded 4 min after Ready on the second turn of a 58K prefix (D). The fourth (E) and a 128K load (F) stayed up |
| 58K cold prefill at 96K (failed at 10 GiB) | 68.2 s (D) and 64.7 s (E), no unload on turn 1. Turn 2 and 3 on the same prefix: 1.1 s and 0.9 s, 57,711 of 57,729 tokens read from cache (E). On D, turn 2 killed the engine (see below) |
| 40K cold prefill at 96K (E) | 34.8 s, then 0.9 s and 0.5 s with 39,892 tokens cached |
| Trimmed worker at 96K | 10 of 10 passed on D and E (run table below) |
| 128K, one load (F) | Loaded in 60 s. 58K prefill: 59.4 s, then 65.1 s and 64.2 s with NO cache read (0 tokens), so every turn re-did the prefill. Worker run passed in 22 s. No unload in about 5 min |
| Peak RSS, all Magnitude processes | 96K: 11,441 MiB (A), 12,901 MiB (B), 13,844 MiB (D, 1 s after Ready), 12,234 MiB (E, steady). 128K: 12,728 MiB. Cap is 12 GiB = 12,288 MiB |
| macOS pressure and swap | `kern.memorystatus_vm_pressure_level` = 1 (normal) in all 1,028 samples (2 s apart). Lowest "free percentage" 37%. Swap baseline 3,933.5 MB at start; highest sample 3,877.5 MB; 3,205.5 MB at the end. It never grew |

## Why it unloads (what the log says)
- Every unload is Magnitude's own rule, not macOS: `a real memory shortage store=HostRam cause=FloorShort`, then `unloading the model: a real memory shortage persists`, then `Unloaded(MemoryPressure)`.
- The overshoot is not small at 12 GiB. Load A: 57 to 205 MB over. Load B: 1.72 to 1.77 GB over. Load D, last event: 1.3 MB over, still enough to stop the engine.
- The shortage starts before the request. In load B the expert bank shrank from 77 to 60 slots between 21:25:06 and 21:25:16 and the shortage rose to 1.76 GB at 21:25:38 while my prefill had barely started. In load C the model unloaded 30 s after Ready, idle.
- Magnitude's own estimate at 96K is `Memory 12.9 GB` (weights 8.6, context 1.6, overhead 2.6). That is above 12 GiB (12.88 GB), so the 12 GiB cap is exactly at the edge, not above it. After pressure, the controller drops experts to the floor ("Experts in memory 10%, floor 10%"). A load that gets to the floor and stays there is stable (E, F).
- A 4 GiB reserve is worse than 2 GiB at 96K, as in round 2: load A unloaded at once. Reserve 2 GiB is the only setting that held.
- I cannot say what tips a load from stable to unloading. I did not track other apps' memory (another worker session ran alongside), and Magnitude's "available" figure is not the macOS "free percentage". Treat it as luck of the load until shown otherwise.

## Worker runs (same task and flags as round 2)
Task: scratch git repo, `sum_to(n)` off by one, 3 tests (2 fail), 6 tools, empty MCP config, `CLAUDE_CODE_DISABLE_CLAUDE_MDS=1`. Default effort worked (no 400, no `--effort medium` needed). Every fix was `range(1, n + 1)`. Scripts and logs are in `/tmp/mag-r3`.

| Instance | Context | Run | Wall | Turns | Result |
|---|---|---|---|---|---|
| D | 96K | 1 | 105 s | 7 | pass. The model had unloaded 30 s after Ready (C), so this run waited for a reload (about 75 s) and then worked |
| D | 96K | 2 | 29 s | 6 | pass |
| D | 96K | 3 | 27 s | 6 | pass |
| D | 96K | 4 | 32 s | 8 | pass |
| D | 96K | 5 | 22 s | 7 | pass |
| E | 96K | 1 to 5 | 30, 27, 26, 29, 45 s | 7, 7, 7, 7, 8 | 5 of 5 pass |
| F | 128K | 1 | 22 s | 6 | pass |

## Watchdog input (not built)
How fast can an unload be seen? Four signals, measured:

| Signal | Behaviour |
|---|---|
| `magnitude models list` (status column) polled every 1 s | Showed `Stopped because your computer ran low on memory` 1 s after `Unloaded(MemoryPressure)` (load C). But after the engine stopped on load D (21:36:21) it still said `Ready` for 125 s, until residency flipped at 21:38:26. In load B it also said `Ready` for about 117 s after the first "unloading" log line. So a status poll alone can be 2 min late |
| `magnitude status` | Shows `Runtime Ready` throughout, and `Active model None` only after the residency flip. Not useful |
| Tiny request (`max_tokens 5`) | While the engine was stopped but status still said Ready, it returned HTTP 529 at once (0.0 s): `overloaded_error ... model unloaded: memory pressure`. A busy but healthy server also returns 529 during a long prefill, so 529 alone is not proof. Only one probe was made in that window, so the earliest time it could have caught the stop is not measured |
| The log line `worker drain timed out with in-flight work; stopping cleanly ... cause=memory pressure` (and `unloading the model: a real memory shortage persists`) in `~/.magnitude/logs` | Written at the moment of the engine stop (21:36:21 on D, 21:25:38 on B). This is the earliest signal I found. It precedes the status change by 2 min |

Other things a watchdog needs to know:
- The "requests hang after an unload" seen in round 2 is a reload. Any request to an unloaded server starts an automatic load: 75 s (tiny request, E), 105 s total for a worker run (D run 1), 1 to 3 min if the optimise pass runs. A client that waits 240 s survives it. A client that aborts earlier cancels the load (`UserStop`) and the next request starts it again.
- A probe request therefore costs a reload when the model is down. Poll the log or `models list`, then send the real request, rather than sending a probe into an unloaded server.
- In-flight requests are lost on an engine stop: the client got 529 after 111 s on D. The caller needs a retry, not just a restart.
- The optimise pass (about 40 s, runs after a context-size change or a first load) is one-time per context size.

## Comparison with earlier rounds and LookAtMyQuant
| Item | Round 1 (10 GiB, auto 48K) | Round 2 (10 GiB, 64K to 128K) | Round 3 (12 GiB, 96K and 128K) | LookAtMyQuant Qwen3.8-27B k8v8 (64K) |
|---|---|---|---|---|
| Verdict | inconclusive | inconclusive | invalidated for "stable" | invalidated for 8-10 GiB |
| Tool set | full set rejected (grammar limit 50000) | 6 tools OK | 6 tools OK | 6-tool worker, 3 of 3 pass |
| Small worker runs | not passing end to end | 64K: 6 of 6. 96K: 2 of 3 | 96K: 10 of 10 on surviving loads. 128K: 1 of 1 | 3 of 3 |
| 58K cold prefill | n/a | 96K: unloaded | 96K: 64.7 to 68.2 s, passed on E, turn 2 broke D. 128K: 59.4 s | 61K prompt: 10.80 GiB model memory |
| Prompt cache | works | works (smaller contexts) | 96K: works (57,711 of 57,729). 128K: none | none |
| Unloads | several, FloorShort | 5 in the session, 39 to 170 MB over | 4 of 6 loads, 57 MB to 1.77 GB over | none, but memory above budget |
| Peak memory | 11.6 GiB all processes | 12.6 GiB all processes | 13.5 GiB (13,844 MiB) all processes | 10.15 to 10.80 GiB model memory |
| macOS pressure and swap | normal | normal, swap 0 | normal, swap never above baseline | swap grew on the second model |
| Speed | about 72 tok/s estimate | 42K prefill 36 s | 58K prefill about 65 s, cache hit about 1 s | 3 to 4 times slower than Magnitude |

The honest summary: the cap is not the whole story. At 12 GiB the model needs about 12.9 GB at 96K, so the controller runs at its floor and any dip trips it. Magnitude at 12 GiB is faster, cached, and 11 of 11 small runs pass, which LookAtMyQuant's Qwen3.8 cannot match on speed and cache. But it is not a worker back end without supervision.

## What a Helm route would need (updates round 2)
1. Context 96K at 12 GiB with reserve 2 GiB, or 64K at 10 GiB (round 2). 128K lost the prompt cache, so do not use it.
2. Watch the Magnitude log for `drain timed out ... cause=memory pressure`, not the status column. Fail the in-flight request and retry after the reload.
3. Client timeout of at least 240 s on the first request after any unload.
4. Keep the trimmed tool list. Not measured here: Helm's real 40K prompt through a real multi-turn task (only a synthetic 40K and 58K prefix and a 5K task were run), 15 to 47 tools, real code quality of the 2-bit quant.
5. 12 GiB of a 36 GiB Mac is one third of RAM. Other heavy apps change whether a load survives.

## Next
- Decide whether a watchdog is worth building, since loads are 2 in 6 stable and the stable ones were good. The cheaper check before that: run the 6-task Ergo bench on a load that is already stable, so one loop shows whether quality is any use. If the bench fails, the watchdog is moot.
- Optional: a longer idle test (30 min) on a stable load, to see how often an idle unload happens. Not done here.

## Cleanup state
- Server stopped by PID (SIGINT to `magnitude serve`, pid 45226). No `magnitude` processes. Port 10100 closed (`lsof` empty). macOS free memory back to 75%. Swap 3,205.5 MB, below the 3,933.5 MB start.
- Magnitude's stored settings are now `--ram-max 12GiB --ram-reserve 2GiB` and model context 96K. They were 10GiB, 4GiB and 64K. 12 GiB with reserve 2 GiB at 96K is the most stable setting measured here. If 64K is wanted, set `magnitude models context <id> 64k` and `magnitude memory set --ram-max 10GiB --ram-reserve 4GiB` (round 2's proven pair). 64K at 12 GiB was not tested.
- Left in place: CLI in `~/.magnitude` (pinned 0.3.37), the 36.8 GB model, `~/.config/helm-magnitude/claude-settings.json`.
- md5 of `~/.claude/settings.json`, `~/.claude/settings.local.json` and the two project `.claude/settings*.json` files matched before and after. Magnitude Connect was not run. Nothing under `orchestration/` changed. The paid bench sessions were not touched.
- Scratch files (sampler, poll log, prefill script, run logs, copies of the Magnitude service logs `svc-A.log` and `svc-final.log`) are in `/tmp/mag-r3`. The scratch repos are in `/tmp/mag-r3/runs`, not in the worktree.
