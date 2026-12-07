#!/bin/sh
# EVALUATION.md 2, resource footprint: CPU time / elapsed and RSS.
#
#   tools/eval_resources.sh seconds
#   tools/eval_resources.sh -p pid...
#
# With a duration, runs build/light at its real interval (-i 1200, which
# forks build/moisture -i 1200) in a temp directory, once idle and, if
# stress-ng is installed, once more under stress-ng --cpu 4. Each process
# is sampled right after the child is up and again at the end, and the run
# is then SIGTERMed and must exit 0. A sample is ps -o pid,etime,rss,comm
# plus the CPU time from /proc/<pid>/stat: utime + stime, in clock ticks
# (getconf CLK_TCK per second, usually 100). CPU time / elapsed = (CPU at
# end - CPU at start) / (ETIME at end - ETIME at start), so the process's
# startup is left out. RSS is shown at start and end. If the child is not
# the same pid at the end, the run fails.
#
# With -p, takes running pids (e.g. the soak's, from soak/<dir>/pids) and
# samples each once: CPU time / elapsed = CPU / ETIME since that process
# started, RSS is now. A process is labelled parent (light), child
# (moisture), or by its command name.
#
# CPU time is exact to one clock tick, but ps prints ETIME in whole
# seconds, so each elapsed time is within 1 s: a 60 s run's percentage is
# within about 2% of itself, and longer runs are closer.
#
# Raw samples (ticks pid etime rss comm) and light.log (stderr of parent
# and child) go to
# eval/resources/<YYYY-MM-DD_HHMMSS>/<idle|loaded>/. Exits 1 if a run
# fails. BIN=build/asan runs it against the sanitizer build.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
INTERVAL=1200
STRESS_CPUS=4
HZ=$(getconf CLK_TCK) || exit 1

usage() {
	echo "usage: $0 seconds | $0 -p pid..." >&2
	exit 2
}

die() {
	echo "eval_resources: $*" >&2
	exit 1
}

PARENT=
STRESS=
TMP=
cleanup() {
	[ -n "$PARENT" ] && kill -TERM "$PARENT" 2>/dev/null
	[ -n "$STRESS" ] && kill -TERM "$STRESS" 2>/dev/null
	[ -n "$TMP" ] && rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

# "ticks pid etime rss comm" for pid $1: utime + stime from /proc/$1/stat
# (fields 14 and 15; the comm in field 2 may hold spaces, so fields are
# counted after its closing parenthesis), then ps. Fails if it is gone.
sample() {
	t=$(awk '{ sub(/.*\) /, ""); print $12 + $13 }' "/proc/$1/stat" 2>/dev/null) &&
		[ -n "$t" ] || return 1
	p=$(ps -o pid= -o etime= -o rss= -o comm= -p "$1") || return 1
	echo "$t $p"
}

# awk helper: seconds from ps [[dd-]hh:]mm:ss
TOSECS='function tosecs(s,   d, a, n) {
	d = 0
	if (index(s, "-")) {
		d = substr(s, 1, index(s, "-") - 1)
		s = substr(s, index(s, "-") + 1)
	}
	n = split(s, a, ":")
	if (n == 3)
		return d * 86400 + a[1] * 3600 + a[2] * 60 + a[3]
	return d * 86400 + a[1] * 60 + a[2]
}'

header() {
	printf "%-9s %-8s %-8s %-11s %-10s %-12s %-12s\n" \
		"Process" "Pid" "Load" "CPU (s)" "Elapsed" "CPU/elapsed" "RSS (kB)"
}

# line NAME LOAD START END: one row from two samples.
line() {
	printf "%s\n%s\n" "$3" "$4" | awk -v name="$1" -v ld="$2" -v hz="$HZ" "$TOSECS"'
	NR == 1 { c0 = $1; pid = $2; e0 = tosecs($3); r0 = $4 }
	NR == 2 {
		c = ($1 - c0) / hz
		e = tosecs($3) - e0
		printf "%-9s %-8s %-8s %-11.2f %-10d %-12s %s -> %s\n", name, pid, ld,
			c, e, (e > 0 ? sprintf("%.3f%%", 100 * c / e) : "-"), r0, $4
	}'
}

