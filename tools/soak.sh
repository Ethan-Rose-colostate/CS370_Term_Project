#!/bin/sh
# Unattended soak run of the plant monitor.
#
#   tools/soak.sh start [light options]   start a soak in soak/<YYYY-MM-DD_HHMM>/
#   tools/soak.sh status [soak/<dir>]     is the parent/child alive, last heartbeat
#   tools/soak.sh stop [soak/<dir>]       SIGTERM the parent early
#
# start runs build/light from the repo root, fully detached (setsid nohup,
# stdin from /dev/null) so it survives SSH logout, with its stderr going
# unedited to soak/<dir>/plant.log. A detached helper kill -9s the moisture
# child after FAULT_AFTER seconds (default 86400) and SIGTERMs the parent
# SOAK_SECONDS after start (default 172800), recording each in
# soak/<dir>/faults.txt. Pids are saved in soak/<dir>/pids.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
cd "$ROOT" || exit 1

die() {
	echo "soak: $*" >&2
	exit 1
}

now() {
	date '+%Y-%m-%d %H:%M:%S'
}

# True if pid $1 is alive and running program $2.
is_prog() {
	[ -n "$1" ] && [ "$(cat "/proc/$1/comm" 2>/dev/null)" = "$2" ]
}

# Value of key $2 from pids file $1.
pid_of() {
	sed -n "s/^$2=//p" "$1/pids" 2>/dev/null
}

# Newest soak/<dir> (names sort by start time), or nothing.
newest() {
	last=
	for d in soak/*/; do
		[ -d "$d" ] && last=${d%/}
	done
	echo "$last"
}

pick_dir() {
	DIR=${1:-$(newest)}
	[ -n "$DIR" ] || die "no soak directory under soak/"
	DIR=${DIR%/}
	[ -f "$DIR/pids" ] || die "$DIR/pids not found"
}

start() {
	FAULT_AFTER=${FAULT_AFTER:-86400}
	SOAK_SECONDS=${SOAK_SECONDS:-172800}
	case "$FAULT_AFTER$SOAK_SECONDS" in
	*[!0-9]*) die "FAULT_AFTER and SOAK_SECONDS must be whole seconds" ;;
	esac
	[ "$FAULT_AFTER" -lt "$SOAK_SECONDS" ] ||
		die "FAULT_AFTER ($FAULT_AFTER) must be less than SOAK_SECONDS ($SOAK_SECONDS)"
	[ -x build/light ] && [ -x build/moisture ] || die "build/light or build/moisture missing; run make"

	PREV=$(newest)
	if [ -n "$PREV" ] && is_prog "$(pid_of "$PREV" parent)" light; then
		die "soak in $PREV is still running; tools/soak.sh stop $PREV first"
	fi

	DIR=soak/$(date '+%Y-%m-%d_%H%M')
	[ -e "$DIR" ] && die "$DIR already exists; wait a minute and retry"
	mkdir -p "$DIR" data || die "mkdir $DIR or data failed"

	setsid nohup build/light "$@" </dev/null >/dev/null 2>"$DIR/plant.log" &
	PARENT=$!
	# setsid execs in place here (we are not a group leader), so $! is light.
	sleep 1
	is_prog "$PARENT" light || die "build/light did not start (see $DIR/plant.log)"

	# The helper gets the values as arguments; it never touches a pid that
	# is no longer light/moisture, so a reused pid can't be killed.
	# shellcheck disable=SC2016 # the helper expands its own $1..$4
	setsid nohup sh -c '
		dir=$1 parent=$2 fault_after=$3 soak_seconds=$4
		now() { date "+%Y-%m-%d %H:%M:%S"; }
		is_prog() { [ -n "$1" ] && [ "$(cat "/proc/$1/comm" 2>/dev/null)" = "$2" ]; }
		sleep "$fault_after"
		child=$(pgrep -P "$parent" -x moisture | head -n 1)
		if is_prog "$parent" light && is_prog "$child" moisture; then
			if kill -9 "$child"; then
				echo "$(now) fault: kill -9 moisture child pid $child" >>"$dir/faults.txt"
			else
				echo "$(now) fault: kill -9 moisture child pid $child FAILED" >>"$dir/faults.txt"
			fi
		else
			echo "$(now) fault: skipped, no live parent/child (parent $parent, child ${child:-none})" >>"$dir/faults.txt"
		fi
		sleep $((soak_seconds - fault_after))
		if is_prog "$parent" light; then
			if kill -TERM "$parent"; then
				echo "$(now) stop: SIGTERM parent pid $parent" >>"$dir/faults.txt"
			else
				echo "$(now) stop: SIGTERM parent pid $parent FAILED" >>"$dir/faults.txt"
			fi
		else
			echo "$(now) stop: parent pid $parent already gone" >>"$dir/faults.txt"
		fi
	' soak-helper "$DIR" "$PARENT" "$FAULT_AFTER" "$SOAK_SECONDS" \
		</dev/null >/dev/null 2>>"$DIR/helper.log" &
	HELPER=$!

	{
		echo "parent=$PARENT"
		echo "helper=$HELPER"
	} >"$DIR/pids" || die "write $DIR/pids failed"
	echo "$(now) start: parent pid $PARENT, fault after ${FAULT_AFTER}s, stop after ${SOAK_SECONDS}s" >>"$DIR/faults.txt" ||
		die "write $DIR/faults.txt failed"
	echo "soak started in $DIR (parent $PARENT, helper $HELPER)"
}

status() {
	pick_dir "${1:-}"
	PARENT=$(pid_of "$DIR" parent)
	echo "soak: $DIR"
	if is_prog "$PARENT" light; then
		echo "parent: pid $PARENT alive"
		CHILD=$(pgrep -P "$PARENT" -x moisture | head -n 1)
		if is_prog "$CHILD" moisture; then
			echo "child:  pid $CHILD alive"
		else
			echo "child:  down"
		fi
	else
		echo "parent: pid $PARENT not running"
		echo "child:  not running"
	fi
	HB=$(grep 'heartbeat' "$DIR/plant.log" 2>/dev/null | tail -n 1)
	echo "last heartbeat: ${HB:-none}"
}

stop() {
	pick_dir "${1:-}"
	PARENT=$(pid_of "$DIR" parent)
	HELPER=$(pid_of "$DIR" helper)
	# Stop the helper (and its sleep) first so it can't act later.
	if is_prog "$HELPER" sh; then
		pkill -TERM -P "$HELPER" 2>/dev/null
		kill -TERM "$HELPER" 2>/dev/null
	fi
	if is_prog "$PARENT" light; then
		kill -TERM "$PARENT" || die "kill parent $PARENT failed"
		echo "$(now) stop: SIGTERM parent pid $PARENT (early, tools/soak.sh stop)" >>"$DIR/faults.txt"
		echo "sent SIGTERM to parent $PARENT"
	else
		echo "parent $PARENT is not running"
	fi
}

case "${1:-}" in
start) shift; start "$@" ;;
status) status "${2:-}" ;;
stop) stop "${2:-}" ;;
*) echo "usage: $0 start [light options] | status [soak/<dir>] | stop [soak/<dir>]" >&2; exit 2 ;;
esac
