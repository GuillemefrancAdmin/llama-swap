# End-to-end test of the local model stack: llama-swap (Docker + Windows/Strata),
# Qwen3.5, gemma-4-e4b, nomic-embed and LiteLLM. See TESTS-AGENT-INSTRUCTIONS.md.
#
#   .\test-stack.ps1            # everything (~5 min: loads each local model once)
#   .\test-stack.ps1 -Quick     # skip the two hidden local models (~1-2 min)
#   .\test-stack.ps1 -SkipStrataCycle   # don't stop/restart Strata (keeps it loaded)
#
# Exit code 0 = all checks passed, 1 = at least one failed.
param([switch]$Quick, [switch]$SkipStrataCycle)

$ErrorActionPreference = 'Stop'
$Swap    = 'http://127.0.0.1:9292'      # Docker llama-swap
$WinSwap = 'http://127.0.0.1:9393'      # Windows llama-swap (Strata)
$Lite    = 'http://127.0.0.1:4000'      # LiteLLM
$LocalModels = @('gemma-4-12b', 'qwen2.5-coder-14b')
$StrataModel = 'qwen3.8-flash-next-iq3_s'
# Full peer catalog exposed by the Docker router.
$PeerModels = @(
    'nomic/nomic-embed-text-v2-moe',
    'qwen35/qwen3.5-9b',
    'strata/qwen3.8-flash-next-coder-iq1_m',
    "strata/$StrataModel",
    'strata/deepseek-v4.1-flash-maya',
    'strata/gemma-4-26b-a4b'
)

$results = New-Object System.Collections.ArrayList
function Add-Result([string]$area, [string]$check, [bool]$ok, [string]$detail) {
    [void]$results.Add([pscustomobject]@{ Area = $area; Check = $check; Result = $(if ($ok) { 'PASS' } else { 'FAIL' }); Detail = $detail })
    $color = if ($ok) { 'Green' } else { 'Red' }
    Write-Host ("  [{0}] {1,-10} {2} - {3}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $area, $check, $detail) -ForegroundColor $color
}
function Get-Vram {   # MiB used on GPU 0 and GPU 1
    $v = nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits
    @([int]$v[0].Trim(), [int]$v[1].Trim())
}
function Invoke-Json([string]$method, [string]$url, $body, [int]$timeout = 900, [hashtable]$headers = @{}) {
    $p = @{ Method = $method; Uri = $url; TimeoutSec = $timeout; Headers = $headers; UseBasicParsing = $true }
    if ($null -ne $body) { $p.Body = ($body | ConvertTo-Json -Depth 6 -Compress); $p.ContentType = 'application/json' }
    Invoke-RestMethod @p
}
function Send-Chat([string]$base, [string]$model, [string]$text, [int]$maxTokens = 20, [hashtable]$headers = @{}, [hashtable]$extra = @{}) {
    $body = @{ model = $model; max_tokens = $maxTokens; messages = @(@{ role = 'user'; content = $text }) }
    foreach ($k in $extra.Keys) { $body[$k] = $extra[$k] }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Json POST "$base/v1/chat/completions" $body 1200 $headers
    $sw.Stop()
    [pscustomobject]@{ Text = "$($r.choices[0].message.content)".Trim(); Model = $r.model; Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1) }
}
function Test-Step([string]$area, [string]$check, [scriptblock]$block) {
    try { & $block } catch { Add-Result $area $check $false $_.Exception.Message }
}

