.PHONY: check test-parse test-unit help
.DEFAULT_GOAL := check

# PowerShell used to parse the scripts: Windows PowerShell 5.1 locally, CI overrides it with pwsh (make POWERSHELL=pwsh).
POWERSHELL ?= powershell

check: test-parse test-unit  ## Run the full quality gate

test-parse:  ## Parse every PowerShell script
	$(POWERSHELL) -NoProfile -NonInteractive -ExecutionPolicy Bypass -File tests/parse.ps1

test-unit:  ## Run the JavaScript tests
	node --test tools/*.test.js

help:  ## Show targets
	@grep -hE '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST)