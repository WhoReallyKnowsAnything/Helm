# Low-RAM local model claims: DeepSeek V4 Flash, Qwen4 and others

Date: 2026-12-17. Machine: MacBook Pro, Apple M5 Max, 36 GiB unified memory,
macOS 27. Scope: research only. I installed nothing, downloaded no weights and
ran no model. This report uses the local measurements listed in Sources.

## Answer first

- **No verified model meets all three worker needs today: 10-12 GiB, 96K
  context, and reliable Claude Code tool use.** The 64K minimum has two
  measured paths. The 96K preference has none yet. LAMQ below means
  LookAtMyQuant.
- **Qwen4-35B-A3B `IQ2_S` on Magnitude is the best 64K worker measured so
  far.** Six of 6 trimmed-worker runs passed at 64K, 42-60 tok/s, with prompt
  caching. It uses 2-bit-class weights and expert streaming under a 10 GiB
  engine cap. It is not a proven 12 GiB total-memory fit: with a 64K context
  setting, all-Magnitude RSS peaked at 12.55 GiB during a 42K prefill, although
  RSS includes mapped model pages. At 96K
  and a 10 GiB cap it unloaded. The parallel 12 GiB/96K spike is the deciding
  test.
- **Qwen3.8-27B on LookAtMyQuant is the only measured 64K path clearly inside
  12 GiB.** It peaked at 10.80 GiB at 61K and passed 3 of 3 worker runs. It is
  slow: 12.8-16.6 tok/s, no prompt cache, about 100 s per small task. A linear
  96K estimate leaves no useful margin. It needs `--effort medium`.
- **DeepSeek V4 Flash is not a 10-12 GiB candidate on the available evidence.**
  The preview model is 284B total and 13B active. The official 0731 release
  lists 304B parameters without an activated count. The smallest published
  LookAtMyQuant V4.1-Flash tier is a different model and reports 26.55 GB peak
  GPU plus 242.86 GB peak host memory on NVIDIA, with CUDA-only loading. A
  third-party V4 0731 build still needs at least 61 GiB free at 32K context on
  AMD. This claim is **not supported**.
- **Qwen3.5-4B `UD-Q8_K_XL` is the best unmeasured 96K fallback.** Its
  text-only estimate is 8.54 GiB at 64K and 9.54 GiB at 96K. It has documented
  Qwen tool-call parsers and runs through Magnitude. The estimate omits
  linear-attention state, and no Claude Code worker run exists.
- **Inkling-2-Mini 5.4 GB is not safe to rank yet.** A 14K one-pass prefill
  peaked at 17.10 GB (15.93 GiB), drove macOS into warning pressure and grew
  swap to 6.4 GB. Test bounded prefill chunks before any worker run.

## Worker bar and evidence rules

The worker needs 64K context minimum, 96K preferred, about 6 tools, and an
Anthropic-compatible Messages server. The server must handle streamed
`tool_use` and `tool_result` blocks. Claude Code still executes the tools.

- **Measured** means a local spike or a source that states hardware and method.
  Vendor measurements are not independent confirmations.
- **Estimated** means weights plus KV/state plus a runtime allowance. It is not
  a load test. A missing measurement stays unknown.
- GB is decimal when a vendor uses GB. GiB is binary. Weight files, KV cache,
  runtime buffers, expert streaming and memory-mapped file cache are separate
  items. Process RSS can include mapped pages and is not the same as active
  model memory.
- A low-RAM claim gets **confirmed** only when its stated memory cap, context
  and workload all hold. **Partly true** means a narrower setup works.
  **Not supported** means the available primary evidence does not establish
  the claim, or contradicts it.

## Candidate table

