# Local deployment (this machine only)

Everything needed to run this machine's model stack. This folder is committed
only to the private repo (GuillemefrancAdmin/llama-swap, branch local/stack-tests):
it holds this machine's paths and settings. Never include it in a change sent to
upstream.

| Part | Files | Runs as |
|---|---|---|
| Docker stack (GPU 0): `llama-swap` :9292, `gemma-4-e4b` :8091, `nomic-embed` :8092 | `docker-compose.yml`, `.env`, `config.yaml` | Compose project `llama-swap` in Docker Desktop |
| Windows llama-swap that starts/stops Strata, or DeepSeek-V4.1-Flash / GLM-5.3-Flash via Project Maya (`project-maya\maya-ds4-1gpu.json`, `maya-glm-1gpu.json`), one at a time (GPU 1) | `windows\llama-swap.exe` (v275), `windows\config.yaml`, `windows\start-llama-swap.ps1` | Task Scheduler task "llama-swap (Strata)", 127.0.0.1:9393 |

## Redeploy

```powershell
cd D:\Github\inferenceEngine\llama-swap\local-deploy

# Docker stack: pull newer images and (re)create the three containers
docker compose pull
docker compose up -d

# Windows llama-swap (Strata): restart it after editing windows\config.yaml only
# if the change isn't picked up (it watches the file)
Stop-ScheduledTask 'llama-swap (Strata)'; Start-ScheduledTask 'llama-swap (Strata)'
```

`config.yaml` (both of them) reloads on save; no restart needed.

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
