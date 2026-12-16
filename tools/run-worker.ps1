<#
Run one headless Claude worker as a sub-process with a hard timeout. Never prompts, never hangs.
Prompt comes from a file (stdin), result JSON + stderr land in -ResultDir.
Exit codes: 0 ok | 2 timeout (killed) | 3 usage limit hit | 4 other failure | 5 refused (bad model)
Resume a worker later:  claude --resume <SessionId> -p "continue"   (SessionId is written to <Name>.meta.json)
#>
param(
  [Parameter(Mandatory)][string]$Name,
  [Parameter(Mandatory)][string]$PromptFile,
  [Parameter(Mandatory)][string]$WorkDir,
  [ValidateSet('sonnet', 'haiku', 'opus')][string]$Model = 'sonnet',  # fable is deliberately not allowed
  [int]$TimeoutMin = 30,
  [int]$MaxTurns = 40,
  [string]$ResultDir = (Join-Path $WorkDir '.agent\results'),
  [string]$SessionId = ([guid]::NewGuid().ToString())
)
$ErrorActionPreference = 'Stop'
$claude = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Anthropic.ClaudeCode_Microsoft.Winget.Source_8wekyb3d8bbwe\claude.exe'
foreach ($bad in '.claude\settings.json','.claude\settings.local.json','.mcp.json') { if (Test-Path (Join-Path $WorkDir $bad)) { Write-Error "refusing WorkDir with $bad (repo-level Claude config can run code; clone untrusted repos to C:\quarantine and strip it first)"; exit 5 } }
New-Item -ItemType Directory -Force $ResultDir | Out-Null
$out = Join-Path $ResultDir "$Name.json"; $err = Join-Path $ResultDir "$Name.err"; $meta = Join-Path $ResultDir "$Name.meta.json"

$cliArgs = @('-p', '--model', $Model, '--session-id', $SessionId, '--output-format', 'json', '--dangerously-skip-permissions', '-n', $Name, '--max-turns', $MaxTurns, '--strict-mcp-config')   # workers must not load MCP servers: a default headless session also starts the Discord plugin = a second bot connection (verified)
$env:ORCH_WORKER = '1'   # user-scope orchestrator hooks (Stop block, state files) must not apply to workers
$started = Get-Date
$p = Start-Process $claude -ArgumentList $cliArgs -WorkingDirectory $WorkDir -PassThru -WindowStyle Hidden `
  -RedirectStandardInput $PromptFile -RedirectStandardOutput $out -RedirectStandardError $err
Remove-Item Env:ORCH_WORKER -ErrorAction SilentlyContinue  # child already inherited it; do not leak into the caller's shell
$null = $p.Handle  # PS 5.1: without caching the handle, ExitCode is $null after WaitForExit(ms)
$status = 'ok'; $code = 0; $text = ''
if (-not $p.WaitForExit($TimeoutMin * 60000)) {
  & taskkill.exe /PID $p.Id /T /F | Out-Null   # kill the whole tree
  $status = 'timeout'; $code = 2
} else {
  $text = (Get-Content $out -Raw -ErrorAction SilentlyContinue) + (Get-Content $err -Raw -ErrorAction SilentlyContinue)
  if ($p.ExitCode -ne 0 -and $text -match "hit your .*limit") { $status = 'limit'; $code = 3 }  # exit code gate: a worker merely quoting the phrase is not a limit
  elseif ($p.ExitCode -ne 0) { $status = 'failed'; $code = 4 }
}
$reset = if ($text -match 'resets ([^"\r\n]+)') { $Matches[1].Trim() } else { $null }
[pscustomobject]@{ name = $Name; status = $status; model = $Model; sessionId = $SessionId; started = $started.ToString('o'); seconds = [int]((Get-Date) - $started).TotalSeconds; limitResets = $reset } |
  ConvertTo-Json | Set-Content $meta -Encoding utf8
Write-Output "$Name $status (session $SessionId)"
exit $code
