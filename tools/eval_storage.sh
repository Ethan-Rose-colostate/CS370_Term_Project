#!/bin/sh
# EVALUATION.md 4 fault rows 1, 5, 6 and 5b, D: fsync vs no fsync.
#
#   tools/eval_storage.sh
#
# Run on the Pi, at the terminal (row 1 asks for Enter twice). Every run is
# build/moisture -i 1 -f data/moisture.ring, standalone (no build/light), in
# its own temp directory, so each part starts with an empty ring. A run is
# stopped with SIGTERM and must exit 0, except the runs a part kills -9.
#
# row1  Probe unplugged. One run: 15 s with the probe connected, then
#       "Unplug the probe signal wire, press Enter", 15 s, then "Plug it back
#       in, press Enter", 15 s. Measures, for each phase, the readings logged,
#       how many had fault=1, and the range of raw values, plus whether
#       "sensor fault" and "sensor recovered" lines were logged. Phases are
#       split by log line count at each prompt and each Enter; readings taken
#       while the script waits for Enter are shown on their own rows.
# row5  Power lost mid-write. 20 rounds on one ring: start, kill -9 at a
#       random point 1-3 s in, restart for 2 s, SIGTERM. Measures each
#       restart's "ring opened: N valid, N bad" line, and records logged as
#       stored but missing from the ring. Then the last written record (the
#       highest seq; slot = (seq - 1) mod 2160) is overwritten with 16 junk
#       bytes using dd to simulate a torn write, and one more restart's opened
#       line is recorded. "Bad CRC read as valid" is yes if build/ringdump of
#       the corrupted ring still lists the corrupted seq (or the seq the junk
#       decodes to), if its counts did not change by exactly one valid to one
#       bad, or if any dump has a seq gap, a duplicate seq, a reading above
#       1023, or a fault flag other than 0/1.
#       Note: kill -9 ends the process but not the kernel, so data already
#       written to the page cache still reaches the file. This tests the
#       program's crash points, not a real power cut.
# row6  SD write fails. One run under strace -f -e
#       inject=fsync:error=EIO:when=5+ for 15 s: every fsync after the 4th
#       fails (the first two are the ring file and its directory at create).
#       Measures the error lines logged, whether the program was still
#       running at 15 s, readings logged, readings not stored, records in the
#       ring file afterwards, and the exit code.
# 5b    fsync vs no fsync. 60 s under strace -f -T -y, then 60 s with
#       -e inject=fsync:retval=0 added (fsync not made, returns 0). -y names
#       each fd's file, so only the ring's pwrite64 and fsync are used.
#       Measures records stored (build/ringdump) and the p50/p90/max of
#       pwrite64 time + fsync time per record (strace -T; nearest rank). The
#       fsync made when the ring file is created has no pwrite64 before it
#       and is not counted. Then once in each mode a traced run is killed -9
#       at a random point 20-40 s in and restarted untraced for 2 s; measures
#       records logged as stored before the kill and the restart's opened
#       line. strace slows every syscall, so times are an upper bound.
#
# Raw output goes to eval/storage/<YYYY-MM-DD_HHMMSS>/<part>/: each run's
# log (stderr), strace traces, and ring.dump (build/ringdump output, with
# its stderr in ring.dump.err). Exits 1 if any run did not exit as
# expected. BIN=build/asan runs it against the sanitizer build.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
BIN=$(cd "${BIN:-$ROOT/build}" && pwd) || exit 1
INTERVAL=1
RING_SLOTS=2160
ROUNDS=20
ROW_S=15
FSYNC_S=60
RING=data/moisture.ring

die() {
	echo "eval_storage: $*" >&2
	exit 1
}

