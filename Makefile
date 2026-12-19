.PHONY: check help
.DEFAULT_GOAL := check

check:  ## Parse every PowerShell script, run the JavaScript tests
	powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File tests/parse.ps1
	node --test tools/

help:  ## Show targets
	@grep -hE '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST)
