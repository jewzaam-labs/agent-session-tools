# agent-session-tools

Small command-line helpers that Claude Code sessions call: the work registry, orchestrator requests, reminders, the screen lock, headless workers, the watchdog and usage/quota reporting.

This is an **initial import** of the scripts that run today from `<source root>\_claude\tools`. Nothing runs from this repo yet; sessions and scheduled tasks still call the old location. Cutover is a separate change.

## Contents (`tools/`)

| File | Role |
| --- | --- |
| `registry.ps1` | Work registry: `list`, `claim <area> <note>`, `release` for shared components |
| `request.ps1`, `request-runner.ps1` | File and run requests to the orchestrator |
| `remind.ps1` | `-In 3h -Note "..."`: a reminder posted when due |
| `screenlock.ps1` | One session on the desktop at a time for UI tests |
| `run-worker.ps1` | Headless, time-boxed, resumable worker run |
| `watchdog.ps1` | Resumes a session killed by a limit or reboot |
| `quota-report.ps1`, `usage-snapshot.ps1`, `usage-tally.js` (+ test), `usage-prices.json` | Usage and cost reporting |
| `update-jewzaam.ps1` | Daily update of the jewzaam skills and the review plugin (task `JewzaamUpdate`) |
| `standards-drift.ps1` | Lists repos whose last standards review predates the current standards (called by `update-jewzaam.ps1`) |

## Known coupling to remove before cutover

- Scripts derive their root from the old `_claude` layout and keep state in `<root>\state\` (git-ignored).
- The source root defaults to `$env:USERPROFILE\source`; set `AGENT_SOURCE_ROOT` to override. Scripts still expect `<source root>\_claude\discord` and `\state`.
- `remind.ps1` posts through the old Discord notifier; it should use the hub.

## Quality gate

`make check` (`test-parse`: parse all PowerShell; `test-unit`: `node --test tools/`). CI runs `make check` with pwsh 7 and parses again under Windows PowerShell 5.1. PRs need a code-owner approval.