PID=
WAITPID=
TMP=
FAILED=
cleanup() {
	[ -n "$PID" ] && kill -TERM "$PID" 2>/dev/null
	[ -n "$WAITPID" ] && wait "$WAITPID" 2>/dev/null
	[ -n "$TMP" ] && rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

fail() {
	echo "  FAILED: $*" >&2
	FAILED="$FAILED
  $*"
}

sleep_ms() {
	sleep "$(awk -v m="$1" 'BEGIN { printf "%.3f", m / 1000 }')"
}

# Random integer in [$1, $2].
rand_between() {
	r=$(od -An -N2 -tu2 /dev/urandom | tr -d ' ') || die "od /dev/urandom"
	echo $(($1 + r % ($2 - $1 + 1)))
}

# new_tmp: fresh temp directory with data/ for the ring and alerts.log.
new_tmp() {
	TMP=$(mktemp -d) || die "mktemp"
	mkdir "$TMP/data" || die "mkdir $TMP/data"
}

drop_tmp() {
	rm -rf "$TMP"
	TMP=
}

# start LOG [strace options...]: start build/moisture in $TMP, appending its
# stderr to LOG. With strace options, runs it under strace with them. Sets
# PID (moisture) and WAITPID (what to wait for).
start() {
	log=$1
	shift
	if [ $# -eq 0 ]; then
		(cd "$TMP" && exec "$BIN/moisture" -i "$INTERVAL" -f "$RING") 2>>"$log" &
		PID=$!
		WAITPID=$PID
		return 0
	fi
	(cd "$TMP" && exec strace "$@" "$BIN/moisture" -i "$INTERVAL" -f "$RING") 2>>"$log" &
	WAITPID=$!
	PID=
	n=0
	while [ -z "$PID" ] && [ "$n" -lt 500 ]; do
		PID=$(pgrep -P "$WAITPID" | head -n 1)
		[ -z "$PID" ] && sleep 0.01
		n=$((n + 1))
	done
	[ -n "$PID" ] || die "build/moisture did not start under strace (log: $log)"
}

# stop WHAT: SIGTERM the running program and set STATUS to its exit status;
# record a failure unless it was still running and exited 0.
STATUS=
stop() {
	if ! kill -TERM "$PID" 2>/dev/null; then
		fail "$1: not running when SIGTERM was sent"
	fi
	wait "$WAITPID"
	STATUS=$?
	PID=
	WAITPID=
	[ "$STATUS" -eq 0 ] || fail "$1: exited $STATUS after SIGTERM"
}

# kill9: kill -9 the running program and reap it.
kill9() {
	kill -KILL "$PID" 2>/dev/null
	wait "$WAITPID" 2>/dev/null
	PID=
	WAITPID=
}

# dump OUT: build/ringdump of the ring in $TMP to OUT (stderr to OUT.err);
# sets DV and DB to its valid and bad slot counts ("?" if it failed).
DV=
DB=
dump() {
	DV="?"
	DB="?"
	if ! "$BIN/ringdump" "$TMP/$RING" >"$1" 2>"$1.err"; then
		fail "ringdump failed (see ${1#"$ROOT"/}.err)"
		return 0
	fi
	DV=$(awk '/^ringdump: / { print $2 }' "$1.err")
	DB=$(awk '/^ringdump: / { print $4 }' "$1.err")
}

# suspect DUMP: count of listed records with a seq gap or duplicate, reading
# above 1023, or fault other than 0/1.
suspect() {
	awk 'NR > 1 {
		s = $1 + 0
		if (n && s != prev + 1)
			bad++
		prev = s
		n++
		if ($(NF - 1) + 0 > 1023 || ($NF != "0" && $NF != "1"))
			bad++
	}
	END { print bad + 0 }' "$1"
}

# opened LOG: OPENED = "N valid, N bad" from the first ring opened line in
# LOG, OV and OB = the two numbers ("?" if there is no such line).
opened() {
	OPENED=$(awk 'match($0, /opened: [0-9]+ valid, [0-9]+ bad/) {
		print substr($0, RSTART + 8, RLENGTH - 8)
		exit
	}' "$1")
	OV=$(echo "$OPENED" | awk 'NF { print $1 + 0 }')
	OB=$(echo "$OPENED" | awk 'NF { print $3 + 0 }')
	[ -n "$OPENED" ] || { OPENED=none; OV="?"; OB="?"; }
}

# stored_lines LOG: readings logged as stored.
stored_lines() {
	grep -c 'INFO moisture: raw=[0-9]* fault=' "$1"
}

# readings LOG FROM TO: "readings faults raw-range" for reading lines
# (stored or not) in lines FROM+1..TO of LOG.
readings() {
	awk -v a="$2" -v b="$3" 'NR > a && NR <= b && / moisture: / &&
	    /raw=[0-9]+ fault=[0-9]+/ {
		match($0, /raw=[0-9]+/)
		r = substr($0, RSTART + 4, RLENGTH - 4) + 0
		match($0, /fault=[0-9]+/)
		f = substr($0, RSTART + 6, RLENGTH - 6) + 0
		n++
		if (f)
			nf++
		if (!seen || r < mn)
			mn = r
		if (!seen || r > mx)
			mx = r
		seen = 1
	}
	END { printf "%d %d %s\n", n, nf, seen ? mn "-" mx : "-" }' "$1"
}

lines() {
	wc -l <"$1" | tr -d ' '
}

enter() {
	printf '%s' "$1" >&2
	read -r _ </dev/tty || die "no terminal to read Enter from"
}

SUMMARY=
row() {
	SUMMARY="$SUMMARY$(printf '%-5s  %-38s  %s' "$1" "$2" "$3")
"
}

# --- row1: probe unplugged -------------------------------------------------
# phase_row LOG NAME FROM TO: summary row for log lines FROM+1..TO.
phase_row() {
	read -r n nf range <<EOF
$(readings "$1" "$3" "$4")
EOF
	row row1 "$2: readings / fault=1 / raw range" "$n / $nf / $range"
}

part_row1() {
	dir="$OUT/row1"
	mkdir -p "$dir" || die "mkdir $dir"
	log="$dir/moisture.log"
	: >"$log"
	new_tmp
	echo "== row1: probe unplugged (3 x $ROW_S s, waits for Enter twice)" >&2
	start "$log"
	sleep "$ROW_S"
	m1=$(lines "$log")
	enter "Unplug the probe signal wire, press Enter "
	m2=$(lines "$log")
	sleep "$ROW_S"
	m3=$(lines "$log")
	enter "Plug it back in, press Enter "
	m4=$(lines "$log")
	sleep "$ROW_S"
	stop row1
	m5=$(lines "$log")
	dump "$dir/ring.dump"
	drop_tmp
	printf '%s\n' "phase,from_line,to_line" "connected,0,$m1" "unplugging,$m1,$m2" \
		"unplugged,$m2,$m3" "replugging,$m3,$m4" "replugged,$m4,$m5" >"$dir/phases.csv"

	phase_row "$log" connected 0 "$m1"
	phase_row "$log" unplugging "$m1" "$m2"
	phase_row "$log" unplugged "$m2" "$m3"
	phase_row "$log" replugging "$m3" "$m4"
	phase_row "$log" replugged "$m4" "$m5"
	nf=$(grep -c 'sensor fault' "$log")
	nr=$(grep -c 'sensor recovered' "$log")
	row row1 '"sensor fault" lines' "$nf"
	row row1 '"sensor recovered" lines' "$nr"
}

# --- row5: power lost mid-write ---------------------------------------------
part_row5() {
	dir="$OUT/row5"
	mkdir -p "$dir" || die "mkdir $dir"
	new_tmp
	echo "== row5: $ROUNDS x (kill -9 at 1-3 s, restart 2 s), then a torn record" >&2
	echo "round,kill_ms,logged_stored,opened_valid,opened_bad,dump_valid,dump_bad,suspect" \
		>"$dir/rounds.csv"
	logged=0
	bad_total=0
	missing=0
	suspects=0
	r=1
	while [ "$r" -le "$ROUNDS" ]; do
		rr=$(printf '%02d' "$r")
		klog="$dir/round$rr-killed.log"
		rlog="$dir/round$rr-restart.log"
		: >"$klog"
		: >"$rlog"
		ms=$(rand_between 1000 3000)
		start "$klog"
		sleep_ms "$ms"
		kill9
		logged=$((logged + $(stored_lines "$klog")))
		start "$rlog"
		sleep 2
		stop "row5 round $r restart"
		opened "$rlog"
		if [ "$OV" = "?" ]; then
			fail "row5 round $r: no opened line in ${rlog#"$ROOT"/}"
		else
			bad_total=$((bad_total + OB))
			[ "$OV" -lt "$logged" ] && missing=$((missing + logged - OV))
		fi
		logged=$((logged + $(stored_lines "$rlog")))
		dump "$dir/round$rr.dump"
		sus=$(suspect "$dir/round$rr.dump")
		suspects=$((suspects + sus))
		echo "$r,$ms,$logged,$OV,$OB,$DV,$DB,$sus" >>"$dir/rounds.csv"
		echo "  round $r: kill -9 at $ms ms, restart opened: $OPENED" >&2
		r=$((r + 1))
	done

	last_opened=$OPENED
	cp "$dir/round$rr.dump" "$dir/before-corrupt.dump"
	v0=$DV
	b0=$DB
	seq=$(awk 'NR > 1 { s = $1 } END { print s + 0 }' "$dir/before-corrupt.dump")
	[ "$seq" -gt 0 ] || die "row5: no records in the ring to corrupt"
	slot=$(((seq - 1) % RING_SLOTS))
	printf 'JUNKJUNKJUNKJUNK' |
		dd of="$TMP/$RING" bs=16 seek="$slot" count=1 conv=notrunc 2>/dev/null ||
		die "row5: dd failed"
	junk_seq=1263425866	# "JUNK" read as a little-endian 32-bit seq
	echo "  overwrote slot $slot (seq $seq) with junk" >&2
	dump "$dir/corrupted.dump"
	v1=$DV
	b1=$DB
	read_valid=no
	awk -v s="$seq" -v j="$junk_seq" 'NR > 1 && ($1 + 0 == s || $1 + 0 == j) { f = 1 }
		END { exit !f }' "$dir/corrupted.dump" && read_valid=yes
	case "$v0$b0$v1$b1" in
	*[!0-9]*) read_valid=yes ;;
	*) [ "$v1" -eq $((v0 - 1)) ] && [ "$b1" -eq $((b0 + 1)) ] || read_valid=yes ;;
	esac
	[ "$suspects" -gt 0 ] && read_valid=yes
	tlog="$dir/torn-restart.log"
	: >"$tlog"
	start "$tlog"
	sleep 2
	stop "row5 torn restart"
	opened "$tlog"
	torn=$OPENED
	[ "$OV" = "?" ] && fail "row5: no opened line in ${tlog#"$ROOT"/}"
	dump "$dir/ring.dump"
	drop_tmp
	{
		echo "corrupted slot $slot seq $seq (junk decodes as seq $junk_seq)"
		echo "ringdump before: $v0 valid, $b0 bad"
		echo "ringdump after dd: $v1 valid, $b1 bad"
		echo "restart opened: $torn"
	} >"$dir/torn.txt"

	row row5 "kill -9 rounds" "$ROUNDS"
	row row5 "restart opened (round $ROUNDS)" "$last_opened"
	row row5 "bad slots, all $ROUNDS restarts" "$bad_total"
	row row5 "logged as stored, missing on reopen" "$missing"
	row row5 "torn record: ringdump before / after dd" "$v0 valid, $b0 bad / $v1 valid, $b1 bad"
	row row5 "torn record: restart opened" "$torn"
	row row5 "bad CRC ever read as valid" "$read_valid"
}

