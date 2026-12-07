#!/bin/sh
# EVALUATION.md 1, timing: sample to durable storage.
#
#   tools/eval_timing.sh seconds
#   tools/eval_timing.sh -r eval/timing/<YYYY-MM-DD_HHMMSS>
#
# Runs build/light -i 1 (which forks build/moisture -i 1) under
# strace -ff -tt -T -y for the given number of seconds, once idle and, if
# stress-ng is installed, once more under stress-ng --cpu 4. Each run is in
# its own temp directory, so the rings start empty; at the end the parent is
# SIGTERMed and must exit 0. -ff gives one trace file per process, so no
# syscall is split across lines; -y names each fd's file, which is how the
# ring fd is found.
#
# For each reading, sample-to-storage = end of the fsync of the ring file
# (its -tt start plus its -T duration) minus the start of the sensor read
# ioctl: GPIO_V2_LINE_GET_VALUES_IOCTL for light, SPI_IOC_MESSAGE for
# moisture. If a reading made more than one read (light retries up to 3
# times), the last one before the record was written is used, since that is
# the value stored. A reading whose sensor read failed (ioctl returned -1, or
# the device could not be opened, so there is no ioctl and the last open
# attempt is used) is counted in a separate "failed" row. A record whose
# write or fsync failed is not a reading here; such records are counted as
# "not stored". The fsync done when a ring file is created comes before any
# sensor read and is ignored. strace slows every syscall, so these times are
# an upper bound on the untraced program's.
#
# Percentiles are nearest-rank: pN is the ceil(N/100 * n)-th smallest.
# Light only reads 08:00-18:00 local time; outside that window it takes no
# readings and the script warns.
#
# Raw output goes to eval/timing/<YYYY-MM-DD_HHMMSS>/<idle|loaded>/:
# trace.<pid> (one per process), light.log (stderr of parent and child),
# times.csv (sensor,read,ms per reading). -r prints the tables again from a
# saved directory. Exits 1 if a run fails. BIN=build/asan runs it against
# the sanitizer build.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
INTERVAL=1
STRESS_CPUS=4

usage() {
	echo "usage: $0 seconds | $0 -r eval/timing/<dir>" >&2
	exit 2
}

die() {
	echo "eval_timing: $*" >&2
	exit 1
}

