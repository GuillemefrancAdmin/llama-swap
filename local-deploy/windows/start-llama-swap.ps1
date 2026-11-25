# Starts the native Windows llama-swap (Strata on demand) without a window.
# Run by the Task Scheduler task "llama-swap (Strata)" at logon.
# Log: llama-swap.log next to this script.
$ErrorActionPreference = 'Continue'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $dir
# cmd.exe redirection keeps the log as plain UTF-8 (PowerShell 5.1 would write UTF-16).
cmd.exe /c "`"$dir\llama-swap.exe`" -config `"$dir\config.yaml`" -listen 127.0.0.1:9393 -watch-config >> `"$dir\llama-swap.log`" 2>&1"
