<#
External watchdog (Task Scheduler, every 5 min + at logon). Resumes the orchestrator session when no interactive session is
alive to handle things itself: terminal closed, reboot, crash, or weekly limit that auto-continue will not wait out.
Resume only when ALL hold: no PAUSE file; the project's .agent/NEXT.md says status working|blocked-limit; the session's
transcript has been quiet >= StaleMin; no interactive CLI claude.exe is running; backoff passed; daily cap not reached; no resume in flight.
A resume that hits the limit again costs ~nothing: back off 30 min. A resume that changes neither git HEAD nor NEXT.md is a
"strike"; 2 strikes writes PAUSE (runaway-spend brake). Resume = `claude --resume <id> -p ...` with a hard timeout.
-DryRun logs the decision only. -StateDir/-Model/-Session* exist for tests.
#>
param(
  [string]$SourceRoot = $(if ($env:AGENT_SOURCE_ROOT) { $env:AGENT_SOURCE_ROOT } else { Join-Path $env:USERPROFILE 'source' }), [string]$StateDir = (Join-Path $SourceRoot '_claude\state'),
  [int]$StaleMin = 20, [int]$BackoffLimitMin = 30, [int]$BackoffOkMin = 10, [int]$TimeoutMin = 45, [int]$MaxPerDay = 3,
  [string]$Model = 'sonnet', [string]$ProjectsDir = (Join-Path $env:USERPROFILE '.claude\projects'), [switch]$DryRun,
  [switch]$IgnoreLiveCli,   # tests only: skip the "interactive session is alive" check
  [string]$ClaudePath = (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Anthropic.ClaudeCode_Microsoft.Winget.Source_8wekyb3d8bbwe\claude.exe')  # tests may point at a stub
)
$ErrorActionPreference = 'Stop'
$claude = $ClaudePath
$log = Join-Path $StateDir 'watchdog.log'
function Log($m) {
  if (-not (Test-Path $StateDir)) { if ($DryRun) { Write-Host "[DRYRUN] $m"; return }; New-Item -ItemType Directory -Force $StateDir | Out-Null }   # a dry run must not create the folder
  "$((Get-Date).ToString('s')) $m" | Add-Content $log
}
function Write-Json($path, $obj, [int]$depth = 2) { [IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth $depth), (New-Object Text.UTF8Encoding $false)) }   # BOM-less: node JSON.parse rejects a BOM
# node notify.js under a 60 s timeout (whole tree killed); returns $null on success, else the failure text (exit code + node's stderr).
function Invoke-NotifyJs([string]$payload) {
  $o = "$payload.out"; $e = "$payload.err"
  $p = Start-Process 'C:\Program Files\nodejs\node.exe' -ArgumentList "`"$(Join-Path $SourceRoot '_claude\discord\notify.js')`"", 'answer', "`"$payload`"" -WindowStyle Hidden -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
  $null = $p.Handle
  $why = if (-not $p.WaitForExit(60000)) { & taskkill.exe /PID $p.Id /T /F | Out-Null; 'timed out after 60 s, killed' } elseif ($p.ExitCode -ne 0) { "exit $($p.ExitCode): " + "$(Get-Content $e -Raw -ErrorAction SilentlyContinue)".Trim() } else { $null }
  Remove-Item $o, $e -ErrorAction SilentlyContinue
  $why
}
# Tells the owner in Discord (no @-mention, owner rule 2026-12-16) when the brake or the daily cap stops auto-resume; best effort, logged on failure.
function Notify([string]$text) {
  try {
    $cfgf = Join-Path $SourceRoot '_claude\discord\config.json'; if (-not (Test-Path $cfgf)) { Log "notify skipped: $cfgf is missing"; return $false }
    $cfg = Get-Content $cfgf -Raw -Encoding utf8 | ConvertFrom-Json
    $f = Join-Path $env:TEMP ("wd-{0}.json" -f [guid]::NewGuid().ToString('N'))
    Write-Json $f @{ cwd = 'watchdog'; last_assistant_message = $text; target = $cfg.channelId; mention = $false } 
    $why = Invoke-NotifyJs $f
    if ($why) { Log "notify failed ($why)"; return $false }
    return $true
  } catch { Log "notify error: $($_.Exception.Message)"; return $false }
}
function Hash($f) { if (Test-Path $f) { (Get-FileHash $f -Algorithm SHA256).Hash } else { '' } }
# git writes to stderr when the folder is not a repo; with $ErrorActionPreference='Stop' that would abort the script.
function Head($d) { try { $r = & cmd.exe /c "git -C `"$d`" rev-parse HEAD 2>nul"; if ($LASTEXITCODE -eq 0) { "$r" } else { '' } } catch { '' } }
$stateFile = Join-Path $StateDir 'watchdog-state.json'; $lock = Join-Path $StateDir 'watchdog.lock'; $haveLock = $false
try {
  if (Test-Path (Join-Path $StateDir 'PAUSE')) { exit 0 }   # user kill switch (also written by the strike brake)
  if ((Test-Path $lock) -and ((Get-Date) - (Get-Item $lock).LastWriteTime).TotalMinutes -lt ($TimeoutMin + 5)) { exit 0 }
  $lsFile = Join-Path $StateDir 'last-session.json'
  if (-not (Test-Path $lsFile)) { exit 0 }
  $ls = Get-Content $lsFile -Raw | ConvertFrom-Json
  if (-not $ls.session_id -or -not $ls.cwd) { exit 0 }

  # liveness = newest of: transcript mtime, last-session.json time
  $tr = Get-ChildItem $ProjectsDir -Recurse -Filter "$($ls.session_id).jsonl" -ErrorAction SilentlyContinue | Select-Object -First 1
  $last = [datetime]::Parse($ls.t).ToUniversalTime()
  if ($tr -and $tr.LastWriteTimeUtc -gt $last) { $last = $tr.LastWriteTimeUtc }
  $idle = ((Get-Date).ToUniversalTime() - $last).TotalMinutes
  if ($idle -lt $StaleMin) { exit 0 }

  # The session runs from the source root; the active project is any folder under it (or cwd itself) whose NEXT.md is working|blocked-limit.
  $dir = $null; $next = $null; $status = $null
  $cands = @($ls.cwd) + @(Get-ChildItem $SourceRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '^[_.]' } | ForEach-Object FullName)
  foreach ($c in $cands) {
    $n = Join-Path $c '.agent\NEXT.md'; if (-not (Test-Path $n)) { continue }
    $s = (Get-Content $n | Where-Object { $_ -match '^status:\s*(\S+)' } | ForEach-Object { $Matches[1] } | Select-Object -First 1)
    if ($s -in 'working', 'blocked-limit') { $dir = $c; $next = $n; $status = $s; break }
  }
  if (-not $next) { exit 0 }

  # an interactive CLI session (not -p, not the desktop app) handles its own limit wait; do not double-run
  $cli = Get-CimInstance Win32_Process -Filter "Name='claude.exe'" | Where-Object { $_.ExecutablePath -match 'Anthropic\.ClaudeCode' -and $_.CommandLine -notmatch '(^|\s)(-p|--print)(\s|$)' }
  if ($cli -and -not $IgnoreLiveCli) { exit 0 }

  $st = [pscustomobject]@{ nextTry = '2000-01-01T00:00:00Z'; day = ''; count = 0; strikes = 0 }
  if (Test-Path $stateFile) { try { $st = Get-Content $stateFile -Raw | ConvertFrom-Json; $null = [datetime]::Parse($st.nextTry) } catch { Log "watchdog-state.json unreadable ($($_.Exception.Message)), reset to the default state"; $st = [pscustomobject]@{ nextTry = '2000-01-01T00:00:00Z'; day = ''; count = 0; strikes = 0 } } }
  $today = (Get-Date).ToString('yyyy-MM-dd'); if ($st.day -ne $today) { $st.day = $today; $st.count = 0 }
  if ((Get-Date).ToUniversalTime() -lt [datetime]::Parse($st.nextTry).ToUniversalTime()) { exit 0 }
  if ($st.count -ge $MaxPerDay) {
    Log "daily cap $MaxPerDay reached, not resuming"
    $capMark = Join-Path $StateDir "cap-notified-$today"   # the tick runs every minute: tell the owner once a day
    # marked only after the post went out: a failed one is retried by the next tick
    if (-not (Test-Path $capMark)) { if ($DryRun) { Log '[DRYRUN] would notify that the daily cap is reached' } elseif (Notify "Auto-resume stopped: the daily cap of $MaxPerDay resumes is reached. It continues tomorrow, or resume the session yourself.") { Set-Content $capMark (Get-Date).ToString('o') } }
    exit 0
  }

  $head0 = Head $dir; $feat0 = Hash (Join-Path $dir '.agent\features.json')
  Log "RESUME session=$($ls.session_id) idle=$([int]$idle)m status=$status project=$dir dry=$DryRun"
  if ($DryRun) { exit 0 }   # dry run: the log line above is the only effect
  $st.count++

  Set-Content $lock (Get-Date).ToString('o'); $haveLock = $true
  $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss'); $out = Join-Path $StateDir "resume-$stamp.json"; $err = "$out.err"
  $pf = Join-Path $StateDir 'resume-prompt.txt'
  [IO.File]::WriteAllText($pf, "This session was interrupted (usage limit, crash, closed terminal, or reboot). Active project: $dir. Follow PROCESS.md 'get bearings' (read .agent/NEXT.md, progress.md, features.json, git log), then continue the work from NEXT.md. Re-dispatch any sub-agent tasks that did not finish. Every command needs a timeout.", (New-Object Text.UTF8Encoding $false))
  $wargs = @('--resume', $ls.session_id, '-p', '--model', $Model, '--output-format', 'json', '--dangerously-skip-permissions', '--max-turns', '60')
  if (Test-Path (Join-Path $SourceRoot '_claude\discord\config.json')) { $wargs += '--channels=plugin:discord@claude-plugins-official' }   # Discord is set up: stay reachable while resumed
  $p = Start-Process $claude -ArgumentList $wargs `
    -WorkingDirectory $ls.cwd -PassThru -WindowStyle Hidden -RedirectStandardInput $pf -RedirectStandardOutput $out -RedirectStandardError $err
  $null = $p.Handle
  $timedOut = -not $p.WaitForExit($TimeoutMin * 60000)
  if ($timedOut) { & taskkill.exe /PID $p.Id /T /F | Out-Null; Log 'resume timed out, killed' }
  $text = (Get-Content $out -Raw -ErrorAction SilentlyContinue) + (Get-Content $err -Raw -ErrorAction SilentlyContinue)
  $back = $BackoffOkMin
  if ($text -match 'hit your .*limit') { $back = $BackoffLimitMin; Log "limit still active, back off $back min" }
  elseif (-not $timedOut) { Log "resume finished exit=$($p.ExitCode)" }

  # no-progress brake: nothing changed in git or NEXT.md -> strike; two strikes -> PAUSE
  $progressed = ((Head $dir) -ne $head0) -or ((Hash (Join-Path $dir '.agent\features.json')) -ne $feat0)
  if ($progressed -or $text -match 'hit your .*limit') { $st.strikes = 0 } else { $st.strikes++; Log "no progress (strike $($st.strikes))" }
  if ($st.strikes -ge 2) { New-Item (Join-Path $StateDir 'PAUSE') -ItemType File -Force | Out-Null; Log 'two no-progress resumes: PAUSE written, auto-resume stopped'; Notify 'Auto-resume stopped: two resumes in a row made no progress (PAUSE written). Delete state\PAUSE to allow it again.' }
  $st.nextTry = (Get-Date).ToUniversalTime().AddMinutes($back).ToString('o')
  Write-Json "$stateFile.tmp" $st; Move-Item "$stateFile.tmp" $stateFile -Force   # atomic: a crash mid-write must not leave a half file
} catch { Log "ERROR $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber): $($_.InvocationInfo.Line.Trim()))" } finally { if ($haveLock) { Remove-Item $lock -Force -ErrorAction SilentlyContinue } }
