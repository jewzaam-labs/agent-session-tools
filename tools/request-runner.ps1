# Runs every minute (scheduled task RequestRunner, currently disabled). Orchestrator requests and reminders only; router restarts moved to RouterAutoRestart.
# Closed whitelist; request fields are data and never executed.
$ErrorActionPreference = 'Continue'
$srcRoot = if ($env:AGENT_SOURCE_ROOT) { $env:AGENT_SOURCE_ROOT } else { Join-Path $env:USERPROFILE 'source' }
$root = Join-Path $srcRoot '_claude\state\requests'
$discordDir = Join-Path $srcRoot '_claude\discord'
foreach ($d in 'new','doing','done','orchestrator') { New-Item -ItemType Directory -Force (Join-Path $root $d) | Out-Null }
$mutex = New-Object Threading.Mutex($false, 'Global\RequestRunner')
if (-not $mutex.WaitOne(0)) { exit 0 }
$logFile = Join-Path (Split-Path $root -Parent) 'request-runner.log'
function Log([string]$m) { try { Add-Content $logFile ("{0} {1}" -f (Get-Date -Format s), $m) -Encoding utf8 } catch { [Console]::Error.WriteLine("log write failed: $($_.Exception.Message): $m") } }   # the log itself is unwritable: stderr is all that is left
function Write-Json($path, $obj, [int]$depth = 2) { [IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth $depth), (New-Object Text.UTF8Encoding $false)) }   # BOM-less: node JSON.parse rejects a BOM
# node notify.js under a 60 s timeout (whole tree killed); returns $null on success, else the failure text (exit code + node's stderr).
function Invoke-NotifyJs([string]$payload) {
  $o = "$payload.out"; $e = "$payload.err"
  $p = Start-Process 'C:\Program Files\nodejs\node.exe' -ArgumentList "`"$(Join-Path $discordDir 'notify.js')`"", 'answer', "`"$payload`"" -WindowStyle Hidden -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
  $null = $p.Handle
  $why = if (-not $p.WaitForExit(60000)) { & taskkill.exe /PID $p.Id /T /F | Out-Null; 'timed out after 60 s, killed' } elseif ($p.ExitCode -ne 0) { "exit $($p.ExitCode): " + "$(Get-Content $e -Raw -ErrorAction SilentlyContinue)".Trim() } else { $null }
  Remove-Item $o, $e -ErrorAction SilentlyContinue
  $why
}
function Notify([string]$text, [switch]$Quiet) {
  try {
  $cfg = Get-Content (Join-Path $discordDir 'config.json') -Raw -Encoding utf8 | ConvertFrom-Json
  $f = Join-Path $env:TEMP ("req-{0}.json" -f [guid]::NewGuid().ToString('N'))
  # owner rule 2026-12-16: nothing @-mentions the owner (unread badge)
  Write-Json $f @{ cwd = 'requests'; last_assistant_message = $text; target = $cfg.channelId; mention = $false }
  $why = Invoke-NotifyJs $f
  if ($why) { Log "notify failed ($why): $($text.Substring(0, [Math]::Min(80, $text.Length)))" }
  } catch { Log "notify error: $($_.Exception.Message)" }
}
function Finish($file, $req, [string]$status, [string]$result) {
  $req | Add-Member -NotePropertyName status -NotePropertyValue $status -Force
  $req | Add-Member -NotePropertyName result -NotePropertyValue $result -Force
  $req | Add-Member -NotePropertyName finished -NotePropertyValue (Get-Date -Format o) -Force
  Write-Json (Join-Path $root "done\$($file.Name)") $req 4
  Remove-Item $file.FullName -ErrorAction SilentlyContinue
}
# due reminders (filed by remind.ps1): post to the thread if known, else the lobby
$remDir = Join-Path $srcRoot '_claude\state\reminders'
if (Test-Path $remDir) { foreach ($rf in Get-ChildItem $remDir -Filter *.json) {
  $rm = $null; $due = $null
  try { $rm = Get-Content $rf.FullName -Raw -Encoding utf8 | ConvertFrom-Json; $due = [datetime]$rm.due; if ("$($rm.id)" -notmatch '^[0-9a-f]{8}$' -or -not $rm.note) { throw 'no valid id (8 hex digits) or note' } }   # the id becomes part of a temp file name
  catch {   # a permanently bad file would be retried (and logged) every minute: park it, delivery failures below are the only retried case
    $bad = Join-Path $remDir 'bad'; New-Item -ItemType Directory -Force $bad | Out-Null
    try { Move-Item $rf.FullName (Join-Path $bad $rf.Name) -Force -ErrorAction Stop; Log "reminder $($rf.Name) is unreadable ($($_.Exception.Message)), moved to $bad" } catch { Log "reminder $($rf.Name) is unreadable and could not be moved: $($_.Exception.Message)" }
    continue
  }
  if ($due -gt (Get-Date)) { continue }
  try {
  $cfg = Get-Content (Join-Path $discordDir 'config.json') -Raw -Encoding utf8 | ConvertFrom-Json
  $tgt = if ($rm.thread -match '^\d{17,20}$') { $rm.thread } else { $cfg.channelId }
  $f = Join-Path $env:TEMP ("rem-{0}.json" -f $rm.id)
  Write-Json $f @{ cwd = 'reminder'; last_assistant_message = "Reminder: $($rm.note)"; target = $tgt }
  $why = Invoke-NotifyJs $f
  # a reminder is removed only after a post succeeded (notify.js exits non-zero otherwise); a failed one stays and is tried again next minute
  if (-not $why) { Remove-Item $rf.FullName; Log "reminder $($rm.id) posted" } else { Log "reminder $($rm.id) NOT posted ($why), kept for retry" }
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