# ---------------------------------------------------------------- preflight
Write-Host "`n== Preflight" -ForegroundColor Cyan
Test-Step 'preflight' 'containers' {
    $want = 'llama-swap', 'gemma-4-e4b', 'nomic-embed', 'qwen35-9b', 'litellm-proxy', 'litellm-postgres', 'mem0-qdrant'
    $ps = docker ps --format '{{.Names}}|{{.Status}}'
    $bad = @()
    foreach ($n in $want) {
        $line = $ps | Where-Object { $_ -like "$n|*" }
        if (-not $line -or $line -match 'unhealthy|starting') { $bad += "$n=$(if ($line) { $line.Split('|')[1] } else { 'missing' })" }
    }
    Add-Result 'preflight' 'containers up' ($bad.Count -eq 0) $(if ($bad) { $bad -join '; ' } else { ($want -join ', ') })
}
Test-Step 'preflight' 'port 4000' {
    $owners = Get-NetTCPConnection -LocalPort 4000 -State Listen -ErrorAction SilentlyContinue |
        ForEach-Object { (Get-Process -Id $_.OwningProcess).Name } | Sort-Object -Unique
    $stray = $owners | Where-Object { $_ -notin 'com.docker.backend', 'wslrelay' }
    Add-Result 'preflight' 'only Docker on :4000' (-not $stray) $(if ($stray) { "also listening: $($stray -join ', ') (a mock/other server shadows LiteLLM on 127.0.0.1)" } else { $owners -join ', ' })
}
Test-Step 'preflight' 'Windows llama-swap' {
    $task = Get-ScheduledTask -TaskName 'llama-swap (Strata)'
    $m = Invoke-Json GET "$WinSwap/v1/models" $null 10
    Add-Result 'preflight' 'Windows llama-swap up' ($task.State -eq 'Running' -and $m.data.id -contains $StrataModel) "task=$($task.State), models=$($m.data.id -join ',')"
}
Test-Step 'preflight' 'Strata autostart gone' {
    $t = Get-ScheduledTask -TaskName 'Strata autostart' -ErrorAction SilentlyContinue
    Add-Result 'preflight' 'no Strata autostart task' (-not $t) $(if ($t) { "task exists ($($t.State)): it would load a 2nd Strata on GPU 1" } else { 'llama-swap owns Strata' })
}

# ---------------------------------------------------------------- llama-swap
Write-Host "`n== llama-swap (Docker, :9292)" -ForegroundColor Cyan
Test-Step 'llama-swap' 'model list' {
    $ids = (Invoke-Json GET "$Swap/v1/models" $null 10).data.id | Sort-Object
    $expected = $PeerModels
    $ok = (($ids -join ',') -eq (($expected | Sort-Object) -join ','))
    Add-Result 'llama-swap' 'lists only the peers' $ok ($ids -join ', ')
}

Test-Step 'llama-swap' 'Qwen3.5 peer' {
    $r = Send-Chat $Swap 'qwen3.5-9b' 'Reply with only the word OK.' 10
    Add-Result 'llama-swap' 'Qwen3.5 peer' ($r.Text -match 'OK') ("'{0}' in {1}s" -f $r.Text, $r.Seconds)
}

if (-not $Quick) {
    Invoke-Json POST "$Swap/api/models/unload" $null 60 | Out-Null
    Start-Sleep 4
    $base = Get-Vram
    $prev = $null
    foreach ($m in $LocalModels) {
        Test-Step 'llama-swap' $m {
            $r = Send-Chat $Swap $m 'Reply with only the word OK.' 10 @{} @{ chat_template_kwargs = @{ enable_thinking = $false } }
            $v = Get-Vram
            $running = (Invoke-Json GET "$Swap/running" $null 10).running.model
            $gpu0 = $v[0] - $base[0]; $gpu1 = $v[1] - $base[1]
            $ok = ($r.Text -match 'OK') -and ($gpu0 -gt 1000) -and ([math]::Abs($gpu1) -lt 300) -and ($running -contains $m) -and (-not $prev -or $running -notcontains $prev)
            Add-Result 'llama-swap' "load $m" $ok ("'{0}' in {1}s, GPU0 +{2} MiB, GPU1 {3:+0;-0} MiB, running: {4}" -f $r.Text, $r.Seconds, $gpu0, $gpu1, ($running -join ','))
        }
        $prev = $m
    }
    Test-Step 'llama-swap' 'unload' {
        Invoke-Json POST "$Swap/api/models/unload" $null 60 | Out-Null
        Start-Sleep 4
        $v = Get-Vram
        $ok = ([math]::Abs($v[0] - $base[0]) -lt 300) -and -not (Invoke-Json GET "$Swap/running" $null 10).running
        Add-Result 'llama-swap' 'unload frees GPU 0' $ok "GPU0 $($v[0]) MiB (baseline $($base[0]))"
    }
}

Test-Step 'llama-swap' 'nomic peer' {
    $e = Invoke-Json POST "$Swap/v1/embeddings" @{ model = 'nomic/nomic-embed-text-v2-moe'; input = @('search_query: a', 'search_document: b') } 60
    Add-Result 'llama-swap' 'nomic peer embeddings' (($e.data.Count -eq 2) -and ($e.data[0].embedding.Count -eq 768)) "$($e.data.Count) vectors x $($e.data[0].embedding.Count) dims"
}

