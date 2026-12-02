# Testing the local model stack

How to check that llama-swap, Strata, the always-on containers and LiteLLM
all load, stop and answer correctly. Run it after any change to a config
file, a container, a driver update, or when something seems off.

## Run it

From this repo folder (`D:\Github\inferenceEngine\llama-swap`), in PowerShell:

```powershell
.\test-stack.ps1                    # full test, about 5 minutes
.\test-stack.ps1 -Quick             # skip the 2 hidden local models, about 1-2 minutes
.\test-stack.ps1 -SkipStrataCycle   # don't stop and restart Strata
```

If scripts are blocked: `powershell -ExecutionPolicy Bypass -File .\test-stack.ps1`.

Each check prints `PASS` or `FAIL` with its measurement. The run ends with a
count and the GPU memory, and exits with code 0 only when every check passed.

**Side effects:** the full test unloads local llama-swap models and stops
Strata once, so a request in flight on Strata at that moment fails. It leaves
Strata loaded at the end. Qwen3.5 stays loaded in its dedicated peer container.

## What it checks

### Preflight

| Check | Passes when | If it fails |
|---|---|---|
| containers up | `llama-swap`, `gemma-4-e4b`, `nomic-embed`, `qwen35-9b`, `litellm-proxy`, `litellm-postgres`, `mem0-qdrant` run and none is unhealthy | `docker compose up -d` in `D:\Github\inferenceEngine\llama-swap\local-deploy` (first four) or in `D:\Github\memory\mem0\litellm` (last three) |
| only Docker on :4000 | nothing but Docker (`com.docker.backend`, `wslrelay`) listens on port 4000 | another program (for example a test mock) took `127.0.0.1:4000`: clients using `127.0.0.1` or `host.docker.internal` reach it instead of LiteLLM. Stop it |
| Windows llama-swap up | Task Scheduler task "llama-swap (Strata)" runs and `:9393` lists the Strata model | `Start-ScheduledTask 'llama-swap (Strata)'`, then read `D:\Github\inferenceEngine\llama-swap\local-deploy\windows\llama-swap.log` |
| no Strata autostart task | the old "Strata autostart" task does not exist | it would load a second Strata on GPU 1: delete it |

### llama-swap (Docker, port 9292)

| Check | Passes when |
|---|---|
| lists only the peers | `/v1/models` shows six peer routes: `nomic/nomic-embed-text-v2-moe`, `qwen35/qwen3.5-9b`, `strata/qwen3.8-flash-next-coder-iq1_m`, `strata/qwen3.8-flash-next-iq3_s`, `strata/deepseek-v4.1-flash-maya`, and `strata/gemma-4-26b-a4b` |
| Qwen3.5 peer | `qwen3.5-9b` answers "OK" through its dedicated, always-on `qwen35-9b` container |
| load `gemma-4-12b`, `qwen2.5-coder-14b` | each answers "OK", adds over 1 GB on **GPU 0**, leaves GPU 1 unchanged, and replaces the previous local model |
| unload frees GPU 0 | after `POST /api/models/unload`, GPU 0 returns to its starting value (within 300 MiB); the baseline includes resident Qwen3.5 and Gemma E4B |
| nomic peer embeddings | llama-swap forwards to the CPU-only `nomic-embed` container and gets 768-dim vectors |

### Strata (Windows llama-swap, port 9393, GPU 1)

| Check | Passes when |
|---|---|
| unload frees GPU 1 | after unloading, GPU 1 is under 2 GB and no `strata*` process remains |
| cold start via 9292 | a request to the Docker llama-swap starts Strata through the Windows one (about 40 s) and fills GPU 1 |
| warm request | a second request answers in under 30 s (normally under 1 s) |

### LiteLLM (port 4000)

| Check | Passes when |
|---|---|
| liveliness | `/health/liveliness` returns 200 |
| `chat-model`, `fast-local`, `gemma-audio`, `router-judge` | each answers "OK" (Gemma 4 E4B, `gemma-4-e4b` container) |
| `complex-local`, `reasoning-local`, `claude-complex-local`, `claude-reasoning-local` | each answers "OK" (Qwen3.8-Flash-Next on Strata, through llama-swap) |
| smart-router: simple -> Gemma | "hi" is answered by `gemma-4-e4b-it-audio` |
| smart-router: hard -> Qwen3.8 | a proof request is answered by `qwen3.8-flash-next-iq3_s` |
| embed-model (Mem0) | 768-dim vectors from the CPU-only `nomic-embed` container |
| reachable from containers | `host.docker.internal:4000` from inside a container returns 200 |

## Last result

2026-11-25, all 26 checks passed. Those results predate the Qwen3.5 peer
migration, the six-model peer catalog, GLM removal, and the move of Nomic to
CPU; re-record the counts and measurements with the next full run.


| Measurement | Value |
|---|---|
| Historical local model loads (`qwen3.5-9b` / `gemma-4-12b` / `qwen2.5-coder-14b`) | 40 s / 50 s / 65 s; Qwen3.5 is now a dedicated peer, so these numbers no longer describe its startup |
| Strata cold start / warm request | 42 s / 0.2 s |
| LiteLLM Gemma models | 0.1-0.3 s |
| LiteLLM Strata models (warm) | 0.2-1.5 s |
| smart-router hard prompt | 17 s on Qwen3.8 |
| GPU memory at rest (Strata loaded) | GPU 0 6.1 GB, GPU 1 12.2 GB |

## Not covered by the script

- **Idle unload (`ttl`).** Local models unload after 10 minutes idle. Strata has
  `ttl: 0`: it stays loaded until a request for one of the Maya models swaps it
  out; the Maya models unload after 30 minutes idle. Check by hand:
  `curl http://127.0.0.1:9292/running` and
  `curl http://127.0.0.1:9393/running` after that time should list nothing.
- **Mem0 memory end to end** (store a fact with a memory-enabled key, recall
  it). That test lives with LiteLLM: `D:\Github\memory\mem0\litellm\test_stack.py`.
- **Embedding compatibility with Mem0's stored vectors.** Only matters if the
  nomic model file or its settings change; compare against the old server and
  expect cosine similarity of 0.999 or more, or re-embed the Qdrant collection.

## Where things are

| What | Where |
|---|---|
| This test and its script | `TESTS-AGENT-INSTRUCTIONS.md`, `test-stack.ps1` (llama-swap repo root) |
| Docker stack (llama-swap, gemma-4-e4b, Qwen3.5, CPU Nomic) | `D:\Github\inferenceEngine\llama-swap\local-deploy\`: `docker-compose.yml`, `.env`, `config.yaml` |
| Windows llama-swap routing Strata, DeepSeek, and Gemma 4 26B | `D:\Github\inferenceEngine\llama-swap\local-deploy\windows\`: `config.yaml`, log `llama-swap.log`, task "llama-swap (Strata)" |
| Strata engine settings | `C:\Users\guill\AppData\Local\Strata\launch\l1x5060ti.json` |
| LiteLLM | `D:\Github\memory\mem0\litellm\config.yaml` (restart `litellm-proxy` after editing) |
