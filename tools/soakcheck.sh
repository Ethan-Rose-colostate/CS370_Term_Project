#!/bin/sh
# make soakcheck SOAK=soak/<dir>: summarize a soak run from its plant.log and
# faults.txt into soak/<dir>/summary.txt (also printed) and soak/<dir>/rss.csv
# (time, parent RSS kB, child RSS kB at each parent heartbeat).
# GAP_MIN (default 65) is the heartbeat gap, in minutes, that gets reported.
set -u

die() {
	echo "soakcheck: $*" >&2
	exit 1
}

DIR=${1:-}
[ -n "$DIR" ] || die "usage: $0 soak/<dir>   (or: make soakcheck SOAK=soak/<dir>)"
DIR=${DIR%/}
LOG=$DIR/plant.log
FAULTS=$DIR/faults.txt
GAP_MIN=${GAP_MIN:-65}
[ -s "$LOG" ] || die "$LOG missing or empty"
case "$GAP_MIN" in '' | *[!0-9]*) die "GAP_MIN must be whole minutes" ;; esac

TMP=$(mktemp -d) || die "mktemp failed"
trap 'rm -rf "$TMP"' EXIT

# Log stamps are "YYYY-MM-DD HH:MM" (local time, to the minute).
epoch() {
	date -d "$1" +%s 2>/dev/null
}

FIRST=$(head -n 1 "$LOG")
LAST=$(tail -n 1 "$LOG")
T0=$(epoch "$(echo "$FIRST" | cut -d' ' -f1-2)") || die "bad stamp in first line"
T1=$(epoch "$(echo "$LAST" | cut -d' ' -f1-2)") || die "bad stamp in last line"
DUR_MIN=$(((T1 - T0) / 60))

# Parent heartbeats (the periodic ones, not the startup line).
grep ' INFO parent: heartbeat: ' "$LOG" >"$TMP/hb"
HB_N=$(wc -l <"$TMP/hb" | tr -d ' ')

# rss.csv and heartbeat epochs.
cut -d' ' -f1-2 "$TMP/hb" >"$TMP/hb_stamps"
if [ "$HB_N" -gt 0 ]; then
	date -f "$TMP/hb_stamps" +%s >"$TMP/hb_epochs" || die "bad heartbeat stamp"
else
	: >"$TMP/hb_epochs"
fi
{
	echo "time,parent_rss_kb,child_rss_kb"
	awk '{
		p = "n/a"; c = "n/a"
		for (i = 1; i <= NF; i++) {
			if ($i ~ /^parent=/) { p = substr($i, 8) }
			if ($i ~ /^child=/)  { c = substr($i, 7) }
		}
		if (p == "n/a") p = ""; if (c == "n/a") c = ""
		print $1 " " $2 "," p "," c
	}' "$TMP/hb"
} >"$DIR/rss.csv" || die "write $DIR/rss.csv failed"

RSS=$(awk -F, 'NR > 1 {
	if (!seen) { fp = $2; fc = $3; seen = 1 }
	lp = $2; lc = $3
	if ($2 != "" && $2 + 0 > mp) mp = $2 + 0
	if ($3 != "" && $3 + 0 > mc) mc = $3 + 0
} END {
	if (!seen) { print "no heartbeats"; exit }
	if (fc == "") fc = "n/a"; if (lc == "") lc = "n/a"
	printf "parent first=%s last=%s max=%s kB; child first=%s last=%s max=%s kB\n",
		fp, lp, mp, fc, lc, mc
}' "$DIR/rss.csv")

# Gaps over GAP_MIN between log start, each heartbeat, and log end.
GAPS=$( {
	echo "$T0 log start"
	paste -d' ' "$TMP/hb_epochs" "$TMP/hb_stamps"
	echo "$T1 log end"
} | awk -v lim="$GAP_MIN" '
	NR > 1 { g = ($1 - prev) / 60; if (g > lim) { n++; printf "  %d min gap: %s -> %s\n", g, pwhen, substr($0, length($1) + 2) } }
	{ prev = $1; pwhen = substr($0, length($1) + 2) }
	END { if (!n) print "  none" }')

count() {
	grep -c -- "$1" "$2" 2>/dev/null || true
}

RESTARTS=$(count 're-fork #' "$LOG")
INJECTED=$(count ' fault: kill -9 ' "$FAULTS")
LIGHT_FAULTS=$(count ' INFO light: bright=[01] fault=1' "$LOG")
MOIST_FAULTS=$(count ' INFO moisture: raw=[0-9]* fault=1' "$LOG")
SENSOR_FAULTS=$(count ' sensor fault' "$LOG")
ALERTS=$(count ' NOTIFY ' "$LOG")
WARN_N=$(count ' WARN ' "$LOG")
ERROR_N=$(count ' ERROR ' "$LOG")

yesno() {
	if grep -q -- "$1" "$LOG"; then echo yes; else echo NO; fi
}
LIGHT_EXIT0=$(yesno ' INFO light: exit 0$')
MOIST_EXIT0=$(yesno ' INFO moisture: exit 0$')
CHILD_EXIT0=$(yesno ' INFO parent: child pid [0-9]* exited with status 0$')
if [ "$LIGHT_EXIT0$MOIST_EXIT0$CHILD_EXIT0" = yesyesyes ]; then
	CLEAN=yes
else
	CLEAN=NO
fi

{
	echo "soak: $DIR"
	echo "start: $FIRST"
	echo "end:   $LAST"
	echo "duration: $((DUR_MIN / 60)) h $((DUR_MIN % 60)) min ($DUR_MIN min, from log stamps)"
	echo "heartbeats (parent): $HB_N"
	echo "heartbeat gaps over $GAP_MIN min:"
	echo "$GAPS"
	echo "rss: $RSS"
	echo "child restarts (re-fork lines): $RESTARTS"
	echo "faults: injected kill -9=$INJECTED, light fault readings=$LIGHT_FAULTS, moisture fault readings=$MOIST_FAULTS, sensor fault lines=$SENSOR_FAULTS"
	echo "alerts (NOTIFY lines): $ALERTS"
	echo "ERROR lines: $ERROR_N"
	echo "WARN lines: $WARN_N (grouped by message, pids and numbers kept)"
	if [ "$WARN_N" -gt 0 ]; then
		grep ' WARN ' "$LOG" | cut -d' ' -f3- | sort | uniq -c | sort -rn
	fi
	echo "light exit 0: $LIGHT_EXIT0; moisture exit 0: $MOIST_EXIT0; child reaped with status 0: $CHILD_EXIT0"
	echo "both processes exited 0: $CLEAN"
	if [ -f "$FAULTS" ]; then
		echo "--- faults.txt"
		cat "$FAULTS"
	fi
} >"$DIR/summary.txt" || die "write $DIR/summary.txt failed"

cat "$DIR/summary.txt"
