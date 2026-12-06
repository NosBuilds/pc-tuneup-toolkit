#!/bin/sh
# Runs the offline test suite with PowerShell 7 (pwsh). Every Windows call in the suite is mocked.
# On Windows PowerShell 5.1 use:  powershell -NoProfile -ExecutionPolicy Bypass -File tests\test-suite.ps1
cd "$(dirname "$0")" && exec pwsh -NoProfile -File ./test-suite.ps1 "$@"
