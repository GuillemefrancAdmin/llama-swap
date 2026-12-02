# Local deployment (this machine only)

Everything needed to run this machine's model stack. This folder is committed
only to the private repo (GuillemefrancAdmin/llama-swap, branch local/stack-tests):
it holds this machine's paths and settings. Never include it in a change sent to
upstream.

| Part | Files | Runs as |
|---|---|---|
| Docker stack (GPU 0: `llama-swap`, `gemma-4-e4b`, `qwen35-9b`; CPU: `nomic-embed` :8092) | `docker-compose.yml`, `.env`, `config.yaml` | Compose project `llama-swap` in Docker Desktop |
| Windows llama-swap routes Strata, DeepSeek-V4.1-Flash via Project Maya, and Gemma 4 26B; one GPU 1 model at a time | `windows\llama-swap.exe` (v275), `windows\config.yaml`, `windows\start-llama-swap.ps1` | Task Scheduler task "llama-swap (Strata)", 127.0.0.1:9393 |

Qwen3.5-9B runs in its own always-on Docker service (`qwen35-9b`) and is
registered as a peer in the Docker llama-swap router. It uses a 16K context
and Q4 KV cache to reduce GPU memory use.
Nomic embeddings now run CPU-only to leave more VRAM available for chat models;
embedding requests may take longer.

## Redeploy

```powershell
cd D:\Github\inferenceEngine\llama-swap\local-deploy

# Docker stack: pull newer images and (re)create the four containers
docker compose pull
docker compose up -d

# Windows llama-swap (Strata): restart it after editing windows\config.yaml only
# if the change isn't picked up (it watches the file)
Stop-ScheduledTask 'llama-swap (Strata)'; Start-ScheduledTask 'llama-swap (Strata)'
```

Both config files watch for ordinary model and routing changes and reload on
save. Compose service changes apply with `docker compose up -d`.

Strata models are available through the Docker router at `http://127.0.0.1:9292/v1` as
`strata/qwen3.8-flash-next-iq3_s` and `strata/qwen3.8-flash-next-coder-iq1_m`.
The Windows router loads one GPU 1 model at a time. Stop any independently started
Strata server before using these models through llama-swap.

If `docker compose up -d` fails with "network inference-net not found", the
external network is gone (it happened once on this machine, cause unknown —
external networks are not created by `up` and not removed by `down`). Recreate
it: `docker network create inference-net`.

## From scratch (new machine or deleted containers/task)

1. `copy .env.example .env` and set the model folders.
2. `docker compose up -d`
3. Register the Windows task (PowerShell):

   ```powershell
   $script = "$PWD\windows\start-llama-swap.ps1"
   $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`""
   $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
   $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
   Register-ScheduledTask -TaskName 'llama-swap (Strata)' -Action $action -Trigger $trigger -Settings $settings
   Start-ScheduledTask 'llama-swap (Strata)'
   ```

   Do not also start Strata from the Strata app or its autostart task: two
   copies don't fit on GPU 1.
4. Test: `..\test-stack.ps1` (see `..\TESTS-AGENT-INSTRUCTIONS.md`).

## Not in this folder

- Model files: LM Studio folders (`C:\AImodel\LmStudio\Models`, `C:\Users\guill\.lmstudio\...`) and Strata's (`D:\AIData\Models\Strata`).
- Strata itself (`D:\Github\inferenceEngine\Strata`) and its preset `C:\Users\guill\AppData\Local\Strata\launch\l1x5060ti.json`.
- LiteLLM + Postgres + Qdrant: `D:\Github\memory\mem0\litellm`.
- `windows\_release-v275\`: the release zip and its docs, kept for reference (the
  leading `_` keeps Go tooling from building the copy of the `changelog` package inside).
