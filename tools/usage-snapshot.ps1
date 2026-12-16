# Hourly snapshot of model/token/USD usage (task UsageSnapshot): writes state\usage\yyyyMMdd-HH.txt (5 h window) so burn can be compared over time. Keeps 14 days.
$ErrorActionPreference = 'Continue'
$dir = Join-Path $PSScriptRoot '..\state\usage'; New-Item -ItemType Directory -Force $dir | Out-Null
$f = Join-Path $dir ((Get-Date -Format 'yyyyMMdd-HH') + '.txt')
$p = Start-Process 'C:\Program Files\nodejs\node.exe' -ArgumentList (Join-Path $PSScriptRoot 'usage-tally.js'),'5' -WindowStyle Hidden -PassThru -RedirectStandardOutput $f
$null = $p.Handle
if (-not $p.WaitForExit(240000)) { $p.Kill() }
Get-ChildItem $dir -Filter *.txt | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } | Remove-Item -ErrorAction SilentlyContinue
