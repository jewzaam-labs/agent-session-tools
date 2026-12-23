# Hourly snapshot of model/token/USD usage (task UsageSnapshot): writes state\usage\yyyyMMdd-HH.txt (5 h window) so burn can be compared over time. Keeps 14 days.
$ErrorActionPreference = 'Continue'
$dir = Join-Path $PSScriptRoot '..\state\usage'; New-Item -ItemType Directory -Force $dir | Out-Null
$f = Join-Path $dir ((Get-Date -Format 'yyyyMMdd-HH') + '.txt')
$err = "$f.err"
$p = Start-Process 'C:\Program Files\nodejs\node.exe' -ArgumentList (Join-Path $PSScriptRoot 'usage-tally.js'),'5' -WindowStyle Hidden -PassThru -RedirectStandardOutput $f -RedirectStandardError $err
$null = $p.Handle
$timedOut = -not $p.WaitForExit(240000); if ($timedOut) { & taskkill.exe /PID $p.Id /T /F | Out-Null }
# an empty hour must not read as zero usage: a failed or killed run says so in the snapshot, with node's stderr
if ($timedOut -or $p.ExitCode -ne 0) {
  $why = if ($timedOut) { 'timed out after 240 s, killed' } else { "exit $($p.ExitCode)" }
  Add-Content $f ("USAGE SNAPSHOT FAILED ($why): " + (Get-Content $err -Raw -ErrorAction SilentlyContinue)) -Encoding utf8
} elseif ((Test-Path $err) -and (Get-Item $err).Length) {   # exit 0 with stderr = unreadable paths skipped: the snapshot under-counts, so mark it partial
  Add-Content $f ('USAGE SNAPSHOT PARTIAL: ' + (Get-Content $err -Raw)) -Encoding utf8
} elseif (Test-Path $err) { Remove-Item $err -ErrorAction SilentlyContinue }
Get-ChildItem $dir -Include *.txt,*.err -Recurse | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } | Remove-Item -ErrorAction SilentlyContinue
