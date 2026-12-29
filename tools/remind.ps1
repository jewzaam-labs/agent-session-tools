# Remind the user to come back to a thread: remind.ps1 -In 3h|45m|2d -Note "<what to come back for>" [-Thread <discord thread id>]
# request-runner.ps1 (every minute) posts it to Discord when due: in the thread if -Thread/ROUTER_THREAD_ID is set, else the lobby.
param([Parameter(Mandatory)][string]$In, [Parameter(Mandatory)][string]$Note, [string]$Thread = $env:ROUTER_THREAD_ID)
$m = [regex]::Match($In, '^(\d+)([mhd])$'); if (-not $m.Success) { Write-Error 'use -In 45m | 3h | 2d'; exit 2 }
$mins = [int]$m.Groups[1].Value * @{ m = 1; h = 60; d = 1440 }[$m.Groups[2].Value]
$srcRoot = if ($env:AGENT_SOURCE_ROOT) { $env:AGENT_SOURCE_ROOT } else { Join-Path $env:USERPROFILE 'source' }
$dir = Join-Path $srcRoot '_claude\state\reminders'; New-Item -ItemType Directory -Force $dir | Out-Null
$due = (Get-Date).AddMinutes($mins)
$o = [ordered]@{ id = [guid]::NewGuid().ToString('N').Substring(0,8); due = $due.ToString('o'); note = $Note.Substring(0, [Math]::Min(300, $Note.Length)); thread = $Thread }
$tmp = Join-Path $dir "$($o.id).tmp"
[IO.File]::WriteAllText($tmp, ($o | ConvertTo-Json), (New-Object Text.UTF8Encoding $false)); Move-Item $tmp (Join-Path $dir "$($o.id).json")
"reminder set for $($due.ToString('ddd HH:mm'))"
