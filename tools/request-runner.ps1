# Runs every minute (scheduled task RequestRunner, currently disabled). Orchestrator requests and reminders only; router restarts moved to RouterAutoRestart.
# Closed whitelist; request fields are data and never executed.
$ErrorActionPreference = 'Continue'
$root = 'C:\Users\thele\source\_claude\state\requests'
foreach ($d in 'new','doing','done','orchestrator') { New-Item -ItemType Directory -Force (Join-Path $root $d) | Out-Null }
$mutex = New-Object Threading.Mutex($false, 'Global\RequestRunner')
if (-not $mutex.WaitOne(0)) { exit 0 }
$logFile = Join-Path (Split-Path $root -Parent) 'request-runner.log'
function Log([string]$m) { try { Add-Content $logFile ("{0} {1}" -f (Get-Date -Format s), $m) -Encoding utf8 } catch { [Console]::Error.WriteLine("log write failed: $($_.Exception.Message): $m") } }   # the log itself is unwritable: stderr is all that is left
function Notify([string]$text, [switch]$Quiet) {
  try {
  $cfg = Get-Content 'C:\Users\thele\source\_claude\discord\config.json' -Raw -Encoding utf8 | ConvertFrom-Json
  $f = Join-Path $env:TEMP ("req-{0}.json" -f [guid]::NewGuid().ToString('N'))
  # owner rule 2026-12-16: nothing @-mentions the owner (unread badge)
  @{ cwd = 'requests'; last_assistant_message = $text; target = $cfg.channelId; mention = $false } | ConvertTo-Json | Set-Content $f -Encoding utf8
  & 'C:\Program Files\nodejs\node.exe' 'C:\Users\thele\source\_claude\discord\notify.js' answer $f | Out-Null
  if ($LASTEXITCODE -ne 0) { Log "notify failed (exit $LASTEXITCODE): $($text.Substring(0, [Math]::Min(80, $text.Length)))" }
  } catch { Log "notify error: $($_.Exception.Message)" }
}
function Finish($file, $req, [string]$status, [string]$result) {
  $req | Add-Member -NotePropertyName status -NotePropertyValue $status -Force
  $req | Add-Member -NotePropertyName result -NotePropertyValue $result -Force
  $req | Add-Member -NotePropertyName finished -NotePropertyValue (Get-Date -Format o) -Force
  $req | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $root "done\$($file.Name)") -Encoding utf8
  Remove-Item $file.FullName -ErrorAction SilentlyContinue
}
# due reminders (filed by remind.ps1): post to the thread if known, else the lobby
$remDir = 'C:\Users\thele\source\_claude\state\reminders'
if (Test-Path $remDir) { foreach ($rf in Get-ChildItem $remDir -Filter *.json) {
  $rm = $null; $due = $null
  try { $rm = Get-Content $rf.FullName -Raw -Encoding utf8 | ConvertFrom-Json; $due = [datetime]$rm.due; if (-not $rm.id -or -not $rm.note) { throw 'no id or note' } }
  catch {   # a permanently bad file would be retried (and logged) every minute: park it, delivery failures below are the only retried case
    $bad = Join-Path $remDir 'bad'; New-Item -ItemType Directory -Force $bad | Out-Null
    try { Move-Item $rf.FullName (Join-Path $bad $rf.Name) -Force -ErrorAction Stop; Log "reminder $($rf.Name) is unreadable ($($_.Exception.Message)), moved to $bad" } catch { Log "reminder $($rf.Name) is unreadable and could not be moved: $($_.Exception.Message)" }
    continue
  }
  if ($due -gt (Get-Date)) { continue }
  try {
  $cfg = Get-Content 'C:\Users\thele\source\_claude\discord\config.json' -Raw -Encoding utf8 | ConvertFrom-Json
  $tgt = if ($rm.thread -match '^\d{17,20}$') { $rm.thread } else { $cfg.channelId }
  $f = Join-Path $env:TEMP ("rem-{0}.json" -f $rm.id)
  @{ cwd = 'reminder'; last_assistant_message = "Reminder: $($rm.note)"; target = $tgt } | ConvertTo-Json | Set-Content $f -Encoding utf8
  & 'C:\Program Files\nodejs\node.exe' 'C:\Users\thele\source\_claude\discord\notify.js' answer $f | Out-Null
  # a reminder is removed only after a post succeeded (notify.js exits non-zero otherwise); a failed one stays and is tried again next minute
  if ($LASTEXITCODE -eq 0) { Remove-Item $rf.FullName; Log "reminder $($rm.id) posted" } else { Log "reminder $($rm.id) NOT posted (notify exit $LASTEXITCODE), kept for retry" }
  } catch { Log "reminder $($rf.Name) failed: $($_.Exception.Message), left in place" } } }
Get-ChildItem (Join-Path $root 'done') -Filter *.json | Where-Object LastWriteTime -lt (Get-Date).AddDays(-14) | Remove-Item -ErrorAction SilentlyContinue
$files = @(Get-ChildItem (Join-Path $root 'new') -Filter *.json | Sort-Object Name)
$restarts = @()
foreach ($f in $files) {
  $req = $null
  try { $req = Get-Content $f.FullName -Raw -Encoding utf8 | ConvertFrom-Json } catch { Log "request $($f.Name) is not valid JSON: $($_.Exception.Message)" }
  if (-not $req -or $req.v -ne 1 -or $req.type -cne 'orchestrator') {
    Finish $f ([pscustomobject]@{ file = $f.Name }) 'refused' 'malformed or unknown type (router restarts are not requests: commit to discord-router main)'; continue }
  if ($req.type -ceq 'orchestrator') {
    Move-Item $f.FullName (Join-Path $root "orchestrator\$($f.Name)"); Notify -Quiet "Request $($req.id) waits for the orchestrator: $($req.reason)"; continue }
}
