#!/bin/sh
# make test: run the light monitor for 10 s, kill the moisture child once,
# then SIGTERM the parent. Fails unless the child was re-forked and both the
# parent and the replacement child exited 0. Runs in a temp dir so data/ is
# never touched. BIN=build/asan runs it against the sanitizer build.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BIN=$(cd "${BIN:-$ROOT/build}" && pwd) || exit 1
TMP=$(mktemp -d) || { echo "FAIL: mktemp"; exit 1; }
LOG="$TMP/test.log"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/data" || { echo "FAIL: mkdir"; exit 1; }

cd "$TMP" || exit 1
"$BIN/light" -i 2 -f data/light.ring -m "$BIN/moisture" 2>"$LOG" &
PARENT=$!

fail() {
	echo "FAIL: $1"
	echo "--- log ---"
	cat "$LOG"
	kill -TERM "$PARENT" 2>/dev/null
	exit 1
}

# pid from the Nth "started moisture child pid" line
child_pid() {
	grep 'started moisture child pid' "$LOG" | sed -n "${1}p" | awk '{print $NF}'
}

sleep 3
FIRST=$(child_pid 1)
[ -n "$FIRST" ] || fail "no child started"
kill -KILL "$FIRST" || fail "could not kill child $FIRST"
echo "killed child $FIRST"

sleep 7
kill -TERM "$PARENT" || fail "parent $PARENT not running at 10 s"
wait "$PARENT"
STATUS=$?

SECOND=$(child_pid 2)
[ "$STATUS" -eq 0 ] || fail "parent exited $STATUS"
grep -q "child pid $FIRST died (signal 9), re-fork #1" "$LOG" || fail "no re-fork logged"
[ -n "$SECOND" ] && [ "$SECOND" != "$FIRST" ] || fail "child was not re-forked"
grep -q "child pid $SECOND exited with status 0" "$LOG" || fail "child $SECOND did not exit 0"
grep -q 'INFO moisture: exit 0' "$LOG" || fail "no moisture exit 0"
grep -q 'INFO light: exit 0' "$LOG" || fail "no light exit 0"

cat "$LOG"
echo "PASS: child $FIRST killed, re-forked as $SECOND; parent and child exited 0"
