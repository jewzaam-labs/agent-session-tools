# Lists repos whose last jewzaam-reviews:standards run predates the current source\standards HEAD, with the changed file count.
# Usage: standards-drift.ps1 [-Stamp <repo>]  (Stamp records "standards ran on <repo> at current HEAD"). Output: state\standards-drift.txt
# Exit 0 = report written (or stamped); 1 = it could not tell (the reason is on stderr), nothing was overwritten.
param([string]$Stamp)
$ErrorActionPreference = 'Continue'
$root = Split-Path $PSScriptRoot -Parent; $src = Split-Path $root -Parent
$std = Join-Path $src 'standards'; $f = Join-Path $root 'state\standards-runs.json'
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
}$pull = Invoke-Timed 'git' @('-C', $std, 'pull', '--ff-only', '--quiet') 120
if ($pull.Code -ne 0) { [Console]::Error.WriteLine("standards pull failed (exit $($pull.Code)), drift is measured against the local checkout: $($pull.Text)") }
$head = (git -C $std rev-parse HEAD 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $head -notmatch '^[0-9a-f]{40}$') { [Console]::Error.WriteLine("cannot read the standards HEAD (exit $LASTEXITCODE): $head"); exit 1 }
# an unreadable runs file is an error, never an empty one: -Stamp would write it back and erase every repo's last run
$runs = @{}
if (Test-Path $f) { try { (Get-Content $f -Raw -Encoding utf8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $runs[$_.Name] = $_.Value } } catch { [Console]::Error.WriteLine("standards-runs.json unreadable, left as it is: $($_.Exception.Message)"); exit 1 } }
if ($Stamp) { $runs[$Stamp] = $head; $tmp = "$f.tmp"; [IO.File]::WriteAllText($tmp, ($runs | ConvertTo-Json), (New-Object Text.UTF8Encoding $false)); Move-Item $tmp $f -Force; exit 0 }
$out = foreach ($d in Get-ChildItem $src -Directory | Where-Object { $_.Name -notlike '_*' -and (Test-Path "$($_.FullName)\.git") -and $_.Name -ne 'standards' }) {
  $last = $runs[$d.Name]
  if (-not $last) { "$($d.Name): never reviewed against standards"; continue }
  if ($last -ne $head) {
    $names = @(git -C $std diff --name-only $last $head 2>&1)
    if ($LASTEXITCODE -ne 0) { "$($d.Name): cannot diff standards since last run ($last): $($names -join ' ')"; continue }
    if ($names.Count) { "$($d.Name): standards changed ($($names.Count) files) since last run" }
  }
}
$o = Join-Path $root 'state\standards-drift.txt'; $tmp = "$o.tmp"
$out | Set-Content $tmp -Encoding utf8; Move-Item $tmp $o -Force
exit 0
