#!/bin/sh
# Runs the UI tests in a simulator against the test servers: test.sh [simulator name or id]
set -e
cd "$(dirname "$0")/.."
SIM=${1:-iPad (A16)}
case "$SIM" in *-*-*-*-*) DEST="id=$SIM" ;; *) DEST="name=$SIM" ;; esac
tools/testserver.sh &
SERVERS=$!
trap 'kill $SERVERS 2>/dev/null' EXIT
for i in $(seq 60); do
    [ -f build/testserver/paircode.json ] && nc -z 127.0.0.1 4460 2>/dev/null && nc -z 127.0.0.1 4450 2>/dev/null && break
    sleep 1
done
xcodegen generate >/dev/null
# TEST_RUNNER_ variables reach the test, which hands the code to the app.
TEST_RUNNER_KV_PAIRCODE=$(cat build/testserver/paircode.json) xcodebuild -project KeelView.xcodeproj -scheme KeelView \
    -destination "platform=iOS Simulator,$DEST" ${KV_DERIVED:+-derivedDataPath "$KV_DERIVED"} test 2>&1 |
    grep -E "error|Test Case|Executed|\*\* "
