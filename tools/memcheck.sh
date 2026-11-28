#!/bin/sh
# make memcheck: run the light monitor (and its moisture child) under valgrind
# for 30 s, SIGTERM the parent, and fail if either process reports memory
# errors or leaks. Runs in a temp dir so data/ is never touched.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || { echo "FAIL: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/data" || { echo "FAIL: mkdir"; exit 1; }

cd "$TMP" || exit 1
valgrind --trace-children=yes --leak-check=full \
	--errors-for-leak-kinds=definite,indirect,possible \
	--log-file="$TMP/vg.%p.log" \
	"$ROOT/build/light" -i 5 -f data/light.ring -m "$ROOT/build/moisture" \
	2>"$TMP/run.log" &
PARENT=$!

sleep 30
kill -TERM "$PARENT" || { echo "FAIL: parent not running at 30 s"; cat "$TMP/run.log"; exit 1; }
wait "$PARENT"
STATUS=$?

cat "$TMP/run.log"
FAILED=0
N=0
for f in "$TMP"/vg.*.log; do
	[ -e "$f" ] || continue
	N=$((N + 1))
	echo "--- $(basename "$f") ---"
	grep -E 'Command:|ERROR SUMMARY|definitely lost|indirectly lost|possibly lost|All heap blocks' "$f"
	grep -q 'ERROR SUMMARY: 0 errors' "$f" || FAILED=1
done

[ "$N" -ge 2 ] || { echo "FAIL: expected valgrind logs for parent and child, got $N"; exit 1; }
[ "$STATUS" -eq 0 ] || { echo "FAIL: parent exited $STATUS"; exit 1; }
[ "$FAILED" -eq 0 ] || { echo "FAIL: valgrind reported errors or leaks"; exit 1; }
echo "PASS: no valgrind errors or leaks in $N processes"
