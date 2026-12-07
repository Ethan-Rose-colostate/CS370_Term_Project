#!/bin/sh
# EVALUATION.md 5a, E: restart vs --no-restart.
#
#   tools/eval_restart.sh [-d seconds]
#
# For each mode (restart, then --no-restart) runs build/light -i 5 in a temp
# directory for the same fixed duration (-d, default 420 s) and kill -9s the
# moisture child 10 times, 20 s apart, starting 20 s in. Each re-fork
# time is measured from outside the program: from just before the kill to the
# first new pid under the parent in pgrep -P, using millisecond timestamps
# (date +%s%3N). pgrep is polled every 5 ms, so a time is late by up to one
# poll (5 ms plus pgrep's own run time). If a re-fork takes longer than the
# 20 s gap (backoff of 32 s or more), the next kill waits until 5 s after the
# re-fork. The script gives up on a re-fork after 75 s in restart mode (60 s
# max backoff + 15 s) and after 2 s in --no-restart mode. With no child to
# kill, that kill is recorded as "no child". No wait runs past the duration,
# and a kill that would fall after it is not made ("not reached"). When the
# duration ends the parent
# is SIGTERMed and the records in each ring are counted with build/ringdump.
# Readings are counted over the run minus its last 1 s, so a reading due at
# the moment of the SIGTERM (420 s is a multiple of 5 s) is left out of both
# stored and expected instead of racing the shutdown: stored = records in the
# ring timestamped before that cutoff; light expected = (run time - 1 s) / 5 s
# + 1 (the first reading is taken at start); light missed = expected -
# stored. Moisture per minute = moisture stored / run time in minutes.
#
# Raw output goes to eval/restart/<YYYY-MM-DD_HHMMSS>/<mode>/: light.log
# (stderr of parent and child), kills.csv, light.dump, moisture.dump.
# Exits 1 if any run fails (no child at start, parent not exiting 0, ringdump
# failing). BIN=build/asan runs it against the sanitizer build.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
BIN=$(cd "${BIN:-$ROOT/build}" && pwd) || exit 1
INTERVAL=5
KILLS=10
GAP_MS=20000
AFTER_REFORK_MS=5000
BACKOFF_MAX_S=60
DURATION_S=420

while getopts d: opt; do
	case $opt in
	d) DURATION_S=$OPTARG ;;
	*) echo "usage: $0 [-d seconds]" >&2; exit 2 ;;
	esac
done
shift $((OPTIND - 1))
[ $# -eq 0 ] || { echo "usage: $0 [-d seconds]" >&2; exit 2; }
case $DURATION_S in
''|*[!0-9]*|0) echo "eval_restart: bad duration '$DURATION_S'" >&2; exit 2 ;;
esac
OUT="$ROOT/eval/restart/$(date '+%Y-%m-%d_%H%M%S')"

