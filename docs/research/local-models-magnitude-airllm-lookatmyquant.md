# Local models for Helm workers: Magnitude, AirLLM, LookAtMyQuant

Date: 2026-12-17. Scope: repository and documentation review only. Nothing was cloned, installed, downloaded as a model, or run. Claims below come from the linked repository files or project pages. Stars and issue counts are a GitHub API snapshot from 2026-12-17, not a quality measure.

Machine checked: MacBook Pro, Apple M5 Max, 36 GB unified memory (`system_profiler SPHardwareDataType`).

## Answer first

- **Magnitude: go to a spike.** It is the shortest path. It already documents a Claude Code connection and serves an Anthropic-compatible Messages API, including tool use and streaming. It can reuse Helm's Claude Code launch path, but `DISPATCH_MODEL=magnitude` does not work today. Helm would need a second settings/route opt-in, or a general local-model route.
- **AirLLM: no-go for Helm workers.** It is a Python inference library, not a server. Its macOS backend supports only Llama/Mistral-style models and returns text from `generate`; it has no Anthropic/OpenAI endpoint, tool-call protocol, or agent integration. A worker would need a new serving process and launch path, and the layer-from-disk design has no published Mac agent-speed evidence.
- **LookAtMyQuant: go to a narrow spike, not a general adoption.** It is a quantization compiler plus its own MLX/CUDA/Swift runtimes, not a general GGUF checker. `lamq serve` exposes Anthropic `/v1/messages`, OpenAI `/v1/chat/completions`, `/v1/responses`, streaming, and tool calls. The fit is promising, but the server is younger and narrower than Magnitude, and its 32K default context is smaller than the roughly 40K worker prompt measured in the Ergo spike.

Any build needs a benchmark first. Use the existing six-task Ergo bench, plus the worker-contract checks below, before adding a Helm route.

## Helm's current worker contract

`orchestration/lib/dispatch-task.sh` builds the worker command in `_build_launch_cmd()`:

```text
env -u TMUX CLAUDE_IN_TMUX=1 [CLAUDE_CODE_DISABLE_CLAUDE_MDS=1] \
  claude -p --input-format stream-json --output-format stream-json --verbose \
  --include-partial-messages --replay-user-messages \
  --model <model> [--settings <file>] [--effort <effort>] \
  --permission-mode auto --permission-prompt-tool stdio \
  [--mcp-config ... --allowedTools mcp__helm-report__report_problem] \
  --name <label> --append-system-prompt-file worker-dependency-awareness.md \
  [--append-system-prompt ... | --resume <id>]
```

The non-Anthropic route is `orchestration/lib/ergo-route.sh`:

- `DISPATCH_MODEL=ergo` passes the allowlist at `dispatch-task.sh:766-775`; any other unknown name is rejected.
- `ergo_dispatch_check` requires `http://127.0.0.1:4000/health/liveliness` and `~/.config/helm-ergo/claude-settings.json`.
- `ergo_launch_flags` adds `--model` and `--settings`.
- The settings file supplies `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_MODEL`, all three `ANTHROPIC_DEFAULT_*_MODEL` values, `CLAUDE_CODE_SUBAGENT_MODEL`, and `ENABLE_TOOL_SEARCH=true`. It points at LiteLLM on `127.0.0.1:4000`.
- This is still the normal Claude Code CLI. Claude Code calls the Anthropic Messages API; Helm reads Claude Code's stream-json output. A local server does **not** need to emit Helm's stream-json itself.
- `ergo-route.sh` is also the removal switch: delete it and `ergo` becomes invalid. `ErgoProxyLauncher.swift` starts the proxy with the app.

Therefore Magnitude and LookAtMyQuant need a **new provider setting/route**, not a new worker UI or a replacement for Claude Code. They cannot be selected through the existing opt-in by name alone. A general route would need a health check, a settings file with all model aliases, and a selected local model ID.

## What each tool is, models, runtime, API, maturity

### Magnitude

