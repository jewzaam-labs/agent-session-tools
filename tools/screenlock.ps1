# Desktop lock for UI automation: one session drives the screen at a time. State in state\screenlock.json (git-ignored).
# Usage: screenlock.ps1 acquire [note] [-TtlMinutes 20] | renew | release | status ; acquire exits 2 when held by someone else.
param([Parameter(Mandatory)][ValidateSet('acquire','renew','release','status')][string]$Cmd, [string]$Note = '', [int]$TtlMinutes = 20)
$f = Join-Path $PSScriptRoot '..\state\screenlock.json'
$me = if ($env:CLAUDE_SESSION_ID) { $env:CLAUDE_SESSION_ID } else {   # owner = nearest claude.exe ancestor (stable across calls), else this process
  $p = $PID; $id = "pid$PID"; for ($i = 0; $i -lt 12 -and $p; $i++) { $w = Get-CimInstance Win32_Process -Filter "ProcessId=$p" -ErrorAction SilentlyContinue; if (-not $w) { break }; if ($w.Name -eq 'claude.exe') { $id = "claude$p"; break }; $p = $w.ParentProcessId }; $id }
# an unreadable lock file is not a free desktop: say so and stop
function Read-Lock { if (Test-Path $f) { try { Get-Content $f -Raw -Encoding utf8 | ConvertFrom-Json } catch { Write-Error "screenlock.json unreadable, left as it is: $($_.Exception.Message)"; exit 3 } } }
$cur = Read-Lock
if ($cur -and [datetime]$cur.expires -lt (Get-Date)) { Remove-Item $f -ErrorAction SilentlyContinue; $cur = $null }   # expired lease
switch ($Cmd) {
  'status'  { if ($cur) { "held by $($cur.owner): $($cur.note), until $($cur.expires)" } else { 'free' } }
  'release' { if ($cur -and $cur.owner -eq $me) { Remove-Item $f; 'released' } elseif ($cur) { "not yours: held by $($cur.owner)"; exit 2 } else { 'free' } }
  'renew'   { if ($cur -and $cur.owner -eq $me) { $cur.expires = (Get-Date).AddMinutes($TtlMinutes).ToString('o'); [IO.File]::WriteAllText($f, ($cur | ConvertTo-Json), (New-Object Text.UTF8Encoding $false)); 'renewed' } else { 'not held by you'; exit 2 } }
  'acquire' {
    if ($cur -and $cur.owner -ne $me) { "HELD by $($cur.owner): $($cur.note), until $($cur.expires)"; exit 2 }
    $body = @{ owner = $me; note = $Note; expires = (Get-Date).AddMinutes($TtlMinutes).ToString('o') } | ConvertTo-Json
    try { $fs = [IO.File]::Open($f, $(if ($cur) { 'Open' } else { 'CreateNew' }), 'Write', 'None'); $b = [Text.Encoding]::UTF8.GetBytes($body); $fs.SetLength(0); $fs.Write($b, 0, $b.Length); $fs.Close(); 'acquired' }
    catch { 'HELD (lost race)'; exit 2 }
  }
}