| Model | Total / active parameters | Smallest relevant quant and disk | RAM at 64K / 96K | Mac speed | Tool calls and runtimes | Assessment |
|---|---|---|---|---|---|---|
| **DeepSeek V4 Flash** (and V4.1-Flash where noted) | Preview: 284B / 13B per its technical report, with a 291B sidebar discrepancy. Official 0731: 304B listed, active count not stated. Preview MoE: 256 routed experts, 6 active, 43 layers. | Official preview uses FP4 experts plus FP8 other weights. Official 0731 weight index is 155.4 GiB, not runtime memory. No verified small V4 tier. LAMQ's smallest V4.1 tier has a 177.18 GB backbone plus Engram tables. | Smallest V4.1 tier: **26.55 GB GPU + 242.86 GB host** on NVIDIA, context not stated. No 64K/96K Apple measurement. KV not added because the tier is already disqualified. Third-party V4 0731 MaxQ needs at least 61 GiB free at 32K on AMD. | No Apple V4 measurement found. A 27 tok/s M5 Max leaderboard entry uses a withdrawn Fractal build, so it is not evidence for MaxQ-v4. | Official encoding/parser scripts, not a documented native tool API. vLLM, SGLang, Transformers. LAMQ tier card shows CUDA-only loading; no Claude Code reliability measurement. | **Reject for 10-12 GiB.** Neither V4 preview, 0731 nor V4.1 is close to the budget on published measurements. |
| **Qwen4-35B-A3B** | 57B by component sum: 35B LM with 3B active, plus 20B n-gram embedding and 2B MTP. 256 experts, 8 routed plus 1 shared active. | Magnitude local `IQ2_S`, 2.75 bits/weight, 36.8 GB as downloaded. LAMQ compact splits start at 19.93 GB for 3.5+17.1 GB, or 22.09 GB for 5.3+17.5 GB. The 11.8 GB whole tier is 19.77 GB and leaves little KV headroom under 12 GiB. | **64K config:** stable under Magnitude's 10 GiB cap; 10.52 GiB worker RSS and 12.55 GiB peak all-Magnitude RSS during a 42K prefill. **96K:** unloaded at the 10 GiB cap; 12 GiB test pending. LAMQ long-context total unmeasured. | **42-60 tok/s** local at 64K. LAMQ short-context tiers: 43.5 tok/s at 11.8 GB, 12.8 tok/s for the 5.3 GB fast split, 13.2 tok/s for the 3.5 GB fast split. | Magnitude passed 6 of 6 runs with 6 tools. LAMQ supports Anthropic tools with `auto`/`none`, not forced choice. Base card names Qwen Code, but no self-hosted parser details. | **Rank 1, conditional.** Best measured worker speed and caching. 96K and total-memory accounting are the risks. |
| **Qwen3.5-4B** | 5B total, 4B language model. Active count not published. 32 layers: 24 linear and 8 full attention. | `UD-Q8_K_XL`, 5.95 GB. | **64K: 8.54 GiB estimated. 96K: 9.54 GiB estimated**, text only. Add 1.27 GiB for the catalog vision projector and drafter: 9.81 / 10.81 GiB. Linear-attention state and runtime variance are not measured. | No exact Apple measurement found. | Official SGLang/vLLM `qwen3_coder` parser. Magnitude supports the Qwen3.5 family and Anthropic Messages. No Claude Code run. | **Rank 2 for a 96K spike.** Best estimated fit, but quality and runtime totals need proof. |
| **Qwen3.8-27B LAMQ 7.2 GB** | 27B, hybrid attention. 64 layers, full attention every fourth layer. | 7.2 GB at 2.1 bits/weight. | **64K:** 10.15 GiB at 40K and **10.80 GiB at 61K**, measured. **96K:** not measured. Linear extrapolation gives about 12 GiB, with no margin. | **12.8-16.6 tok/s** local. Vendor says about 17 tok/s in 7.6 GB at short context. | LAMQ `/v1/messages`. Passed 3 of 3 small worker runs with 6 tools. Needs `--effort medium`. No prompt cache in this format. | **Rank 3 for 64K only.** Swap with rank 2 if 64K is acceptable and 96K is not required. |
| **Inkling-2-Mini LAMQ 5.4 GB** | 26.4B total, 3.4B active per pass, 5.4B effective over 3 passes. 8 of 128 experts per pass. | 5.377 GB text plus 636.6 MB BF16 vision tower, 6.014 GB total. Optional 179 MB drafter. | **64K:** unmeasured. One-pass 14K prefill peaked at **17.10 GB / 15.93 GiB**. A pressure-chunked 45K prompt peaked at 10.00 GB / 9.31 GiB. **96K:** unmeasured. | 26.8 and 42.9 tok/s on short outputs. Prefill 748-950 tok/s. Not a worker benchmark. | LAMQ `/v1/messages`, but no worker run. Base card warns of loops, destructive actions without confirmation and inaccurate completion reports. | **Do not rank yet.** First prove a hard prefill-memory bound and then test tool reliability. |