# run LOAD: one run of DURATION seconds; rows go to $OUT/LOAD/rows.
run() {
	dir="$OUT/$1"
	mkdir -p "$dir" || die "mkdir $dir"
	TMP=$(mktemp -d) || die "mktemp"
	mkdir "$TMP/data" || die "mkdir $TMP/data"
	echo "== $1: build/light -i $INTERVAL for $DURATION s" >&2
	(cd "$TMP" && exec "$BIN/light" -i "$INTERVAL" -f data/light.ring \
		-m "$BIN/moisture" 2>"$dir/light.log") &
	PARENT=$!

	child=
	n=0
	while [ -z "$child" ] && [ "$n" -lt 500 ]; do
		child=$(pgrep -P "$PARENT" | head -n 1)
		[ -z "$child" ] && sleep 0.01
		n=$((n + 1))
	done
	[ -n "$child" ] || die "$1: no moisture child within 5 s"

	p0=$(sample "$PARENT") || die "$1: ps parent $PARENT failed"
	c0=$(sample "$child") || die "$1: ps child $child failed"
	sleep "$DURATION"
	p1=$(sample "$PARENT") || die "$1: parent $PARENT not running at the end"
	c1=$(sample "$child") || die "$1: child $child not running at the end (re-forked?)"
	{
		echo "ticks pid etime rss comm (CLK_TCK $HZ)"
		echo "start"
		echo "$p0"
		echo "$c0"
		echo "end"
		echo "$p1"
		echo "$c1"
	} >"$dir/ps.txt" || die "write $dir/ps.txt"

	kill -TERM "$PARENT" || die "$1: SIGTERM parent $PARENT failed"
	wait "$PARENT"
	status=$?
	PARENT=
	[ "$status" -eq 0 ] || die "$1: parent exited $status (log: $dir/light.log)"
	rm -rf "$TMP"
	TMP=
	{
		line parent "$1" "$p0" "$p1"
		line child "$1" "$c0" "$c1"
	} >"$dir/rows" || die "write $dir/rows"
}

if [ "${1:-}" = "-p" ]; then
	shift
	[ $# -gt 0 ] || usage
	header
	for pid in "$@"; do
		case $pid in
		''|*[!0-9]*) die "bad pid '$pid'" ;;
		esac
		s=$(sample "$pid") || die "no process $pid"
		echo "$s" | awk -v hz="$HZ" "$TOSECS"'{
			cmd = $0
			sub(/^ *[^ ]+ +[^ ]+ +[^ ]+ +[^ ]+ +/, "", cmd)		# comm may hold spaces
			name = cmd == "light" ? "parent" : cmd == "moisture" ? "child" : cmd
			c = $1 / hz
			e = tosecs($3)
			printf "%-9s %-8s %-8s %-11.2f %-10d %-12s %s\n", name, $2, "-",
				c, e, (e > 0 ? sprintf("%.3f%%", 100 * c / e) : "-"), $4
		}'
	done
	exit 0
fi

[ $# -eq 1 ] || usage
DURATION=$1
case $DURATION in
''|*[!0-9]*|0) die "bad duration '$DURATION'" ;;
esac
BIN=$(cd "${BIN:-$ROOT/build}" && pwd) || exit 1
[ -x "$BIN/light" ] && [ -x "$BIN/moisture" ] || die "build $BIN first (make)"
command -v pgrep >/dev/null || die "pgrep not found"
OUT="$ROOT/eval/resources/$(date '+%Y-%m-%d_%H%M%S')"

run idle
loads=idle
if command -v stress-ng >/dev/null; then
	stress-ng --cpu "$STRESS_CPUS" --timeout "$((DURATION + 30))s" >/dev/null 2>&1 &
	STRESS=$!
	sleep 1
	run loaded
	kill -TERM "$STRESS" 2>/dev/null
	wait "$STRESS" 2>/dev/null
	STRESS=
	loads="idle loaded"
else
	echo "eval_resources: stress-ng not installed, skipping the loaded run" >&2
fi

echo
echo "CPU time / elapsed between the start and end samples (CPU from /proc/<pid>/stat, elapsed from ps ETIME); RSS start -> end"
header
for p in parent child; do
	for l in $loads; do
		grep "^$p " "$OUT/$l/rows"
	done
done
echo
echo "Raw samples: ${OUT#"$ROOT"/}/"
