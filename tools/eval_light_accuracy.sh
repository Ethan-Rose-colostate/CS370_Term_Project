#!/bin/sh
# EVALUATION.md 3a, light "too dark" detection accuracy.
#
#   tools/eval_light_accuracy.sh
#
# For each sequence (B = bright, D = dark, F = sensor fault) builds a test
# copy of light into build/test/light_<SEQ> with -DLIGHT_TEST_SCRIPT, which
# replays the sequence in a loop instead of reading GPIO, and with the
# daytime and notify windows widened to the whole day (DAY_START_H=0,
# DAY_END_H=24, NOTIFY_START_H=0). src/ is not changed. Each copy runs at
# -i 1 in its own temp directory for exactly 5 loops of its sequence: the
# script SIGTERMs the parent as soon as the log shows the last reading (the
# next one is 1 s away), then checks that the ring holds exactly that many
# records. The "light" lines in data/alerts.log are the actual alerts.
# False = actual - expected and missed = expected - actual, floored at 0.
#
# Raw output goes to eval/light_accuracy/<YYYY-MM-DD_HHMMSS>/<SEQ>/:
# light.log (stderr of parent and child), alerts.log, light.dump.
# Exits 1 if any run fails. CC=clang builds the test copies with clang.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
cd "$ROOT" || exit 1
CC=${CC:-gcc}
CFLAGS="-std=c17 -Wall -Wextra -Werror -Isrc"
SRCS="src/light_main.c src/log.c src/store/ring.c src/store/crc32.c"
LOOPS=5
OUT="$ROOT/eval/light_accuracy/$(date '+%Y-%m-%d_%H%M%S')"

PARENT=
TMP=
cleanup() {
	[ -n "$PARENT" ] && kill -TERM "$PARENT" 2>/dev/null
	[ -n "$TMP" ] && rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

die() {
	echo "eval_light_accuracy: $*" >&2
	exit 1
}

# Readings the light monitor has logged so far in $1.
readings() {
	grep -c 'INFO light: bright=' "$1"
}

# run SEQ EXPECTED: build, run 5 loops, write "expected actual" to summary.
run() {
	seq=$1
	expected=$2
	dir="$OUT/$seq"
	bin="$ROOT/build/test/light_$seq"
	want=$(( ${#seq} * LOOPS ))
	mkdir -p "$dir" build/test || die "mkdir"

	# shellcheck disable=SC2086
	$CC $CFLAGS -DLIGHT_TEST_SCRIPT="\"$seq\"" -DDAY_START_H=0 -DDAY_END_H=24 \
		-DNOTIFY_START_H=0 -o "$bin" $SRCS || die "$seq: build failed"

	TMP=$(mktemp -d) || die "mktemp"
	mkdir "$TMP/data" || die "mkdir $TMP/data"
	echo "== $seq: $LOOPS loops = $want readings at -i 1" >&2
	: >"$dir/light.log" || die "$seq: create log"
	(cd "$TMP" && exec "$bin" -i 1 -f data/light.ring -m "$ROOT/build/moisture" \
		2>"$dir/light.log") &
	PARENT=$!

	limit=$(( want + 10 ))
	waited=0
	while [ "$(readings "$dir/light.log")" -lt "$want" ]; do
		kill -0 "$PARENT" 2>/dev/null || die "$seq: light exited early (log: $dir/light.log)"
		[ "$waited" -lt $((limit * 100)) ] || die "$seq: no $want readings after $limit s"
		sleep 0.01
		waited=$((waited + 1))
	done
	kill -TERM "$PARENT" || die "$seq: parent not running at the end"
	wait "$PARENT"
	status=$?
	PARENT=
	[ "$status" -eq 0 ] || die "$seq: parent exited $status (log: $dir/light.log)"

	got=$(readings "$dir/light.log")
	[ "$got" -eq "$want" ] || die "$seq: $got readings logged, want $want"
	"$ROOT/build/ringdump" "$TMP/data/light.ring" >"$dir/light.dump" 2>"$dir/light.dump.err" ||
		die "$seq: ringdump failed"
	stored=$(sed -n 's/^ringdump: \([0-9]*\) valid.*/\1/p' "$dir/light.dump.err")
	[ "$stored" = "$want" ] || die "$seq: $stored records stored, want $want"

	if [ -f "$TMP/data/alerts.log" ]; then
		cp "$TMP/data/alerts.log" "$dir/alerts.log" || die "$seq: copy alerts.log"
	else
		: >"$dir/alerts.log"
	fi
	actual=$(grep -c ' light: ' "$dir/alerts.log")
	echo "  $want readings, $actual light alerts" >&2
	echo "$expected $actual" >"$dir/summary"
	rm -rf "$TMP"
	TMP=
}

[ -x build/moisture ] && [ -x build/ringdump ] || die "build first (make)"

run BDB 0
run BDDB 0
run BDDDB 5
run BDDDDDDDB 5
run BDDFDDB 0

echo
echo "Light \"too dark\" alerts over $LOOPS loops of each sequence (-i 1, test build)"
printf "%-10s  %-8s  %-6s  %-5s  %-6s\n" "Sequence" "Expected" "Actual" "False" "Missed"
for seq in BDB BDDB BDDDB BDDDDDDDB BDDFDDB; do
	read -r expected actual <"$OUT/$seq/summary"
	false_n=$((actual - expected))
	[ "$false_n" -lt 0 ] && false_n=0
	missed=$((expected - actual))
	[ "$missed" -lt 0 ] && missed=0
	printf "%-10s  %-8s  %-6s  %-5s  %-6s\n" "$seq" "$expected" "$actual" "$false_n" "$missed"
done
echo
echo "Raw logs: ${OUT#"$ROOT"/}/"
