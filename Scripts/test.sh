#!/bin/zsh
# Runs every test and makes sure none went missing: a test that ends the run early would otherwise look like success.
# What you add is passed on to `swift test`. If the tests freeze, it says what they were waiting for and stops them.
set -uo pipefail
cd "${0:A:h}/.."
LOG=$(mktemp); trap 'rm -f "$LOG"' EXIT
swift test "$@" > >(tee "$LOG") 2>&1 &
TESTS=$!
(
  sleep "${TEST_LIMIT:-300}"
  FROZEN=$(pgrep -P $TESTS -f swiftpm-testing-helper | head -1)
  echo "Not done after ${TEST_LIMIT:-300} seconds. This is what the threads are doing:"
  sample "$FROZEN" 2 -file /dev/stdout 2>/dev/null | sed -n '/^Call graph/,/^Total number/p' | cut -c1-220 | head -2500
  kill "$FROZEN" $TESTS
) &
GUARD=$!
wait $TESTS; RESULT=$?
pkill -P $GUARD; kill $GUARD 2>/dev/null
RAN=$(grep -oE 'Test run with [0-9]+' "$LOG" | tail -1 | grep -oE '[0-9]+$')
DECLARED=$(grep -rhoE '@Test' Tests | wc -l | tr -d ' ')
echo "Ran ${RAN:-0} of $DECLARED tests"
[[ $RESULT == 0 && ${RAN:-0} == "$DECLARED" ]]