PARENT=
TMP=
cleanup() {
	[ -n "$PARENT" ] && kill -TERM "$PARENT" 2>/dev/null
	[ -n "$TMP" ] && rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

die() {
	echo "eval_restart: $*" >&2
	exit 1
}

now_ms() {
	date +%s%3N
}

# Sleep until millisecond timestamp $1.
sleep_until() {
	d=$(( $1 - $(now_ms) ))
	[ "$d" -gt 0 ] && sleep "$(awk -v d="$d" 'BEGIN { printf "%.3f", d / 1000 }')"
	return 0
}

# A child pid of $1 other than $2, or nothing.
other_child() {
	pgrep -P "$1" | grep -vx "$2" | head -n 1
}

# Milliseconds as seconds with 3 decimals.
secs() {
	awk -v m="$1" 'BEGIN { printf "%.3f", m / 1000 }'
}

# Count of valid records in ring $1 timestamped before local time $3
# ("YYYY-MM-DD HH:MM:SS"); full dump saved to $2.
count_ring() {
	"$BIN/ringdump" "$1" >"$2" 2>"$2.err" || {
		cat "$2.err" >&2
		return 1
	}
	awk -v cut="$3" 'NR > 1 && ($2 " " $3) < cut { n++ } END { print n + 0 }' "$2"
}

# run MODE REFORK_TIMEOUT_MS [light options]: one run of DURATION_S; writes
# $OUT/MODE/ and the summary line "moisture light expected missed seconds" to
# $OUT/MODE/summary.
run() {
	mode=$1
	timeout_ms=$2
	shift 2
	dir="$OUT/$mode"
	mkdir -p "$dir" || die "mkdir $dir"
	TMP=$(mktemp -d) || die "mktemp"
	mkdir "$TMP/data" || die "mkdir $TMP/data"
	echo "kill,child_pid,kill_ms,new_pid,refork_ms" >"$dir/kills.csv"

	echo "== $mode: build/light -i $INTERVAL $* ($KILLS kills, ~$((GAP_MS / 1000)) s apart, $DURATION_S s)" >&2
	start=$(now_ms)
	stop=$((start + DURATION_S * 1000))
	(cd "$TMP" && exec "$BIN/light" -i "$INTERVAL" -f data/light.ring \
		-m "$BIN/moisture" "$@" 2>"$dir/light.log") &
	PARENT=$!

	child=
	deadline=$((start + 5000))
	while [ -z "$child" ] && [ "$(now_ms)" -lt "$deadline" ]; do
		child=$(other_child "$PARENT" 0)
		[ -z "$child" ] && sleep 0.005
	done
	[ -n "$child" ] || die "$mode: no moisture child within 5 s"

	next=$((start + GAP_MS))
	k=1
	while [ "$k" -le "$KILLS" ]; do
		if [ "$next" -ge "$stop" ]; then
			echo "  kill $k: not reached before $DURATION_S s" >&2
			k=$((k + 1))
			continue
		fi
		sleep_until "$next"
		kill -0 "$PARENT" 2>/dev/null || die "$mode: parent died before kill $k"
		child=$(other_child "$PARENT" 0)
		if [ -z "$child" ]; then
			echo "$k,,,," >>"$dir/kills.csv"
			echo "  kill $k: no child" >&2
			next=$((next + GAP_MS))
			k=$((k + 1))
			continue
		fi
		t0=$(now_ms)
		kill -KILL "$child" || die "$mode: kill -9 $child failed"
		new=
		give_up=$((t0 + timeout_ms))
		[ "$give_up" -gt "$stop" ] && give_up=$stop
		while [ -z "$new" ] && [ "$(now_ms)" -lt "$give_up" ]; do
			new=$(other_child "$PARENT" "$child")
			[ -z "$new" ] && sleep 0.005
		done
		if [ -n "$new" ]; then
			t1=$(now_ms)
			echo "$k,$child,$t0,$new,$((t1 - t0))" >>"$dir/kills.csv"
			echo "  kill $k: child $child, re-forked as $new after $(secs $((t1 - t0))) s" >&2
			next=$((t0 + GAP_MS))
			[ $((t1 + AFTER_REFORK_MS)) -gt "$next" ] && next=$((t1 + AFTER_REFORK_MS))
		else
			echo "$k,$child,$t0,," >>"$dir/kills.csv"
			echo "  kill $k: child $child, not re-forked" >&2
			next=$((t0 + GAP_MS))
			[ "$(now_ms)" -gt "$next" ] && next=$(now_ms)
		fi
		k=$((k + 1))
	done

	sleep_until "$stop"
	end=$(now_ms)
	kill -TERM "$PARENT" || die "$mode: parent $PARENT not running at the end"
	wait "$PARENT"
	status=$?
	PARENT=
	[ "$status" -eq 0 ] || die "$mode: parent exited $status (log: $dir/light.log)"

	cutoff=$(date -d "@$(( (end - 1000) / 1000 ))" '+%Y-%m-%d %H:%M:%S') || die "date"
	moist=$(count_ring "$TMP/data/moisture.ring" "$dir/moisture.dump" "$cutoff") ||
		die "$mode: ringdump moisture"
	light=$(count_ring "$TMP/data/light.ring" "$dir/light.dump" "$cutoff") ||
		die "$mode: ringdump light"
	expected=$(( (end - 1000 - start) / (INTERVAL * 1000) + 1 ))
	missed=$((expected - light))
	[ "$missed" -lt 0 ] && missed=0
	grep -q 'outside' "$dir/light.log" &&
		echo "  note: light paused outside its daytime window during this run" >&2
	echo "$moist $light $expected $missed $(( (end - start) / 1000 ))" >"$dir/summary"
	rm -rf "$TMP"
	TMP=
}

[ -x "$BIN/light" ] && [ -x "$BIN/moisture" ] && [ -x "$BIN/ringdump" ] ||
	die "build $BIN first (make)"
command -v pgrep >/dev/null || die "pgrep not found"

run restart 75000
run no-restart 2000 --no-restart

# re-fork time for kill $1 of mode $2, or why there is none
refork() {
	v=$(awk -F, -v k="$1" 'NR > 1 && $1 == k { print $5 }' "$OUT/$2/kills.csv")
	if ! awk -F, -v k="$1" 'NR > 1 && $1 == k { f = 1 } END { exit !f }' \
		"$OUT/$2/kills.csv"; then
		echo "not reached"
	elif [ -n "$v" ]; then
		secs "$v"
	elif awk -F, -v k="$1" 'NR > 1 && $1 == k && $2 == "" { f = 1 } END { exit !f }' \
		"$OUT/$2/kills.csv"; then
		echo "no child"
	else
		echo "none"
	fi
}

echo
echo "Re-fork after kill -9 (s, from outside: kill to new pid in pgrep -P)"
printf "%-7s  %-18s  %-16s  %-21s\n" "Kill #" "restart: re-fork" "expected backoff" "--no-restart: re-fork"
k=1
b=1
while [ "$k" -le "$KILLS" ]; do
	printf "%-7s  %-18s  %-16s  %-21s\n" "$k" "$(refork "$k" restart)" "$b" \
		"$(refork "$k" no-restart)"
	b=$((b * 2))
	[ "$b" -gt "$BACKOFF_MAX_S" ] && b=$BACKOFF_MAX_S
	k=$((k + 1))
done

echo
echo "Readings stored (records in each ring before the run's last 1 s, counted with build/ringdump)"
printf "%-12s  %-8s  %-15s  %-17s  %-12s  %-14s  %-12s\n" "Mode" "Run (s)" "Moisture stored" "Moisture per min" "Light stored" "Light expected" "Light missed"
for m in restart no-restart; do
	read -r moist light expected missed dur <"$OUT/$m/summary"
	per_min=$(awk -v n="$moist" -v s="$dur" 'BEGIN { printf "%.2f", n * 60 / s }')
	printf "%-12s  %-8s  %-15s  %-17s  %-12s  %-14s  %-12s\n" "$m" "$dur" "$moist" "$per_min" "$light" "$expected" "$missed"
done
echo
echo "Raw logs: ${OUT#"$ROOT"/}/"