No other open Qwen4 size with a model card, downloadable weights and enough
architecture detail was verified. Qwen4-Max is an API flagship, not a local
candidate in this report.

## Runtime fit for a Claude Code worker

An Anthropic-compatible endpoint is necessary, but not enough. The local
server must also stream tool calls correctly and preserve tool results across
turns. A model can fit in RAM and still fail the worker contract.

| Runtime | Anthropic and tool support | Cache, KV and context controls | Worker verdict |
|---|---|---|---|
| **LAMQ `lamq serve`** | Advertises Anthropic `/v1/messages` for Claude Code. Supports streaming and tools. `tool_choice` is `auto` or `none`; forced calls return HTTP 400. Local spikes proved `tool_use`/`tool_result` round trips through Claude Code. | Context defaults to 32K, so 64K/96K must be explicit. MLX KV defaults to BF16, with Q8/Q4 and Inkling K2V1 options. Prefix caching exists in several formats, but the tested `opgraph-packed-1` Qwen3.8 path had no cache. Cache is disabled with authentication or non-loopback binding. | **Usable with a per-model gate.** Test the exact packed format, context, KV mode and cache behavior. A generic LAMQ feature list does not transfer to every model. [README](https://github.com/ShinMegamiBoson/lookatmyquant#http-server-and-browser-chat-lamq-serve). |
| **llama.cpp server** | Registers `/v1/messages` and `/v1/messages/count_tokens`, and advertises Anthropic Messages compatibility. Open issues in the fetched snapshot still cover streaming `tool_use` without `input`, ignored `tool_choice: none`, and stop-reason mapping. | Prompt cache is on by default. KV defaults to F16 for K and V, with Q8/Q4 options. `--ctx-size` defaults to the model setting, so set 64K/96K and measure it. | **Plausible second runtime, not yet verified.** Pin a current build and run tool-stream regressions before a worker test. Do not assume the open issues are fixed. [server docs](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md), [streaming issue](https://github.com/ggml-org/llama.cpp/issues/34859), [tool-choice PR](https://github.com/ggml-org/llama.cpp/pull/31922). |
| **MLX `mlx_lm.server`** | No `/v1/messages` route in the inspected source. It exposes OpenAI-style chat/completions routes and function calls. It needs an Anthropic adapter or proxy for Claude Code. | KV defaults to full precision. `--kv-bits 4` or `8` starts quantized KV after 5,000 tokens and disables batching. Prefill step defaults to 2,048 tokens and can be reduced to lower peak memory. | **Not direct.** LAMQ is the more direct Apple route in this report. Plain MLX needs an adapter and a separate tool-protocol test. [server source](https://github.com/ml-explore/mlx-lm/blob/main/mlx_lm/server.py). |
| **Magnitude** | Documents a Claude Code connection and serves Anthropic Messages in the tested local setup. `count_tokens`, streaming tool calls and prompt caching worked in the spikes. | Context and placement are automatic unless set. `--ram-max` is a global engine cap, not an OS memory limit. Expert placement can be `Whole` or `Streamed`; there is no exact per-model expert percentage control. | **Best measured route, with lifecycle risk.** Pin the CLI, trim tools, set context, and handle unload/restart. The 64K worker passes do not prove 96K. [Claude Code integration](https://github.com/magnitudedev/magnitude/blob/main/docs/integrations/claude-code.mdx), [round 2](magnitude-qwen4-round2-spike.md). |
| **AirLLM** | No HTTP server, Anthropic route or tool protocol. Its Mac backend is limited to Llama/Mistral-style architectures. | Streams layers from disk. No Claude Code session or cache route. | **No-go for this worker.** [README](https://github.com/lyogavin/airllm#macos). |

No independent third-party Mac result at 64K or 96K was found for these
candidates. The local spikes are direct measurements, but they cover one Mac,
a small task and selected quant/runtime combinations. The LAMQ M5 Max figures
are vendor measurements with no stated speed-test context. They are useful
for ranking spikes, not for declaring a worker fit.

## Published Qwen4 tiers and what they really show

LookAtMyQuant's table is useful, but its memory column is a short-context
peak. It is not a 64K or 96K total. Every compact tier streams cold experts
and a 6.88 GB compressed Layer-1 n-gram table from storage. FullTable uses a
shared 40.96 GB BF16 table. Disk streaming moves memory pressure. It does not
remove it.

| LAMQ tier | Compact disk | FullTable disk | Peak RAM/GPU, context not stated | M5 Max decode |
|---|---:|---:|---:|---:|
| 18.6 GB | 26.49 GB | 60.57 GB | 18.57 GB | 44.1 tok/s |
| 14.0 GB | 21.94 GB | 56.03 GB | 14.02 GB | 31.7 tok/s |
| 11.8 GB | 19.77 GB | 53.86 GB | 11.85 GB | 43.5 tok/s |
| 5.3+17.5 GB, stock | 22.09 GB | 56.18 GB | 5.30 GB | 10.3 tok/s |
| 5.3+17.5 GB, fast | 22.09 GB | 56.18 GB | 5.30 GB | 12.8 tok/s |
| 3.5+17.1 GB, stock | 19.93 GB | 54.01 GB | 3.50 GB | 9.8 tok/s |
| 3.5+17.1 GB, fast | 19.93 GB | 54.01 GB | 3.50 GB | 13.2 tok/s |

Source: [LAMQ Qwen4 tier table](https://github.com/ShinMegamiBoson/lookatmyquant#qwen4-35b-a3b-35-gb-mobile-splits-to-186-gb-compact-and-full-16-bit-fact-table).
The `fast` modes reduce cold reads but lower the vendor's three-task `xhigh`
averages. The 3.5 GB fast tier scores 71.99%, against 83.50% for stock. A
lower resident-memory number can therefore hide a quality and latency cost.

## KV and RAM maths

### Qwen4-35B-A3B

The [official config](https://huggingface.co/Qwen/Qwen4-35B-A3B/raw/main/config.json)
has 10 full-attention layers, 2 KV heads and head dimension 256. A BF16 K+V
planning bound is:

```text
64K: 65,536 tokens x 10 layers x 2 KV heads x 256 dim x 2 (K,V) x 2 bytes
     = 1,342,177,280 bytes = 1.25 GiB
96K: 98,304 tokens x the same per-token cost
     = 2,013,265,920 bytes = 1.875 GiB
```

This is not a full runtime total. It excludes the 30 linear-attention states,
the sparse-attention indexer, MTP, graphs and temporary buffers. It also does
not prove that every runtime stores KV this way.

For the LAMQ 5.3 GB split, the vendor's 5.30 GB short-context peak converts
to 4.94 GiB. Adding only the main BF16 KV bound gives **6.19 GiB at 64K** and
**6.81 GiB at 96K**, plus the uncounted state above. For the 3.5 GB split the
same lower-bound calculation gives **4.51 GiB** and **5.14 GiB**. These are
not measured long-context totals. They show why the vendor's 3.5 GB or 5.3 GB
number cannot be read as a worker memory requirement.

For Magnitude, the local measurement is stronger than this estimate:
[round 2](magnitude-qwen4-round2-spike.md) passed 6 of 6 runs at 64K with 6
tools. It also recorded 5 unloads at 96K/128K. The unloads came from
Magnitude's own floor check, over by 39-170 MB, while macOS reported normal
pressure. The 12 GiB/96K result is still open.

### Qwen3.5-4B

The [official config](https://huggingface.co/Qwen/Qwen3.5-4B/raw/main/config.json)
has 8 full-attention layers, 4 KV heads and head dimension 256:

```text
FP16 K+V per token = 8 x 4 x 256 x 2 x 2 = 32,768 bytes
64K KV = 65,536 x 32,768 = 2.0 GiB
96K KV = 98,304 x 32,768 = 3,221,225,472 bytes = 3.0 GiB

5.95 GB quant file = 5,950,000,000 / 2^30 = 5.54 GiB
64K total = 5.54 + 2.0 + 1.0 runtime allowance = 8.54 GiB
96K total = 5.54 + 3.0 + 1.0 runtime allowance = 9.54 GiB
```

The 1 GiB runtime allowance is a planning allowance, not a vendor
measurement. The 24 linear-attention states and prefill buffers need a local
measurement. The [Unsloth quant page](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF)
supplies the 5.95 GB file size but no RAM measurement.

### Qwen3.8-27B

The [local LAMQ spike](lookatmyquant-qwen38-spike.md) measured 10.01 GB at
12.5K, 10.90 GB at 40K and 11.60 GB at 61K. The last value is 10.80 GiB. A
straight-line extension to 96K adds roughly 1.1-1.4 GiB, putting the result
around 12 GiB before any safety margin. This is an estimate. It is not a 96K
pass. FP16 KV would be worse. The required `k8v8` mode is already included in
the measurement.

### Inkling-2-Mini

The local report measured a non-monotonic result because the runtime changed
its prefill behavior under pressure. A 14K one-pass prefill peaked at 17.10 GB.
A 45K prompt then ran in pressure-chunked mode and peaked at 10.00 GB. Neither
point establishes a 64K or 96K bound. Do not fit a curve through them. Test an
explicit `--prefill-chunk N` with live pressure and swap monitoring first.

### DeepSeek V4 Flash

The [official preview card](https://huggingface.co/deepseek-ai/DeepSeek-V4-Flash)
reports 284B total and 13B active parameters, 1M context and hybrid compressed
attention. The page's sidebar separately shows 291B total. The official
[V4-Flash-0731 release](https://huggingface.co/deepseek-ai/DeepSeek-V4-Flash-0731)
is a different revision and lists 304B parameters without an activated count.
I do not carry the preview's 284B/13B counts over to 0731. These differences do
not change the memory verdict. The preview [official config](https://huggingface.co/deepseek-ai/DeepSeek-V4-Flash/raw/main/config.json)
has 43 layers, 1 KV head of dimension 512 and mixed compression ratios. A
naive full-KV formula would overstate the cache and still miss the main
problem: expert and table storage.

The [LAMQ README](https://github.com/ShinMegamiBoson/lookatmyquant#deepseek-v41-flash-297-gb-to-27-gb)
publishes V4.1-Flash-1214 tiers, not a V4 Flash tier. Its smallest 27 GB alias
still reports 26.55 GB GPU plus 242.86 GB host memory on NVIDIA. The
[tier card](https://huggingface.co/shinmegamiboson/DeepSeek-V4.1-Flash-1214-LookAtMyQuant-27-177GB)
shows CUDA-only loading and 177.18 GB backbone disk. The README's 177 GB,
203 GB default Engram and 104 GB FP4 Engram figures vary slightly from the
202.8/104.5 GB tier-card values. I use the tier card for the exact backbone
and the README for the Engram ranges. Either way, the total rules out a
10-12 GiB worker even if a future KV calculation is small.

The closest low-RAM claim is a third-party
[MaxQ V4-Flash-0731 build](https://github.com/synchopate/llama-modchip), not a
DeepSeek or LAMQ result. Its author reports 57.99 GiB disk, a 60.5 GiB working
set and at least 61 GiB free RAM at 32K context on a 74 GiB AMD Zen 5 machine.
The 60G cgroup run relied on file reclaim and is not a clean 64 GB result. This
is author-reported, not independently reproduced. It does not support a 10-12
GiB or 36 GB Mac claim.

## Claim checks

| Claim found | Evidence | Verdict | What the low-RAM claim relies on |
|---|---|---|---|
| "DeepSeek V4 Flash runs on a 32 GB Mac." This is an inference from a vendor preset, not a measured claim. | The current LAMQ tier card requires `CUDARuntime` and reports 26.55 GB GPU plus 242.86 GB host for V4.1-Flash-1214. A separate third-party V4-Flash-0731 MaxQ build reports at least 61 GiB free at 32K on AMD. No Apple measurement exists. | **not supported** | Different V4 and V4.1 revisions, aggressive quants, expert/table streaming and large host RAM. The earlier `32gb_mac` README wording is not evidence for the CUDA tier card. No 64K/96K worker evidence. |
| "284B DeepSeek V4 runs on 64 GB RAM, no GPU." This is a [Hacker News claim](https://news.ycombinator.com/item?id=50411961) linked to a third-party project. | The [MaxQ project](https://github.com/synchopate/llama-modchip) reports 57.99 GiB disk, a 60.5 GiB working set and 61 GiB free at 32K on a 74 GiB AMD Zen 5 machine. The 60G cgroup run relied on file reclaim. No independent reproduction is shown. | **partly true** | A heavily modified 0731 quant, 32K context, CPU-only inference and a 74 GiB host. It is not a 10-12 GiB or 36 GB Mac result. |
| "MoE expert offload removes the RAM limit for DeepSeek V4." | LAMQ's smaller V4.1 tiers reduce GPU residency to 68.82-26.55 GB but still report 182.80-242.86 GB host RAM. MaxQ's CPU build still needs about 61 GiB free at 32K. | **partly true** | Expert caches and table storage move from GPU to host RAM and SSD. The total memory requirement remains far above 12 GiB. |
| "Qwen4-35B-A3B runs under a 10 GiB cap at 64K." | Local Magnitude round 2 passed 6 of 6 small worker runs at 64K and 42-60 tok/s. All-Magnitude RSS peaked at 12.55 GiB, and the model unloaded at 96K/128K. | **partly true** | `IQ2_S` 2.75-bit GGUF, automatic expert streaming, 64K context, trimmed tools and Magnitude's own memory accounting. |
| "A trimmed Claude Code worker can use Qwen4 at 64K." | Local round 2: 6 of 6 runs fixed an off-by-one bug, 6-7 turns, 20-27 s, no malformed tool calls. This is one small task, not a coding-quality benchmark. | **confirmed** | The same streamed 2.75-bit setup and 6 built-in tools. It does not extend to 96K or the full tool set. |
| "Qwen4-35B-A3B is stable at 96K in the 10-12 GiB class." | At a 10 GiB cap, 96K unloaded. A 58K prefill at 96K unloaded. At 128K, a 31K cold prefill unloaded. The 12 GiB test is still running separately. | **not supported** | The successful result is 64K only. A 12 GiB result cannot be inferred from the 64K pass. |
| "LAMQ's Qwen4 3.5 GB tier means a 3.5 GB worker." | Vendor peak is 3.50 GB at its tested context. Cold experts and a 6.88 GB compact n-gram table stream from disk. KV, linear state and runtime buffers are extra. | **partly true** | Aggressive expert split, disk streaming and short-context measurement. No 64K/96K worker run. |
| "Qwen3.8-27B 7.2 GB fits an 8-10 GiB worker at 64K." | Vendor reports about 17 tok/s in 7.6 GB at short context. Local 64K measurement is 10.80 GiB at 61K, with 12.8-16.6 tok/s and no prompt cache. | **not supported** | The vendor number is short-context. The local result fits 12 GiB at 61K, not 8-10 GiB. |
| "Qwen3.8-27B can drive a trimmed Claude Code worker at 64K within 12 GiB." | Local LAMQ spike passed 3 of 3 runs at 10.80 GiB peak. Each small task took about 101 s. `--effort medium` was required. | **confirmed** | `k8v8` KV, 6 tools, 61K measured prompt ceiling and 12 GiB total. 96K and useful multi-file coding quality remain unproven. |
| "Inkling-2-Mini 5.4 GB fits an 8-10 GiB worker." | Local 14K one-pass prefill peaked at 17.10 GB, macOS entered warning pressure and swap reached 6.4 GB. A later pressure-chunked 45K prompt peaked at 10.00 GB. | **not supported** | The advertised 5.4 GB is a weight tier, not a safe prefill bound. Chunking may fix it, but that is unmeasured. |
| "AirLLM makes a 671B model a 12 GB local worker." This is a general layer-streaming claim, not a model candidate above. | AirLLM's table is about one layer resident at a time. Its Mac backend supports only Llama/Mistral-style architectures and has no HTTP, tool-call or Claude Code server. | **partly true** | Layer-by-layer disk loading, not a resident model. It does not provide the required worker server or Mac model support. See [AirLLM](https://github.com/lyogavin/airllm#tiny-gpu-huge-models). |

No specific social post was supplied with the task. The table therefore checks
the claims encountered in vendor documentation, the local research record and
the linked Hacker News discussion. Forum sources stay labelled as such. Any
future social claim should be checked against the same four variables:
resident bytes, KV/state, context and runtime.

## Ranked shortlist

### 1. Qwen4-35B-A3B `IQ2_S`, Magnitude, 12 GiB cap, 64K required and 96K gate

**Why first:** fastest measured worker, 42-60 tok/s, working prompt cache and
6 of 6 small-task passes at 64K. Magnitude has an Anthropic Messages route and
`count_tokens`.

**Runtime:** pinned Magnitude CLI, `--ram-max 12GiB`, 6 built-in tools, no user
hooks or MCP expansion. Start at 64K. Promote to 96K only after a full cold
prefill and repeated worker runs stay loaded. Use the existing round-3 result
when it lands. Do not infer it from the 10 GiB runs.

**Main risk:** 96K has unloaded at 10 GiB. At 64K, all-process RSS exceeded
12 GiB even though the engine's own count stayed near its cap. The route also
needs a health check and restart policy because an unloaded model can hang
requests while status says Ready. One 3-line fix does not establish coding
quality.

### 2. Qwen3.5-4B `UD-Q8_K_XL`, Magnitude, 12 GiB cap, test 64K then 96K

**Why second:** the only fully resident candidate with a text-only 96K
estimate below 10 GiB before optional vision parts. It has a documented
`qwen3_coder` tool parser and base-model tool/coding evidence. It is the best
next spike if Qwen4 fails 96K.

**Runtime:** Magnitude, text-only first. Measure actual load, prefill and KV
at 65,536 and 98,304 tokens. Then run the same 6-tool worker contract and the
6-task coding bench. Add vision or DFlash only after the text path passes.

**Main risk:** no Claude Code run and no exact Apple memory measurement. The
9.54 GiB figure is an estimate that omits linear-attention state. BFCL-V4 50.3
and LiveCodeBench v6 55.8 are below the larger candidates' agentic evidence.

### 3. Qwen3.8-27B LAMQ 7.2 GB, 12 GiB cap, 64K only

**Why third:** it works within 12 GiB at 61K and passed 3 of 3 worker runs.
It ranks below Qwen3.5-4B only because 96K is preferred and the extrapolated
96K total has no margin. For a 64K-only worker with proven tool transport, it
is the safer measured fallback.

**Runtime:** `lamq serve` with `--global-kv k8v8 --context 65536 --max-batch 1
--temp 0`. Claude Code needs `--effort medium` or `low`. Cap prompts below the
measured 61K point and add a client timeout.

**Main risk:** no prompt cache means every turn re-prefills the conversation.
The small task took about 100 s. The 96K estimate is about 12 GiB before
safety margin. Quant quality beyond a 1-line fix is untested.

**Not ranked:** Inkling-2-Mini until `--prefill-chunk` proves a memory bound;
DeepSeek V4 Flash until a complete, reproducible Apple measurement shows an
order-of-magnitude reduction in total memory.

## What would change this answer

1. **Qwen4 at 12 GiB/96K passes repeated cold-prefill worker runs:** promote
   it from conditional 64K choice to the 96K worker candidate.
2. **Qwen4 still unloads at 96K:** spike Qwen3.5-4B at 96K, then compare it
   with the measured Qwen3.8 64K fallback on completed coding tasks.
3. **Inkling's bounded prefill stays below 10 GiB through 64K:** add it as a
   quality challenger. Its base card requires permission and final-report
   tests because it warns about destructive actions and inaccurate completion
   reports.
4. **DeepSeek publishes an Apple-reproducible tier:** require total unified
   memory, disk/table size, context, prefill, decode and tool-call results.
   A 27 GB alias or a 32 GB preset is not enough.

## Sources

### Primary model and quant sources

- [DeepSeek-V4-Flash preview](https://huggingface.co/deepseek-ai/DeepSeek-V4-Flash)
  and [official V4-Flash-0731 release](https://huggingface.co/deepseek-ai/DeepSeek-V4-Flash-0731),
  with the [preview config](https://huggingface.co/deepseek-ai/DeepSeek-V4-Flash/raw/main/config.json).
- [DeepSeek-V4.1-Flash model card](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash)
  and the [smallest LAMQ V4.1 tier card](https://huggingface.co/shinmegamiboson/DeepSeek-V4.1-Flash-1214-LookAtMyQuant-27-177GB).
- [Third-party MaxQ V4-Flash-0731 project](https://github.com/synchopate/llama-modchip),
  author-reported and not independently reproduced.
- [Qwen4-35B-A3B model card](https://huggingface.co/Qwen/Qwen4-35B-A3B)
  and [config.json](https://huggingface.co/Qwen/Qwen4-35B-A3B/raw/main/config.json).
- [Qwen4 GGUF quant table](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF).
- [Qwen3.5-4B model card](https://huggingface.co/Qwen/Qwen3.5-4B),
  [config.json](https://huggingface.co/Qwen/Qwen3.5-4B/raw/main/config.json),
  and [Unsloth GGUF quants](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF).
- [Qwen3.8-27B model card](https://huggingface.co/Qwen/Qwen3.8-27B)
  and [LAMQ 7.2 GB quant card](https://huggingface.co/shinmegamiboson/Qwen3.8-27B-LookAtMyQuant-7.2GB).
- [Inkling-2-Mini model card](https://huggingface.co/thinkingmachines/Inkling-2-Mini)
  and [LAMQ 5.4 GB quant card](https://huggingface.co/shinmegamiboson/Inkling-2-Mini-LookAtMyQuant-5.4GB).
- [LookAtMyQuant README](https://github.com/ShinMegamiBoson/lookatmyquant),
  including its
  [DeepSeek V4.1 tiers](https://github.com/ShinMegamiBoson/lookatmyquant#deepseek-v41-flash-297-gb-to-27-gb)
  and [Qwen4 tiers](https://github.com/ShinMegamiBoson/lookatmyquant#qwen4-35b-a3b-35-gb-mobile-splits-to-186-gb-compact-and-full-16-bit-fact-table).

### Runtime and local evidence

- [Magnitude repository and docs](https://github.com/magnitudedev/magnitude),
  including the
  [Claude Code integration](https://github.com/magnitudedev/magnitude/blob/main/docs/integrations/claude-code.mdx).
- [Magnitude, AirLLM and LAMQ runtime review](local-models-magnitude-airllm-lookatmyquant.md).
- [Qwen4 Magnitude 10 GiB spike](magnitude-qwen4-10gb-spike.md).
- [Qwen4 Magnitude round 2](magnitude-qwen4-round2-spike.md): pinned 0.3.37,
  64K stable with 6 tools, 96K/128K unloads.
- [Qwen3.8 and Inkling LAMQ spike](lookatmyquant-qwen38-spike.md): measured
  memory, speed, worker runs, prompt-cache and prefill behavior.
- [AirLLM README](https://github.com/lyogavin/airllm) for the layer-streaming
  comparison and its Mac limits.