# --- row6: SD write fails ---------------------------------------------------
part_row6() {
	dir="$OUT/row6"
	mkdir -p "$dir" || die "mkdir $dir"
	log="$dir/moisture.log"
	: >"$log"
	new_tmp
	echo "== row6: fsync fails with EIO from the 5th call on ($ROW_S s)" >&2
	start "$log" -f -o "$dir/trace" -e inject=fsync:error=EIO:when=5+
	sleep "$ROW_S"
	alive=no
	kill -0 "$PID" 2>/dev/null && alive=yes
	stop row6
	st=$STATUS
	dump "$dir/ring.dump"
	drop_tmp
	n_read=$(readings "$log" 0 "$(lines "$log")" | awk '{ print $1 }')
	n_lost=$(grep -c 'reading not stored' "$log")
	row row6 "still running at $ROW_S s" "$alive"
	row row6 "readings logged / not stored" "$n_read / $n_lost"
	row row6 "records in ring file afterwards" "$DV"
	row row6 "exit code after SIGTERM" "$st"
	# Each distinct WARN/ERROR message (raw value and slot number masked).
	while IFS= read -r l; do
		[ -n "$l" ] && row row6 "logged" "$l"
	done <<EOF
$(grep -E ' (WARN|ERROR) ' "$log" | cut -d' ' -f3- |
	sed -E 's/(raw=|slot )[0-9]+/\1N/g' |
	sort | uniq -c | awk '{ c = $1; $1 = ""; print c "x" $0 }')
EOF
}

