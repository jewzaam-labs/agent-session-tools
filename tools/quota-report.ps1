# Usage-quota report for a card: quota-report.ps1 -Card N [-Since <iso>]  -> comment on the card (and a Discord line) summarising how the plan limits constrained the work.
# Data: state\board\quota.log (one sample per dispatcher pass: 5-hour and 7-day percent left, from the router's rate-limit file), worker logs, limit-until.
param([Parameter(Mandatory)][int]$Card, [string]$Since = '', [string]$Repo = $(if ($env:QUOTA_REPORT_REPO) { $env:QUOTA_REPORT_REPO } else { 'thelenorith/work' }), [string]$Plan = $(if ($env:QUOTA_REPORT_PLAN) { $env:QUOTA_REPORT_PLAN } else { 'Pro' }))
$root = Split-Path $PSScriptRoot -Parent; $bs = Join-Path $root 'state\board'
$from = if ($Since) { [datetime]$Since } else { (Get-Date).AddHours(-12) }
$rows = @(Get-Content (Join-Path $bs 'quota.log') -ErrorAction SilentlyContinue | ForEach-Object { if ($_ -match '^(\S+) 5h_left=(\d+|\?) 7d_left=(\d+|\?)') { [pscustomobject]@{ t = [datetime]$Matches[1]; h5 = $Matches[2]; d7 = $Matches[3] } } } | Where-Object { $_.t -ge $from })
$h5 = @($rows | Where-Object { $_.h5 -ne '?' } | ForEach-Object { [int]$_.h5 }); $d7 = @($rows | Where-Object { $_.d7 -ne '?' } | ForEach-Object { [int]$_.d7 })
$logs = @(Get-ChildItem $bs -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(builder|review|responder)-.*\.log$' -and $_.LastWriteTime -ge $from })
$by = $logs | Group-Object { ($_.Name -split '-')[0] } | ForEach-Object { "$($_.Name): $($_.Count)" }
$hits = @($rows | Where-Object { $_.h5 -ne '?' -and [int]$_.h5 -le 2 }).Count
$lines = @("## Quota report (since $($from.ToString('yyyy-MM-dd HH:mm')))", '')
if ($h5.Count) { $lines += "- **5-hour window:** $($h5[0])% left at the start, $($h5[-1])% left now, lowest $(($h5 | Measure-Object -Minimum).Minimum)%; samples at or below 2%: $hits of $($rows.Count)." } else { $lines += '- 5-hour window: no samples.' }
if ($d7.Count) { $lines += "- **7-day window:** $($d7[0])% left at the start, $($d7[-1])% left now." }
$lines += "- **LLM sessions started by the dispatcher:** $(if ($by) { $by -join ', ' } else { 'none' }) (builder, review, responder logs)."
$lf = Join-Path $root 'state\limit-until.txt'; if (Test-Path $lf) { $lines += "- **Last usage-limit reset recorded:** $((Get-Content $lf -Raw).Trim()) (UTC); work resumes by itself after it." }
$lines += "- Plan: $Plan. The router's own chat sessions draw on the same quota, so this table is a lower bound on the consumption."
$body = ($lines -join "`n")
$f = Join-Path $env:TEMP "quota-report-$Card.md"; [IO.File]::WriteAllText($f, $body + "`n`n-- posted by thelenorith:dispatcher", (New-Object Text.UTF8Encoding $false))
$cout = gh issue comment $Card -R $Repo --body-file $f 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) { Write-Error "posting the quota report on card $Card failed (exit $LASTEXITCODE): $($cout.Trim())"; exit 1 }
Remove-Item $f
$body
