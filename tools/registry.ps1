# Work registry: which session works on which area. Lives in state\ (git-ignored, never pushed).
# Usage: registry.ps1 list | claim <area> [note] | release <area> | prune
param([Parameter(Mandatory)][ValidateSet('list','claim','release','prune')][string]$Cmd, [string]$Area, [string]$Note = '')
$f = Join-Path $PSScriptRoot '..\state\registry.json'
$reg = @{}
# an unreadable registry is an error, never an empty one: the write at the end would erase every claim
if (Test-Path $f) { try { (Get-Content $f -Raw -Encoding utf8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $reg[$_.Name] = $_.Value } } catch { Write-Error "registry.json unreadable, left as it is: $($_.Exception.Message)"; exit 3 } }
$me = if ($env:CLAUDE_SESSION_ID) { $env:CLAUDE_SESSION_ID } else {   # owner = nearest claude.exe ancestor (stable across calls), else this process
  $p = $PID; $id = "pid$PID"; for ($i = 0; $i -lt 12 -and $p; $i++) { $w = Get-CimInstance Win32_Process -Filter "ProcessId=$p" -ErrorAction SilentlyContinue; if (-not $w) { break }; if ($w.Name -eq 'claude.exe') { $id = "claude$p"; break }; $p = $w.ParentProcessId }; $id }
$stale = (Get-Date).AddHours(-6)
foreach ($k in @($reg.Keys)) { if ([datetime]$reg[$k].t -lt $stale) { $reg.Remove($k) } }   # claims expire after 6 h without renewal
switch ($Cmd) {
  'claim'   { if ($reg[$Area] -and $reg[$Area].owner -ne $me) { "HELD by $($reg[$Area].owner): $($reg[$Area].note) (since $($reg[$Area].t))"; exit 2 }
              $reg[$Area] = @{ owner = $me; note = $Note; t = (Get-Date -Format o) }; "claimed $Area" }
  'release' { $reg.Remove($Area); "released $Area" }
  'list'    { if (-not $reg.Count) { 'no claims' } else { $reg.GetEnumerator() | ForEach-Object { "$($_.Key): $($_.Value.owner) | $($_.Value.note) | $($_.Value.t)" } } }
}
[IO.File]::WriteAllText($f, ($reg | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding $false))   # BOM-less: other tools parse it
