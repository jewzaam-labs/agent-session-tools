# File a request for the orchestrator/runner: request.ps1 submit <type> [-Reason text] | list
# Type: orchestrator (queued, user pinged). After submitting, END YOUR TURN (a waiting turn keeps the router busy).
# Router restarts are NOT requests: commit to discord-router main and RouterAutoRestart deploys it (tests, idle gate, Discord result).
param([Parameter(Mandatory)][ValidateSet('submit','list')][string]$Cmd, [string]$Type = 'orchestrator', [string]$Reason = '')
$srcRoot = if ($env:AGENT_SOURCE_ROOT) { $env:AGENT_SOURCE_ROOT } else { Join-Path $env:USERPROFILE 'source' }
$root = Join-Path $srcRoot '_claude\state\requests'
foreach ($d in 'new','doing','done','orchestrator') { New-Item -ItemType Directory -Force (Join-Path $root $d) | Out-Null }
if ($Cmd -eq 'list') { Get-ChildItem $root -Recurse -Filter *.json | Select-Object @{n='where';e={$_.Directory.Name}}, Name; exit 0 }
if ($Type -ceq 'restart-router') { Write-Error 'restart-router is not a request type any more. Router restarts have one path: commit to discord-router main; RouterAutoRestart tests, restarts (idle-gated) and posts the result. For a restart without a code change push an empty commit.'; exit 2 }
if ($Type -cne 'orchestrator') { Write-Error "unknown type $Type"; exit 2 }
$id = '{0}-{1}-{2}' -f (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ'), $Type, ([guid]::NewGuid().ToString('N').Substring(0,4))
$o = [ordered]@{ v = 1; id = $id; type = $Type; from = @{ pid = $PID; thread = $env:ROUTER_THREAD_ID }; reason = $Reason.Substring(0, [Math]::Min(300, $Reason.Length)); t = (Get-Date -Format o) }
$tmp = Join-Path $root "new\$id.tmp"
[IO.File]::WriteAllText($tmp, ($o | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding $false))
Move-Item $tmp (Join-Path $root "new\$id.json")
"filed $id; end your turn now, the result is posted to Discord and kept in state\requests\done"