# ---------------------------------------------------------------- Strata
Write-Host "`n== Strata (Windows llama-swap :9393, GPU 1)" -ForegroundColor Cyan
if (-not $SkipStrataCycle) {
    Test-Step 'strata' 'stop' {
        Invoke-Json POST "$WinSwap/api/models/unload" $null 120 | Out-Null
        Start-Sleep 6
        $v = Get-Vram
        $procs = @(Get-Process strata* -ErrorAction SilentlyContinue).Count
        Add-Result 'strata' 'unload frees GPU 1' (($v[1] -lt 2000) -and ($procs -eq 0)) "GPU1 $($v[1]) MiB, strata processes: $procs"
    }
    Test-Step 'strata' 'cold start' {
        $r = Send-Chat $Swap $StrataModel 'Reply with only the word OK.' 20 @{} @{ reasoning_effort = 'none' }
        $v = Get-Vram
        Add-Result 'strata' 'cold start via 9292' (($r.Text -match 'OK') -and ($v[1] -gt 8000)) "'$($r.Text)' in $($r.Seconds)s, GPU1 $($v[1]) MiB"
    }
}
Test-Step 'strata' 'warm' {
    $r = Send-Chat $Swap "strata/$StrataModel" 'Reply with only the word OK.' 20 @{} @{ reasoning_effort = 'none' }
    Add-Result 'strata' 'warm request' (($r.Text -match 'OK') -and ($r.Seconds -lt 30)) "'$($r.Text)' in $($r.Seconds)s"
}

# ---------------------------------------------------------------- LiteLLM
Write-Host "`n== LiteLLM (:4000)" -ForegroundColor Cyan
$key = (docker inspect litellm-proxy --format '{{range .Config.Env}}{{println .}}{{end}}' |
        Where-Object { $_ -like 'LITELLM_MASTER_KEY=*' }) -replace '^LITELLM_MASTER_KEY=', ''
$auth = @{ Authorization = "Bearer $key" }

Test-Step 'litellm' 'health' {
    $h = Invoke-WebRequest -UseBasicParsing "$Lite/health/liveliness" -TimeoutSec 10
    Add-Result 'litellm' 'liveliness' ($h.StatusCode -eq 200) "HTTP $($h.StatusCode)"
}
$chatModels = [ordered]@{
    'chat-model' = 'gemma'; 'fast-local' = 'gemma'; 'gemma-audio' = 'gemma'; 'router-judge' = 'gemma'
    'complex-local' = 'strata'; 'reasoning-local' = 'strata'; 'claude-complex-local' = 'strata'; 'claude-reasoning-local' = 'strata'
}
foreach ($m in $chatModels.Keys) {
    Test-Step 'litellm' $m {
        $r = Send-Chat $Lite $m 'Reply with only the word OK.' 400 $auth
        Add-Result 'litellm' $m ($r.Text -match 'OK') ("'{0}' in {1}s ({2})" -f $r.Text, $r.Seconds, $chatModels[$m])
    }
}
Test-Step 'litellm' 'smart-router simple' {
    $r = Send-Chat $Lite 'smart-router' 'hi' 50 $auth
    Add-Result 'litellm' 'smart-router: simple -> Gemma' ($r.Model -like 'gemma*') "served by $($r.Model) in $($r.Seconds)s"
}
Test-Step 'litellm' 'smart-router hard' {
    $r = Send-Chat $Lite 'smart-router' 'Prove that there are infinitely many primes, step by step.' 600 $auth
    Add-Result 'litellm' 'smart-router: hard -> Qwen3.8' ($r.Model -like 'qwen3.8*') "served by $($r.Model) in $($r.Seconds)s"
}
Test-Step 'litellm' 'embed-model' {
    $e = Invoke-Json POST "$Lite/v1/embeddings" @{ model = 'embed-model'; input = @('search_query: test') } 60 $auth
    Add-Result 'litellm' 'embed-model (Mem0)' ($e.data[0].embedding.Count -eq 768) "$($e.data[0].embedding.Count) dims"
}
Test-Step 'litellm' 'from a container' {
    $code = docker exec llama-swap curl -s -m 10 -o /dev/null -w '%{http_code}' http://host.docker.internal:4000/health/liveliness
    Add-Result 'litellm' 'reachable from containers' ($code -eq '200') "host.docker.internal:4000 -> HTTP $code"
}

# ---------------------------------------------------------------- summary
$failed = @($results | Where-Object Result -eq 'FAIL')
$v = Get-Vram
Write-Host ("`n== {0} passed, {1} failed   (GPU0 {2} MiB, GPU1 {3} MiB)" -f ($results.Count - $failed.Count), $failed.Count, $v[0], $v[1]) -ForegroundColor $(if ($failed) { 'Red' } else { 'Green' })
if ($failed) { $failed | Format-Table Area, Check, Detail -AutoSize -Wrap; exit 1 }
exit 0
