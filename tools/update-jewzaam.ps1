# Keeps the owner's (jewzaam) skills and the jewzaam-reviews plugin current. Scheduled daily (task JewzaamUpdate). Log: state\jewzaam-update.log
# Skills: claude-skill-<name> repos are cloned/pulled into state\jewzaam-skills and copied to ~\.claude\skills\<name> (excluding .git).
$ErrorActionPreference = 'Continue'
$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $root 'state\jewzaam-skills'; New-Item -ItemType Directory -Force $src | Out-Null
$log = Join-Path $root 'state\jewzaam-update.log'
$claude = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Anthropic.ClaudeCode_Microsoft.Winget.Source_8wekyb3d8bbwe\claude.exe'
$skills = 'fix','why','dump','cited-research'
# Runs a child with a hard timeout (whole tree killed); returns Code (124 = timed out) and the combined output.
function Invoke-Timed([string]$exe, [string[]]$a, [int]$sec) {
  $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
  $p = Start-Process $exe -ArgumentList ($a | ForEach-Object { "`"$_`"" }) -WindowStyle Hidden -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
  $null = $p.Handle
  $code = if ($p.WaitForExit($sec * 1000)) { $p.ExitCode } else { & taskkill.exe /PID $p.Id /T /F | Out-Null; 124 }
  $text = "$(Get-Content $o -Raw -ErrorAction SilentlyContinue)$(Get-Content $e -Raw -ErrorAction SilentlyContinue)".Trim()
  if ($code -eq 124) { $text = "timed out after $sec s, killed. $text" }
  Remove-Item $o, $e -ErrorAction SilentlyContinue
  [pscustomobject]@{ Code = $code; Text = $text }
}function Log($m) { "{0} {1}" -f (Get-Date -Format s), $m | Add-Content $log -Encoding utf8 }
foreach ($s in $skills) {
  $d = Join-Path $src "claude-skill-$s"
  $g = if (Test-Path $d) { Invoke-Timed 'git' @('-C', $d, 'pull', '--ff-only', '--quiet') 120 } else { Invoke-Timed 'git' @('clone', '--quiet', "git@github.com:jewzaam/claude-skill-$s.git", $d) 120 }
  if ($g.Code -ne 0) { Log "git failed for $s (exit $($g.Code)), skill may be out of date: $($g.Text)" }
  # Source check (supply chain): the checkout must come from exactly the owner's repo over SSH. Anything else (a changed remote) is not installed.
  $want = "git@github.com:jewzaam/claude-skill-$s.git"; $have = (git -C $d remote get-url origin 2>$null)
  if ($have -ne $want) { Log "REFUSED ${s}: origin is '$have', expected '$want'; not installed"; continue }
  if (-not (Test-Path (Join-Path $d 'SKILL.md'))) { Log "skip $s (no SKILL.md)"; continue }
  $dst = Join-Path (Join-Path $env:USERPROFILE '.claude\skills') $s
  $new = (git -C $d rev-parse HEAD 2>&1 | Out-String).Trim()
  if ($LASTEXITCODE -ne 0 -or $new -notmatch '^[0-9a-f]{40}$') { Log "cannot read the HEAD of ${s} (exit $LASTEXITCODE): $new"; continue }
  $mark = Join-Path $dst '.src-sha'
  if ((Test-Path $mark) -and ((Get-Content $mark -Raw).Trim() -eq $new)) { continue }
  New-Item -ItemType Directory -Force $dst | Out-Null
  robocopy $d $dst /E /XD .git /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { Log "FAILED to copy skill ${s} (robocopy exit $LASTEXITCODE), not marked installed, retried next run"; continue }   # robocopy: 0-7 = copied or nothing to do, 8+ = failures
  Set-Content $mark $new; $subj = (git -C $d log -1 --format=%s).Trim(); Log "updated skill ${s} -> $($new.Substring(0,7)): $subj"   # the log names what was installed
}
$env:ORCH_WORKER = '1'
$o = Invoke-Timed $claude @('plugin', 'marketplace', 'update', 'jewzaam-reviews-marketplace') 180; Log ("marketplace$(if ($o.Code -ne 0) { " FAILED (exit $($o.Code))" }): " + $o.Text)
$o = Invoke-Timed $claude @('plugin', 'update', 'jewzaam-reviews@jewzaam-reviews-marketplace', '-y') 180; Log ("plugin$(if ($o.Code -ne 0) { " FAILED (exit $($o.Code))" }): " + $o.Text)
& (Join-Path $PSScriptRoot "standards-drift.ps1")
Log $(if ($LASTEXITCODE -eq 0) { 'standards-drift: ok' } else { "standards-drift FAILED (exit $LASTEXITCODE), see its stderr" })