# --- 5b: fsync vs no fsync --------------------------------------------------
# times TRACE: pwrite64 + fsync ms per record on the ring.
rec_times() {
	awk '
	function dur(   d) {
		if (match($0, /<[0-9.]+>$/) == 0)
			return -1
		return substr($0, RSTART + 1, RLENGTH - 2) + 0
	}
	BEGIN { w = -1 }
	/pwrite64\([0-9]+<[^>]*\.ring>/ { w = dur(); next }
	/fsync\([0-9]+<[^>]*\.ring>\)/ {
		f = dur()
		if (w >= 0 && f >= 0)
			printf "%.3f\n", (w + f) * 1000
		w = -1
	}' "$1"
}

# pcts FILE: "n p50 p90 max" of the numbers in FILE (nearest rank).
pcts() {
	sort -n "$1" | awk '
	function pct(p,   i) {
		i = int(p * NR / 100)
		if (i < p * NR / 100)
			i++
		return v[i]
	}
	{ v[NR] = $1 }
	END {
		if (NR == 0)
			print 0, "-", "-", "-"
		else
			printf "%d %.3f %.3f %.3f\n", NR, pct(50), pct(90), v[NR]
	}'
}

# fsync_run NAME [strace options]: one traced FSYNC_S run.
fsync_run() {
	name=$1
	shift
	dir="$OUT/5b/$name"
	mkdir -p "$dir" || die "mkdir $dir"
	: >"$dir/moisture.log"
	new_tmp
	echo "== 5b $name: $FSYNC_S s under strace" >&2
	start "$dir/moisture.log" -f -T -y -o "$dir/trace" "$@"
	sleep "$FSYNC_S"
	stop "5b $name"
	dump "$dir/ring.dump"
	drop_tmp
	rec_times "$dir/trace" >"$dir/times.ms"
	read -r n p50 p90 max <<EOF
$(pcts "$dir/times.ms")
EOF
	row 5b "$name: records stored" "$DV"
	row 5b "$name: write+fsync ms p50 / p90 / max" "$p50 / $p90 / $max (n=$n)"
}

# kill_run NAME [strace options]: traced run killed -9 at 20-40 s, then an
# untraced 2 s restart.
kill_run() {
	name=$1
	shift
	dir="$OUT/5b/$name-kill"
	mkdir -p "$dir" || die "mkdir $dir"
	: >"$dir/moisture.log"
	: >"$dir/restart.log"
	new_tmp
	ms=$(rand_between 20000 40000)
	echo "== 5b $name: kill -9 at $ms ms, restart 2 s" >&2
	start "$dir/moisture.log" -f -T -y -o "$dir/trace" "$@"
	sleep_ms "$ms"
	kill9
	logged=$(stored_lines "$dir/moisture.log")
	start "$dir/restart.log"
	sleep 2
	stop "5b $name-kill restart"
	opened "$dir/restart.log"
	dump "$dir/ring.dump"
	drop_tmp
	row 5b "$name, kill -9 at $ms ms: logged stored" "$logged"
	row 5b "$name, kill -9: restart opened" "$OPENED"
}

[ -x "$BIN/moisture" ] && [ -x "$BIN/ringdump" ] || die "build $BIN first (make)"
for c in strace pgrep dd od; do
	command -v "$c" >/dev/null || die "$c not found"
done
[ -r /dev/tty ] || die "run from a terminal: row1 waits for Enter"
OUT="$ROOT/eval/storage/$(date '+%Y-%m-%d_%H%M%S')"

part_row1
part_row5
part_row6
fsync_run fsync
fsync_run no-fsync -e inject=fsync:retval=0
kill_run fsync
kill_run no-fsync -e inject=fsync:retval=0

echo
printf '%-5s  %-38s  %s\n' "Part" "Measure" "Value"
printf '%s' "$SUMMARY"
echo
echo "Raw logs: ${OUT#"$ROOT"/}/"
if [ -n "$FAILED" ]; then
	echo "Runs that did not exit as expected:$FAILED" >&2
	exit 1
fi