**What it is.** An Apache-2.0 Rust inference engine and desktop/CLI product. It places model parts across GPU VRAM, system RAM, and SSD, with per-machine kernels and speculative decoding. It runs GGUF models in supported families, including existing GGUF files from other tools ([README](https://github.com/magnitudedev/magnitude#readme), [model docs](https://github.com/magnitudedev/magnitude/blob/main/docs/models.mdx), [catalog](https://github.com/magnitudedev/magnitude/blob/main/inference/catalog/models.json)).

**Models/runtimes.** Apple Silicon, NVIDIA, AMD, Intel, and CPU; macOS, Linux, Windows, CLI, and Docker. The catalog includes Qwen 3.5–4, Gemma 4, Inkling 2, and DeepSeek V4.1 families. Its benchmark page lists MoE models such as Inkling 2 Mini/Small, Qwen 3.8 Flash Next, and GLM 5.3 Flash. Supported GGUF quants and fine-tunes are the practical model set; not every GGUF architecture is supported.

**API shape.** A local server on port 10100 exposes:

- OpenAI: `/inference/v1/models`, `/inference/v1/chat/completions`, `/inference/v1/responses`.
- Anthropic: `/inference/anthropic/v1/messages` and `/v1/messages/count_tokens`.
- Streaming SSE, model listing, and health ([API overview](https://github.com/magnitudedev/magnitude/blob/main/docs/api/overview.mdx), [endpoints](https://github.com/magnitudedev/magnitude/blob/main/docs/api/endpoints.mdx)).

The Claude Code guide says **Connect** writes the gateway settings and starts:

```sh
claude --model anthropic-local/MODEL_ID
```

It also maps requests for Claude model names, including built-in subagents, to the loaded local model ([Claude Code integration](https://github.com/magnitudedev/magnitude/blob/main/docs/integrations/claude-code.mdx)). This is the strongest direct evidence of fit with Helm's launch model.

The Anthropic implementation is substantive, not just a URL alias. `inference/engine/serving/src/anthropic.rs` handles text, thinking, base64 images (not URL images), `tool_use`/`tool_result`, tool choice, `cache_control`, `count_tokens`, stop reasons, streaming content blocks, and usage/cache fields ([source](https://github.com/magnitudedev/magnitude/blob/main/inference/engine/serving/src/anthropic.rs)).

**Hardware and speed.** Magnitude's own benchmark uses a 4K-token coding prompt, one stream, prompt cache off, speculative decoding on. On a Mac mini M5 Pro with 48 GB, reported decode speeds include 75 tok/s for a 19 GB NVFP4 model, 99 tok/s for a 44 GB NVFP4 model, 56 tok/s for a 66 GB Q2_0 model, and 13 tok/s for a 249 GB IQ2_XXS model. The 249 GB case is disk streaming, not a 249 GB RAM requirement ([benchmark page](https://magnitude.dev/benchmarks)).

This Mac has 36 GB, not 48 GB, and an M5 Max rather than the benchmark's M5 Pro. Do not copy those numbers as local results. The 19–44 GB tiers are the relevant candidates, but model, KV cache, OS, and other workers all share the same 36 GB. Magnitude's recommender estimates fit and speed per machine; a local measurement is still required.

**Maturity.** 21,565 stars, 1,762 forks, 110 open issues, Apache-2.0, last push 2026-12-17; CLI release `@magnitudedev/cli@0.3.36` was published 2026-12-17 ([repository](https://github.com/magnitudedev/magnitude), [release](https://github.com/magnitudedev/magnitude/releases)).

### AirLLM

**What it is.** An Apache-2.0 Python library that keeps one layer on the device at a time and loads/streams the rest from disk. It is an inference/training library, not a model server or agent product ([README](https://github.com/lyogavin/airllm#readme), [MLX backend](https://github.com/lyogavin/airllm/blob/main/air_llm/airllm/airllm_llama_mlx.py)).

**Models/runtimes.** The general PyTorch path claims Llama 2/3/3.1/3.3/4, Qwen 1–3.8 including MoE and FP8, DeepSeek V2/V3/R1, Mistral/Mixtral, Phi, Gemma, ChatGLM, Baichuan, InternLM, Yi, and Kimi K3 ([supported models](https://github.com/lyogavin/airllm#supported-models)). That list must not be read as Mac support.

The Mac section is much narrower: Apple Silicon, MLX plus torch, and only `LlamaForCausalLM` and `MistralForCausalLM`; other architectures raise an error ([macOS section](https://github.com/lyogavin/airllm#macos), [Mac notebook](https://github.com/lyogavin/airllm/blob/main/air_llm/examples/run_on_macos.ipynb)).

**API shape.** `AutoModel.from_pretrained(...)` followed by tokenizer and `generate(...)`. PyTorch can use `TextStreamer`. On macOS, `generate()` takes input IDs positionally, ignores `streamer`, and returns decoded text ([chat/streaming section](https://github.com/lyogavin/airllm#chat-models-and-streaming-output)). There is no HTTP server, Anthropic/OpenAI endpoint, tool-call schema, session protocol, or Claude Code integration in the repository. The public package entry point is the Python API ([`__init__.py`](https://github.com/lyogavin/airllm/blob/main/air_llm/airllm/__init__.py)).

**Hardware and speed.** The memory claims are for one layer resident at a time: roughly 4 GB GPU VRAM for Llama 70B, 8 GB for Llama 3.1 405B, and 12 GB for DeepSeek-V3 671B ([table](https://github.com/lyogavin/airllm#tiny-gpu-huge-models)). They are not claims of fast generation. The model must first be split into layer shards, so disk space and read speed matter. Optional 4-bit/8-bit compression claims up to 3x speedup, but the README gives no absolute Mac tokens/second for an agent workload ([compression section](https://github.com/lyogavin/airllm#model-compression---3x-inference-speed-up)).

On this 36 GB Mac, AirLLM's Mac restriction to Llama/Mistral-style models is a bigger constraint than RAM. One process per worker would also repeat model loading and memory use. There is no evidence here for concurrent workers or low-latency tool turns.

**Maturity.** 44,438 stars, 4,605 forks, 169 open issues, Apache-2.0; latest release `v4.0.1` on 2026-11-23; last push 2026-12-17 ([repository](https://github.com/lyogavin/airllm), [release](https://github.com/lyogavin/airllm/releases/tag/v4.0.1)). The project is active, but its Mac backend does not change the worker verdict.

### LookAtMyQuant

**What it is.** An MIT-licensed quantization compiler and runtime family for Apple Silicon MLX, NVIDIA CUDA, and iOS/macOS Swift. It measures the output damage from compressing each stored piece, then allocates a bit budget. It also has `gguf_compiler.py`, but its serving/runtime docs center on its own formats: `lamq.json`, `opgraph-packed-1`, `turbo4-packed-1`, `qwen4-packed-1`, and `inkling2-packed` ([README](https://github.com/ShinMegamiBoson/lookatmyquant#readme), [compiler notes](https://github.com/ShinMegamiBoson/lookatmyquant/blob/main/results/COMPILER.md), [packaging](https://github.com/ShinMegamiBoson/lookatmyquant/blob/main/pyproject.toml)).

It is therefore **not** a generic "choose any GGUF and check it" tool. Its practical relation to a Helm local-model route is: supply supported quantized models, serve them through `lamq serve`, and use its quality/memory measurements to pick a tier.

**Models/runtimes.** Published examples include DeepSeek-V4.1-Flash tiers, Qwen4-35B-A3B tiers from 3.5 GB to 18.6 GB, Inkling-2-Mini 3.9–12.8 GB, Qwen3.5-4B at 1.2 GB or 3.6 GB, Qwen3.8-27B at 7.2 GB, and Sovereign ([published models](https://github.com/ShinMegamiBoson/lookatmyquant#published-models)). The HTTP server section says `lamq serve` serves packed Inkling-2-Mini and Qwen4 models on Apple Silicon or CUDA; the DeepSeek examples also show `lamq serve model --engram fp4` ([server section](https://github.com/ShinMegamiBoson/lookatmyquant#http-server-and-browser-chat-lamq-serve)).

**API shape.** `lamq serve <model> --port 8080` provides:

- `POST /v1/chat/completions`, `POST /v1/responses`, `POST /v1/messages`, `/v1/models`, `/health`.
- Streaming, reasoning, tools, and prompt/prefix caching.
- Anthropic `developer`/system message mapping; `tools` is supported, but forced tool choice is rejected with HTTP 400.
- Default context 32,768 tokens; loopback binding by default; optional bearer/`x-api-key` auth.

These claims are in the README and implemented in `runtime_mlx/server.py`. That file translates Anthropic `tool_use` and `tool_result` blocks, maps thinking to reasoning effort, emits Anthropic content blocks and SSE events, and reports input/output/cache-read usage ([route table](https://github.com/ShinMegamiBoson/lookatmyquant/blob/main/runtime_mlx/server.py#L1710-L1816), [Anthropic conversion](https://github.com/ShinMegamiBoson/lookatmyquant/blob/main/runtime_mlx/server.py#L380-L535), [Anthropic responses](https://github.com/ShinMegamiBoson/lookatmyquant/blob/main/runtime_mlx/server.py#L1842-L2110), [server tests](https://github.com/ShinMegamiBoson/lookatmyquant/blob/main/runtime_mlx/test_server.py)).

Two protocol gaps need testing rather than assumption: there is no `/v1/messages/count_tokens` route in this server, and the README only promises `tool_choice` values `auto` and `none`. Claude Code may or may not require the missing endpoint in a headless run.

**Hardware and speed.** This is the only one of the three with published M5 Max numbers on the same chip family as this Mac. For Qwen4-35B-A3B, the README reports:

| Tier | Peak RAM/GPU memory | M5 Max decode | Disk, compact edition |
|---|---:|---:|---:|
| 18.6 GB | 18.57 GB | 44.1 tok/s | 26.49 GB |
| 14.0 GB | 14.02 GB | 31.7 tok/s | 21.94 GB |
| 11.8 GB | 11.85 GB | 43.5 tok/s | 19.77 GB |
| 5.3+17.5 GB split, stock | 5.30 GB | 10.3 tok/s | 22.09 GB |
| 5.3+17.5 GB split, fast | 5.30 GB | 12.8 tok/s | 22.09 GB |

Source: [Qwen4 tier table](https://github.com/ShinMegamiBoson/lookatmyquant#qwen4-35b-a3b-35-gb-mobile-splits-to-186-gb-compact-and-full-16-bit-fact-table). These are vendor measurements, not Helm measurements, and long-context KV memory is extra. The 11.8 GB tier is faster than the ranked 8-10 GiB candidates, but its 11.85 GB peak alone is 11.04 GiB, so it is outside the new total-memory target before KV is counted.

The 32K default context is a concrete risk: the Ergo spike measured a fixed Claude Code prompt of about 40K tokens. A worker needs a larger `--context` if the model supports it, or it will hit context overflow before useful work.

**Maturity.** 1,351 stars, 96 forks, 17 open issues, MIT, version 0.8.7; repository created 2026-10-31, last push 2026-12-16 ([repository](https://github.com/ShinMegamiBoson/lookatmyquant), [pyproject](https://github.com/ShinMegamiBoson/lookatmyquant/blob/main/pyproject.toml)). It is much younger and narrower than the other two. Its tests cover the server's OpenAI/Anthropic shapes, but this review found no evidence of an end-to-end Claude Code worker run.

## 8-10 GiB target and ranked model choice

### Budget correction and measurement rules

The target is now **8-10 GiB total model memory**: resident weights, KV/state, and runtime at a 40K-token worker prompt plus 8K output (48K), and separately at 65,536 tokens (64K). This replaces the earlier method that subtracted the sum of process RSS from 36 GiB and required 8 GiB spare.

That old RSS-sum method was too low for choosing the target. RSS can count shared pages more than once, and subtracting it from physical RAM treats reclaimable `inactive` and `purgeable` pages as unavailable. The follow-up reference snapshot was about 15 GB available and 20.7 GB hard in use. A fresh read-only `vm_stat` check here gave 14.59 GiB free + inactive + purgeable, 21.31 GiB active + wired + compressed, 77% free in `memory_pressure`, and zero swapins/swapouts. Those figures support the correction, but they do not set the model budget. The 8-10 GiB figure is the requested budget.

All calculations below use binary GiB for model memory and decimal GB only when quoting a vendor. Hugging Face byte counts are divided by 2^30. Vendor tier names such as "7.2 GB" are labels. The KV estimates use 48,000 tokens for the 48K case and 65,536 for 64K. Add 1 GiB for runtime, graph, and temporary buffers where a measured total is not available. This is an allowance, not a vendor measurement. No model or runtime was installed, downloaded as weights, or run.

### KV calculations

- **Qwen3.8-27B:** 64 layers, full attention every fourth layer, 4 KV heads, head dimension 256 ([config](https://huggingface.co/Qwen/Qwen3.8-27B/blob/main/config.json)). FP16 KV is about 2.93 GiB at 48K and 4.00 GiB at 64K. Eight-bit K and V halves those to 1.465 GiB and 2.00 GiB. LookAtMyQuant's `kXvY` parser accepts `--global-kv k8v8`; its `opgraph-packed-1` loader passes that mode to the Qwen3.5/3.8 KV quantizer ([`runtime_mlx/kv_q35.py`](https://github.com/ShinMegamiBoson/lookatmyquant/blob/1b114adb6c3d6b04d7356fb02a86dea097866f2c/runtime_mlx/kv_q35.py), [`runtime_mlx/runtime.py`](https://github.com/ShinMegamiBoson/lookatmyquant/blob/1b114adb6c3d6b04d7356fb02a86dea097866f2c/runtime_mlx/runtime.py)). Linear-attention state is not separately counted, so the spike must measure it.
- **Inkling-2-Mini:** the source prices exact Q8 at 17.0 KiB/token and the K2V1 tail at 3.25 KiB/token across 8 global visits ([`k2v1_kernels.py`](https://github.com/ShinMegamiBoson/lookatmyquant/blob/main/runtime_mlx/inkling/k2v1_kernels.py)). The conservative estimate is 20.25 KiB/token plus 0.156 GiB local KV: 1.083 GiB at 48K and 1.422 GiB at 64K. Actual use can differ where the tail replaces exact entries.
- **Qwen3.5-4B:** 8 full-attention layers with the same KV-head geometry give a conservative 1.465 GiB FP16 KV at 48K and 2.00 GiB at 64K ([config](https://huggingface.co/Qwen/Qwen3.5-4B/blob/main/config.json)).

### Ranked shortlist for 8-10 GiB

The rank is for a first worker-contract and coding-quality spike, not proof that the quantized model can drive Claude Code. "Resident/base" includes weights and the stated runtime basis. Speed is vendor evidence, not a Helm measurement.

| Rank | Model and runtime | Resident/base GiB | KV GiB, 48K / 64K | Total GiB, 48K / 64K | Expected speed and source |
|---:|---|---:|---:|---:|---|
| 1 | **Qwen3.8-27B 7.2 GB, LookAtMyQuant MLX, `--global-kv k8v8`** | 7.08: vendor reports 7.6 GB in use for generation | 1.465 / 2.00, 8-bit K and V | **8.54 / 9.08** | About 17 tok/s on M5 Max in 7.6 GB, short-context vendor result; no 64K speed published ([tier card](https://huggingface.co/shinmegamiboson/Qwen3.8-27B-LookAtMyQuant-7.2GB)) |
| 2 | **Inkling-2-Mini 5.4 GB, LookAtMyQuant MLX, `--global-kv k2v1`** | 5.60 weights + 1.00 runtime + 0.17 optional drafter | 1.083 / 1.422, estimated | **7.85 / 8.19** with drafter; 7.68 / 8.02 without | No speed published for this 5.4 GB tier. The 29.4 tok/s K2V1 result is the 12.8 GB model at 500K, not this tier ([tier table](https://github.com/ShinMegamiBoson/lookatmyquant#inkling-2-mini-39-gb-to-128-gb-plus-3956-gb-flash-split)) |
| 3 | **Qwen3.5-4B `UD-Q8_K_XL` GGUF, Magnitude, `Whole` plan** | 5.65 file bytes + 1.00 runtime | 1.465 / 2.00, conservative FP16 | **8.11 / 8.65** | No exact published agent result for this file. `magnitude models show qwen3.5-4b` gives a hardware-aware long-agent estimate, not a benchmark ([recommendation docs](https://github.com/magnitudedev/magnitude/blob/20d05144044702b535f4528afbf113a5d35c6740/cli/src/agent-docs/topics/recommendations.md)) |

The Qwen3.8 7.08 GiB baseline is the vendor's measured 7.6 GB generation footprint, not a bare-weight file. Its published split is unavailable, so the table adds the full estimated KV without another runtime allowance and is conservative if some KV was already included. Using FP16 KV instead would total about **10.01 GiB at 48K and 11.08 GiB at 64K**, outside the budget. The 8-bit mode is therefore required for the 64K target.

The Inkling 5.4 GB tier contains 5.377 GB of text weights and a 636.6 MB BF16 vision tower, 6.014 GB total on disk ([tier card](https://huggingface.co/shinmegamiboson/Inkling-2-Mini-LookAtMyQuant-5.4GB)). The optional DSpark drafter is 179 MB. Both variants fit the target.

The Qwen3.5 row is text-only. Its catalog vision projector is 675,569,216 bytes and the DFlash drafter is 685,134,176 bytes ([catalog](https://github.com/magnitudedev/magnitude/blob/main/inference/catalog/models.json)). Adding both gives **9.38 GiB at 48K and 9.92 GiB at 64K**, still inside 10 GiB but with little margin.

### Quality evidence behind the rank

1. **Qwen3.8-27B LookAtMyQuant 7.2 GB.** The base model reports Terminal Bench 2.1 73.0, SWE-bench Pro 61.7, DeepSWE 1.1 42.2, and CoWorkBench 70.7 ([base card](https://huggingface.co/Qwen/Qwen3.8-27B)). The quantized tier reports HumanEval 73.8% versus 77.4% for the original, math 401/540 = 74.3% matching the original, MMLU 78.8%, and GSM8K 94.5% ([quant card](https://huggingface.co/shinmegamiboson/Qwen3.8-27B-LookAtMyQuant-7.2GB)). This is the best combination of agentic-coding evidence, quant-specific code evidence, measured same-chip speed, and fit. Quantized tool-use reliability in Claude Code remains unknown.
2. **Inkling-2-Mini 5.4 GB.** The base model reports Terminal Bench 2.1 71.6, SWE-bench Pro v2 (Hard) 77.9, SWE-bench Verified 79.2, DeepSWE 1.1 48.2, and MCP Atlas 82.7 ([base card](https://huggingface.co/thinkingmachines/Inkling-2-Mini)). The quant tier reports 942/1,206 = 78.1% across its held-out suite, no-thinking HumanEval 95.7%, high-effort HumanEval 91.5%, and 16/16 16K multi-needle recall ([quant card](https://huggingface.co/shinmegamiboson/Inkling-2-Mini-LookAtMyQuant-5.4GB)). It could win the local coding bench, but its speed at this tier is unknown. The base card also warns about repetitive reasoning loops and weaker agentic reliability, including destructive actions without confirmation and inaccurate completion reports. Permission-card and final-report tests are therefore mandatory.
3. **Qwen3.5-4B `UD-Q8_K_XL`.** The base model reports LiveCodeBench v6 55.8, BFCL-V4 50.3, and TAU2-Bench 79.9 ([base card](https://huggingface.co/Qwen/Qwen3.5-4B)). It has lower expected coding/tool quality than the first two, and this GGUF quant has no published tool-use result. Its value is a practical test of Magnitude's engine and Claude Code route inside the same memory budget.

### Top pick

**Qwen3.8-27B LookAtMyQuant 7.2 GB with `--global-kv k8v8 --context 65536` through `lamq serve`.**

It is the only candidate with base-model agentic coding evidence, quant-specific coding evidence, and a same-chip speed measurement while fitting 8-10 GiB at both context points. The first gate is transport, not quality: the server source accepts `opgraph-packed-1` and routes this KV mode, but the README does not publish a Qwen3.8 `lamq serve` worker example. The server sets its prompt cache to `None` for `opgraph-packed-1`, so this is a single-stream, no-prefix-cache test; do not apply the stacked Inkling prompt-cache rule to it. If 8-bit KV damages tool calls or long-context recall, the fallback is Inkling 5.4 GB with K2V1. FP16 KV on Qwen3.8 is not a budget-compatible fallback.

### Near misses as fully resident models

GGUF rows below exclude vision projectors and drafters. Including those bytes makes the miss larger. A supported streamable MoE can still be a candidate through Magnitude's automatic `Streamed` plan, as ranked above.

| Model | 48K total and reason it misses |
|---|---|
| Qwen3.8-27B Magnitude `IQ2_S` | 8.62 GiB file + 1.465 GiB KV + 1 GiB runtime = 11.09 GiB. The same repository's `IQ2_XS` file (not in the catalog's listed variants) is 7.84 GiB, still 10.31 GiB total. |
| Inkling-2-Mini Magnitude `Q2_K_XL`, whole-resident attempt | 9.12 GiB file + 1.083 GiB KV + 1 GiB runtime = 11.20 GiB. The alternate `IQ2_S` file is 8.36 GiB, still 10.44 GiB total. |
| Qwen4-35B-A3B LookAtMyQuant 11.8 GB | Vendor peak alone is 11.85 GB = 11.04 GiB before KV; about 11.50 GiB at 48K with estimated Q8 KV. |

### Can Magnitude cap a larger model to 8-10 GiB and stream the rest from SSD?

**Yes for a supported streamable MoE, through a global RAM cap and automatic placement. No for an exact manual per-model layer/expert budget.**

The exact CLI is:

```sh
magnitude memory set --ram-max 10GiB --ram-reserve 8GiB
magnitude memory show
magnitude memory reset
magnitude models show <model-id>
```

`--ram-max` is the maximum system/unified RAM Magnitude may use; `--ram-reserve` is RAM kept free for the OS and apps. `--vram-max`, `--vram-reserve`, and `--device` are also available ([CLI source](https://github.com/magnitudedev/magnitude/blob/20d05144044702b535f4528afbf113a5d35c6740/cli/src/commands/inference.ts)). The equivalent config is `~/.magnitude/config.json` with `memoryLimits: { host: { maxBytes, reserveBytes }, vram: {...}, devices: {...} }` ([config docs](https://github.com/magnitudedev/magnitude/blob/20d05144044702b535f4528afbf113a5d35c6740/packages/storage/src/types/config.ts)). ([`options.rs`](https://github.com/magnitudedev/magnitude/blob/20d05144044702b535f4528afbf113a5d35c6740/inference/engine/src/options.rs)) says these limits are overlaid onto the worker device catalog so service assessment, load preview, and runtime enforcement use the same values.

At load preview, `PlanForm` chooses `Whole` or `Streamed`. A streamed plan sizes an expert bank to live memory ([`budget.rs`](https://github.com/magnitudedev/magnitude/blob/main/inference/engine/executor/src/planning/budget.rs)). `ModelPlacement` then reports four weight locations: `device_bytes` for weights held on the serving device, `host_bytes` for host-tier weights, `disk_bytes` for routed experts not held, and `lookup_disk_bytes` for table rows not held ([`assess.rs`](https://github.com/magnitudedev/magnitude/blob/main/inference/engine/executor/src/assessment/assess.rs)). Resident weights and expert slots, conversation/KV state, graphs/buffers, and host tables that fit stay in memory. Missing routed experts stream from the model file on SSD; missing table rows are looked up on disk. The OS file cache is separate from the planner's resident accounting, so the spike must measure actual process memory.

The UI's "Experts this machine allows 60%, the rest read from disk", "Expert floor", and "ceiling" are planner/status output, not a documented user placement control ([status test](https://github.com/magnitudedev/magnitude/blob/20d05144044702b535f4528afbf113a5d35c6740/cli/src/commands/expert-streaming.test.ts)). No flag was found to pin exactly N layers or N% of experts for one model. The global cap also does not guarantee a load: Magnitude may reduce context to the largest fitting power of two, down to its 32K floor, or reject the plan ([hardware docs](https://github.com/magnitudedev/magnitude/blob/main/docs/hardware.mdx)). This automatic streaming applies to supported streamable MoE models; no equivalent dense-layer streaming control was found.

No published speed was found specifically for an 8-10 GiB capped streamed placement on this Mac. The M5 Pro 48 GB benchmark rows describe other placements. `models recommend` and `models show` provide hardware-aware estimates for a long agent conversation, including placement and speed at context, but they are estimates rather than local measurements.

## Side-by-side

| | Magnitude | AirLLM | LookAtMyQuant |
|---|---|---|---|
| Primary role | Local inference engine plus agent connections | Python layer-streaming inference/training library | Quantization compiler plus MLX/CUDA/Swift runtimes |
| Local models | Supported GGUF families, quants, fine-tunes; several large MoEs | Broad on PyTorch/CUDA; **Mac: Llama/Mistral-style only** | Its compiled/packed Inkling, Qwen4, DeepSeek, and related checkpoints; not arbitrary GGUF serving |
| API shape | OpenAI Chat/Responses and Anthropic Messages, streaming, count tokens | In-process `generate`; no server API | OpenAI Chat/Responses and Anthropic Messages, streaming; no count-tokens route |
| Claude Code evidence | Documented Connect flow and `anthropic-local/MODEL_ID` | None | README says direct `/v1/messages`; implementation and tests exist, no Helm-style run |
| Tool calls | `tool_use`/`tool_result`, tool choice, parallel flag | None | Auto/none tool choice; forced choice returns 400 |
| Fit with `DISPATCH_MODEL=ergo` pattern | Same Claude CLI and `--settings` shape; add a Magnitude route | Needs a new server and launch path | Same Claude CLI and `--settings` shape; add a LookAtMyQuant route |
| On this 36 GB M5 Max, 8-10 GiB target | Qwen3.5-4B `UD-Q8_K_XL`: 8.11 GiB at 48K / 8.65 GiB at 64K with FP16 KV. Larger supported MoEs use a global `--ram-max` plus automatic expert streaming; no exact manual layer/expert cap | RAM is not the only issue; Mac model support and disk-layer speed are blockers | **Qwen3.8-27B 7.2 GB + `k8v8`: 8.54 / 9.08 GiB**; Inkling 5.4 GB + K2V1: 7.85 / 8.19 GiB with drafter |
| Concurrent workers | Designed for shared prefix caches and flexing KV memory | No server/concurrency story; one process per worker is the likely cost | Continuous batching for some Inkling configs; single-stream modes for others; not measured on this Mac |
| Maturity | 21.6k stars, CLI 0.3.36, active daily | 44.4k stars, v4.0.1, active | 1.35k stars, v0.8.7, created 2026-10-31 |
| Verdict | **Go to spike** | **No-go for workers** | **Go to narrow spike** |

## What would break or needs proof

Helm reads Claude Code stream-json in `ConversationParser.swift`: `system`, `user`, `assistant`, `stream_event`, `result`, `control_response`, `rate_limit_event`, and subagent messages tagged with `parent_tool_use_id` (Helm source: `Sources/Helm/ConversationParser.swift:142-215`). The local server supplies only the model API underneath Claude Code.

| Area | Risk with a local backend | Magnitude | AirLLM | LookAtMyQuant |
|---|---|---|---|---|
| `system/init` and session | Claude Code must still emit init, session ID, MCP status, and model name. An unrecognized model can produce warnings even when generation works. | Likely through the CLI; test gateway discovery and `anthropic-local/` IDs | No route | Likely through the CLI; test model ID and init |
| `assistant` / `user` / `stream_event` | Missing deltas, wrong stop reasons, or malformed tool JSON can leave turns running or lose text/tool pairing. | Implements Anthropic SSE with text/thinking/tool blocks; needs an actual CLI run | Not applicable without a new server | Implements Anthropic SSE; needs an actual CLI run |
| `result` | A missing/error result breaks completion, cost, status, and handoff. Tool errors and max-token stops must map correctly. | Needs test | No | Needs test |
| Tool use | Model must follow the tool grammar and return valid arguments. Claude Code executes tools; the server must only request them correctly. | Supports tool blocks and tool choice | No support | Supports tools; only auto/none; parser must handle Helm's many MCP tools |
| Permission cards | `can_use_tool` is a Claude Code stdio control request. Helm answers it with `control_response` (`ControlRequests.swift`, `ControlAnswerWriter.swift`). The backend cannot approve anything. If a tool call is not parsed, no card appears; if the CLI protocol differs, cards can hang. | Same CLI path, but must prove a held Bash/Edit call still raises a card | No path | Same CLI path, but must prove a held call still raises a card |
| Subagents | `CLAUDE_CODE_SUBAGENT_MODEL` and default aliases must resolve to the local model. Magnitude explicitly redirects built-in subagent requests; other servers must do the equivalent or subagents fail. | Documented | No | Single served model; set every alias and test nested tool use |
| MCP and `helm-report` | The report tool, lean-ctx tools, and permission allow rules are just more tool calls. More tools also enlarge the prompt. | Needs multi-tool test | No | Needs multi-tool test; request tools are rendered through the model template |
| Cost fields | Ergo already showed Claude Code can report a wrong `total_cost_usd` for an unknown model. Helm reads `result.model_usage_since_last_result` and per-message `usage` (`input_tokens`, `output_tokens`, cache fields), then prices by `orchestration/price-table.json`. A local model absent from that table is **unpriced**, not free; cap logic can hold for `unpriced-model`. | Reports usage/cache fields; still needs price/cap policy | No usage events | Reports input/output/cache-read; missing cache-creation is not itself fatal, but price/cap policy is still needed |
| Context and caching | A 40K-token worker prompt plus tool output must fit. Prefix caching affects speed, not just cost. | Context discovery/config exists; cache fields exist; measure hit rate | `max_seq_len` is 512 in the MLX constructor and there is no server cache | **32K default is too small**; raise `--context`, verify model limit and prompt cache |
| Images | Ergo's known limit is no image blocks. | Base64 images supported, URL images rejected; model must support vision | Mac path is text-oriented and narrow | Only vision-capable builds; test `--vision auto` |
| Classifier/stop sequences | Ergo needed a proxy-side `stopSequences` fix. Permission/auto-mode classification may use the same backend. | Source supports stop sequences; test classifier path | No | Test stop and classifier behavior |
| Service lifecycle | A worker should not start a multi-GB model load per dispatch. Health checks and one shared service are needed. | Desktop/CLI service and model list fit a shared route | No service | `lamq serve` fits a shared route; model load and memory need a supervisor decision |

## Recommendation and next tasks

### Magnitude: go to `/cad-spike`

**Spike:** "Run one Helm worker contract through Magnitude on this Mac." Time-box it; no `dispatch-task.sh` change until the result.

1. Test the in-RAM candidate first: Qwen3.5-4B `UD-Q8_K_XL` from Magnitude's catalog. Use `magnitude memory set --ram-max 10GiB --ram-reserve 8GiB`, then `magnitude memory show --json` and `magnitude models show qwen3.5-4b --json`. Record the selected file, context, estimated long-agent speed, and `device_bytes`/`host_bytes`/`disk_bytes`/`lookup_disk_bytes`. Reject the row if the planned context is below 64K or planned memory exceeds 10 GiB. Add the DFlash drafter and vision projector only as a second run; they bring the estimate to 9.38/9.92 GiB.
2. Start the documented gateway. Capture the settings it writes. Run a bare `claude -p --output-format stream-json --verbose` first, then a scratch worker-shaped launch.
3. Measure 48K prompt-plus-output and a separate 65,536-token case. Record load time, peak resident memory, prefill and decode speed, and the actual context accepted. Then run the six tasks from `~/.config/helm-ergo/bench/` against both the local route and the existing Sonnet baseline. Compare hidden tests, turns, wall time, and memory. Do not claim a cost saving: local cost is hardware/time and reliability.
4. Test capped MoE placement separately, using a catalogued supported streamable MoE such as Qwen4-35B-A3B `IQ2_S` or Qwen3.8-Flash-Next `Q2_0`. Keep the same 10 GiB cap. Record whether the plan is `Whole` or `Streamed`, resident/host/disk bytes, hot expert percentage, served context, SSD reads, and prefill/decode speed. Check that OS file cache does not push total memory past the target. This tests the automatic planner; there is no exact per-model layer/expert flag to set.
5. Before integration, require all of these on the better-performing placement: plain reply; Read/Edit/shell; lean-ctx MCP; `helm-report`; a held permission card with Allow and Deny; one subagent; a 40K-token prompt; image block; two concurrent workers; correct `result` and usage. Record every failure and whether it is model, server, or Claude Code behavior.
6. Only after a passing benchmark, add a small provider-neutral settings route and a `magnitude` opt-in. Keep `ergo` behavior unchanged.

**Result (2026-12-17, step 4 only):** the Qwen4-35B-A3B `IQ2_S` capped-MoE run is in [magnitude-qwen4-10gb-spike.md](magnitude-qwen4-10gb-spike.md). Verdict: inconclusive. Streamed mode, speed and prompt caching work. The model was unloaded under Magnitude's own memory rule several times, and the full Claude Code tool set was rejected.
**Round 2 (2026-12-17):** [magnitude-qwen4-round2-spike.md](magnitude-qwen4-round2-spike.md). Verdict: inconclusive. Pinned 0.3.37 with 6 trimmed tools: 6 of 6 small-task runs passed at 64K context. 96K and 128K context unloaded under Magnitude's own memory rule.
**Round 3 (2026-12-17):** [magnitude-qwen4-round3-spike.md](magnitude-qwen4-round3-spike.md). Verdict: invalidated for "stable at 96K with a 12 GiB cap". 4 of 6 loads unloaded under Magnitude's own memory rule; the loads that stayed up passed 11 of 11 worker runs and the 58K prefill, so a watchdog route is the open option.

### LookAtMyQuant: go to a narrow `/cad-spike`

**Spike:** "Serve one LookAtMyQuant model to Claude Code and test the worker contract." Use Qwen3.8-27B LookAtMyQuant 7.2 GB with `--global-kv k8v8` as the first candidate. Use Inkling-2-Mini LookAtMyQuant 5.4 GB with `--global-kv k2v1` as the second candidate. Do not use the old stacked 0.6 GB preset for this budget.

1. Start `lamq serve shinmegamiboson/Qwen3.8-27B-LookAtMyQuant-7.2GB --global-kv k8v8 --context 65536 --max-batch 1 --temp 0`. First confirm that this published `opgraph-packed-1` model loads through `lamq serve`; the runtime source supports the format and KV route, but the README has no Qwen3.8 server example. Record model ID, disk, load time, peak resident memory, and prefill/decode speed at a 40K prompt plus 8K output. Repeat at 65,536 tokens. Require the measured total to stay within 8-10 GiB. `opgraph-packed-1` is single-stream and its server prompt cache is `None` in this path; measure full-prompt prefill rather than claiming prefix reuse.
2. Start the second candidate with `lamq serve shinmegamiboson/Inkling-2-Mini-LookAtMyQuant-5.4GB --global-kv k2v1 --context 65536`. Test without the DSpark drafter first, then with the 179 MB drafter if memory allows. Measure the same two context cases and record speed, which is unpublished for this tier. Test its permission-card behavior and final reports carefully because the base card warns about agentic reliability.
3. Probe `/v1/models` and a direct Anthropic streaming request before invoking Claude Code. Check tool use, tool result replay, thinking, stop reason, and usage. Note whether Claude Code calls `count_tokens` and what happens when it is absent.
4. Run the same six-task bench and the worker-contract checks listed for Magnitude. Compare both candidates against the Sonnet baseline and against each other on hidden tests, turns, wall time, and memory. Include a long-context recall case and malformed tool calls, auto/none tool choice, subagents, and permission cards.
5. If Qwen3.8 fails only because 8-bit KV damages quality, keep Inkling 5.4 K2V1 as the fallback. Do not switch Qwen3.8 to FP16 KV under this budget: its estimated total is 10.01 GiB at 48K and 11.08 GiB at 64K. If it fails on transport, report that separately from model quality.
6. If it passes, compare it with Magnitude on the same model class where possible. If the served model cannot pass, do not add a Helm route.

**Result (2026-12-17):** [lookatmyquant-qwen38-spike.md](lookatmyquant-qwen38-spike.md). Qwen3.8-27B k8v8 at 64K: invalidated for the 8-10 GiB budget (10.15 GiB at 40K, 10.80 GiB at 61K, no prompt cache, about 100 s per small task, needs `--effort medium`), but 3 of 3 worker runs pass. Inkling 5.4 K2V1: inconclusive, a 14K prefill peaked at 17.1 GB and pushed swap to 6.4 GB.

### AirLLM: no-go for workers

Do not put AirLLM behind `DISPATCH_MODEL`. Reconsider only if it gains a maintained OpenAI/Anthropic server and a Mac backend beyond Llama/Mistral-style architectures. If the project wants an offline batch/evaluation backend later, that is a separate task with no Claude Code compatibility requirement.