STRACE_PID=
STRESS=
TMP=
cleanup() {
	if [ -n "$STRACE_PID" ]; then
		pkill -TERM -P "$STRACE_PID" 2>/dev/null
		wait "$STRACE_PID" 2>/dev/null
	fi
	[ -n "$STRESS" ] && kill -TERM "$STRESS" 2>/dev/null
	[ -n "$TMP" ] && rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

# Hour 8..17 = light reads.
in_light_window() {
	h=$(date +%H) || return 1
	h=${h#0}
	[ "$h" -ge 8 ] && [ "$h" -lt 18 ]
}

# parse DIR: write DIR/times.csv (sensor,read,ms) and DIR/notstored from
# DIR/trace.*.
parse() {
	awk '
	function secs(s,   a) {
		split(s, a, ":")
		return a[1] * 3600 + a[2] * 60 + a[3]
	}
	function ret(   r) {
		if (match($0, /\) += -?[0-9]+/) == 0)
			return "?"
		r = substr($0, RSTART, RLENGTH)
		sub(/^\) += /, "", r)
		return r + 0
	}
	function dur(   d) {
		if (match($0, /<[0-9.]+>$/) == 0)
			return 0
		return substr($0, RSTART + 1, RLENGTH - 2) + 0
	}
	function ring(   p) {
		match($0, /[^\/<]*\.ring>/)
		p = substr($0, RSTART, RLENGTH)
		sub(/\.ring>$/, "", p)
		return p
	}
	# A sensor read (or a failed attempt to open the device for one).
	function sample(ok) {
		if (wrote != "")
			notstored[wrote]++
		wrote = ""
		anchor = t
		read_ok = ok
	}
	FNR == 1 { anchor = ""; wrote = ""; last = -1; off = 0 }
	$1 !~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\.[0-9]+$/ { next }
	{
		t = secs($1)
		if (last >= 0 && t + off < last - 43200)
			off += 86400		# passed midnight
		t += off
		last = t
		sys = $2
		sub(/\(.*/, "", sys)
	}
	sys ~ /^open(at)?$/ && /"\/dev\/(gpiochip[0-9]+|spidev[0-9]+\.[0-9]+)"/ {
		sample(0)
		next
	}
	sys == "ioctl" && /, (GPIO_V2_LINE_GET_VALUES_IOCTL|SPI_IOC_MESSAGE\(|_IOC\(_IOC_READ\|_IOC_WRITE, 0xb4, 0xe,|_IOC\(_IOC_WRITE, 0x6b, 0,)/ {
		sample(ret() >= 0)
		next
	}
	sys ~ /^pwrite(64)?$/ && /^[^ ]+ [^(]+\([0-9]+<[^>]*\.ring>/ {
		if (anchor != "")
			wrote = ring()
		next
	}
	sys == "fsync" && /^[^ ]+ fsync\([0-9]+<[^>]*\.ring>\)/ {
		if (anchor == "")
			next
		if (ret() == 0)
			printf "%s,%s,%.3f\n", ring(), read_ok ? "ok" : "failed",
				(t + dur() - anchor) * 1000
		else
			notstored[ring()]++
		anchor = ""
		wrote = ""
	}
	END {
		for (s in notstored)
			print s, notstored[s] > notstored_file
	}' notstored_file="$1/notstored" "$1"/trace.* >"$1/times.csv"
}

# row DIR SENSOR READ: one table row from DIR/times.csv.
row() {
	load=$(basename "$1")
	ns=$(awk -v s="$2" '$1 == s { print $2 }' "$1/notstored" 2>/dev/null)
	awk -F, -v s="$2" -v r="$3" '$1 == s && $2 == r { print $3 }' "$1/times.csv" |
		sort -n |
		awk -v s="$2" -v l="$load" -v r="$3" -v ns="${ns:-0}" -v show="$4" '
		function pct(p,   i) {
			i = int(p * NR / 100)
			if (i < p * NR / 100)
				i++
			return v[i]
		}
		{ v[NR] = $1 }
		END {
			if (NR == 0 && !show)
				exit
			if (NR == 0)
				printf "%-9s %-7s %-7s %-9d %-9s %-9s %-9s %-9s %d\n",
					s, l, r, 0, "-", "-", "-", "-", ns
			else
				printf "%-9s %-7s %-7s %-9d %-9.3f %-9.3f %-9.3f %-9.3f %d\n",
					s, l, r, NR, pct(50), pct(90), pct(99), v[NR], ns
		}'
}

report() {
	echo
	echo "Sample to durable storage (ms): sensor read ioctl start to end of ring fsync, under strace"
	printf "%-9s %-7s %-7s %-9s %-9s %-9s %-9s %-9s %s\n" \
		"Sensor" "Load" "Read" "Readings" "p50" "p90" "p99" "max" "Not stored"
	for s in light moisture; do
		for d in "$@"; do
			row "$d" "$s" ok 1
			row "$d" "$s" failed 0
		done
	done
}

# run LOAD: one traced run of DURATION seconds into $OUT/LOAD.
run() {
	dir="$OUT/$1"
	mkdir -p "$dir" || die "mkdir $dir"
	TMP=$(mktemp -d) || die "mktemp"
	mkdir "$TMP/data" || die "mkdir $TMP/data"
	echo "== $1: strace build/light -i $INTERVAL for $DURATION s" >&2
	(cd "$TMP" && exec strace -ff -tt -T -y -o "$dir/trace" "$BIN/light" \
		-i "$INTERVAL" -f data/light.ring -m "$BIN/moisture" 2>"$dir/light.log") &
	STRACE_PID=$!

	light=
	n=0
	while [ -z "$light" ] && [ "$n" -lt 500 ]; do
		light=$(pgrep -P "$STRACE_PID" | head -n 1)
		[ -z "$light" ] && sleep 0.01
		n=$((n + 1))
	done
	[ -n "$light" ] || die "$1: build/light did not start under strace"
	sleep "$DURATION"
	kill -TERM "$light" || die "$1: build/light $light not running at the end"
	wait "$STRACE_PID"
	status=$?
	STRACE_PID=
	[ "$status" -eq 0 ] || die "$1: build/light exited $status (log: $dir/light.log)"
	rm -rf "$TMP"
	TMP=
	grep -q 'outside' "$dir/light.log" &&
		echo "  note: light paused outside 08:00-18:00 during this run" >&2
	parse "$dir"
}

if [ "${1:-}" = "-r" ]; then
	[ $# -eq 2 ] || usage
	OUT=$(cd "$2" && pwd) || die "no directory $2"
	set --
	for d in "$OUT/idle" "$OUT/loaded"; do
		[ -d "$d" ] || continue
		parse "$d"
		set -- "$@" "$d"
	done
	[ $# -gt 0 ] || die "no idle/ or loaded/ in $OUT"
	report "$@"
	exit 0
fi

[ $# -eq 1 ] || usage
DURATION=$1
case $DURATION in
''|*[!0-9]*|0) die "bad duration '$DURATION'" ;;
esac
BIN=$(cd "${BIN:-$ROOT/build}" && pwd) || exit 1
[ -x "$BIN/light" ] && [ -x "$BIN/moisture" ] || die "build $BIN first (make)"
command -v strace >/dev/null || die "strace not found"
command -v pgrep >/dev/null || die "pgrep not found"
OUT="$ROOT/eval/timing/$(date '+%Y-%m-%d_%H%M%S')"

in_light_window ||
	echo "eval_timing: WARNING: it is $(date +%H:%M); light only reads 08:00-18:00, so there will be no light readings" >&2

run idle
dirs="$OUT/idle"
if command -v stress-ng >/dev/null; then
	stress-ng --cpu "$STRESS_CPUS" --timeout "$((DURATION + 30))s" >/dev/null 2>&1 &
	STRESS=$!
	sleep 1
	run loaded
	kill -TERM "$STRESS" 2>/dev/null
	wait "$STRESS" 2>/dev/null
	STRESS=
	dirs="$dirs $OUT/loaded"
else
	echo "eval_timing: stress-ng not installed, skipping the loaded run" >&2
fi

in_light_window ||
	echo "eval_timing: WARNING: the run ended at $(date +%H:%M), outside light's 08:00-18:00 window" >&2

# shellcheck disable=SC2086
report $dirs
echo
echo "Raw traces: ${OUT#"$ROOT"/}/"
