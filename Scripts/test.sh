#!/bin/zsh
# Runs every test and makes sure none went missing: a test that ends the run early would otherwise look like success.
# What you add is passed on to `swift test`.
set -uo pipefail
cd "${0:A:h}/.."
LOG=$(mktemp); trap 'rm -f "$LOG"' EXIT
swift test "$@" 2>&1 | tee "$LOG"
RESULT=$?
RAN=$(grep -oE 'Test run with [0-9]+' "$LOG" | tail -1 | grep -oE '[0-9]+$')
DECLARED=$(grep -rhoE '@Test' Tests | wc -l | tr -d ' ')
echo "Ran ${RAN:-0} of $DECLARED tests"
[[ $RESULT == 0 && ${RAN:-0} == "$DECLARED" ]]
