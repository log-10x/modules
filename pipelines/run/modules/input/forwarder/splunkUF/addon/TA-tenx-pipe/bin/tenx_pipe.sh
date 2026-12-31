#!/bin/sh
# Splunk modular input: splunkd starts this process and indexes the events it writes to stdout
# in Splunk's XML streaming format. One instance serves all stanzas.
# Reads the configuration splunkd sends on stdin, writes the engine's settings to the checkpoint
# directory (the folder splunkd keeps for this input's state) and runs one Log10x engine for each
# source stanza. An engine tails the files of its stanza, or takes the events splunkd sends to its
# local port, compacts each event and writes the
# compact events and template records as <event> elements to a spool on disk. This script copies
# the spools to stdout. It stays as the engines' parent, starts an engine that ended again, and
# stops them when splunkd stops the input or exits.

BIN=$(cd "$(dirname "$0")" && pwd)
SPLUNK=${SPLUNK_HOME:-$(cd "$BIN/../../../.." && pwd)}

case "${1:-}" in
--scheme)
	cat <<'EOF'
<scheme>
    <title>Log10x compact events</title>
    <description>Reads log files or the events of routed sourcetypes, compacts each event with the Log10x engine and indexes the compact events.</description>
    <use_external_validation>false</use_external_validation>
    <use_single_instance>true</use_single_instance>
    <streaming_mode>xml</streaming_mode>
    <endpoint>
        <args>
            <arg name="path">
                <title>File path or glob</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="fields">
                <title>Field profile, such as sysmon</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="event_start">
                <title>Regular expression of the first line of a multi-line event</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="start">
                <title>end or head: where the first start reads existing files</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="buffer_limit">
                <title>Most the events waiting on disk may take</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="replay">
                <title>Seconds of events sent again after a restart without a connection to an indexer</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="read_limit">
                <title>Most bytes read from the files in a second</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="engine">
                <title>Folder of the Log10x engine</title>
                <required_on_create>false</required_on_create>
            </arg>
        </args>
    </endpoint>
</scheme>
EOF
	exit 0
	;;
--validate-arguments)
	exit 0
	;;
esac

# The script is killed when its parent, splunkd's process runner, exits, and the engines with it.
if [ -z "${TENX_PIPE_PDEATHSIG:-}" ] && setpriv --help 2>/dev/null | grep -q pdeathsig; then
	export TENX_PIPE_PDEATHSIG=1
	exec setpriv --pdeathsig KILL /bin/sh "$0" "$@"
fi

NL='
'
STARTED=
# die <message>: ends the input. splunkd writes the message to splunkd.log.
die() {
	echo "tenx_pipe: $1" >&2
	stop_engines $STARTED
	exit 1
}
# ours <pid>: whether the process runs and is an engine of this input. A host also sees the processes
# of its containers, where another forwarder can have the same folders.
ours() {
	[ -O "/proc/$1" ] && [ "$(readlink "/proc/$1/ns/pid")" = "$NS" ] || return
	{ tr '\0' ' ' < "/proc/$1/cmdline" | grep -qF "splunkUFSettings $CKPT/"; } 2>/dev/null
}
# stop_engines <pid>...: SIGTERM lets an engine write the lines it has read. They then have five
# seconds together.
stop_engines() {
	[ $# -gt 0 ] || return 0
	kill -TERM "$@" 2>/dev/null
	n=0
	for p in "$@"; do
		while [ "$n" -lt 25 ] && ours "$p"; do sleep 0.2; n=$((n + 1)); done
	done
	for p in "$@"; do ours "$p" && kill -KILL "$p" 2>/dev/null; done
}

MISSING=
for tool in awk cat cut grep head id ln ls mkdir mktemp mv readlink rm rmdir sed sleep tail tr uname wc; do
	command -v "$tool" >/dev/null 2>&1 || MISSING="$MISSING $tool"
done
[ -z "$MISSING" ] || die "this host lacks commands the input needs:$MISSING"
tail --pid=$$ -s 0.2 --max-unchanged-stats=1 -q -n 0 /dev/null 2>/dev/null || die "the input needs the tail of GNU coreutils"
[ -r /proc/net/tcp ] && [ -r /proc/$$/stat ] || die "the input needs /proc"
[ "$(id -u)" != 0 ] || die "the input does not run as root; run the forwarder as a user of its own"

CONF=$(mktemp -d) || die "cannot create a temporary folder"
# drop_conf: removes the temporary folder, which holds only files
drop_conf() { rm "$CONF/.shell" "$CONF/.input" "$CONF"/* 2>/dev/null; rmdir "$CONF"; }
trap drop_conf EXIT
# The events to take are those a props.conf gives a rule tenx_compact or tenx_compact_<profile>. Each
# rule in use has an engine, whose state is in the folder routed or routed_<profile>. Its port is that
# of the destination the rule sends to, [rfs:tenx] or [rfs:tenx_<profile>], so it is set in one place.
btool() { "$SPLUNK/bin/splunk" btool "$@" 2>/dev/null; }
ROUTES=$(btool props list | awk '/^(TRANSFORMS|RULESET)-[^=]*=/ {
	sub(/^[^=]*=/, ""); n = split($0, r, /[ ,\t]+/)
	for (i = 1; i <= n; i++) if (r[i] ~ /^tenx_compact(_[A-Za-z0-9_]+)?$/ && !seen[r[i]]++) print "routed" substr(r[i], 13)
}')
PORTS=
[ -z "$ROUTES" ] || PORTS=$(btool outputs list rfs:tenx | sed -n \
	-e 's|^\[rfs:tenx\(.*\)\] *$|routed\1|p' -e 's|^remote\.s3\.endpoint *= *http://127\.0\.0\.1:\([0-9]*\)/* *$|\1|p')
cat > "$CONF/.input"
LEFT=$(sed -n 's|.*<checkpoint_dir>\(.*\)</checkpoint_dir>.*|\1|p' "$CONF/.input")
LEFT=$(ls "$LEFT" 2>/dev/null | grep -xE 'routed(_[A-Za-z0-9_]+)?')
awk -v home="${BIN%/*}" -v arch="$(uname -m)" -v routes="$(echo $ROUTES)" -v ports="$(echo $PORTS)" -v left="$(echo $LEFT)" \
	-v out="$CONF" -f "$BIN/tenx_pipe.awk" "$CONF/.input" || exit 1
COMPLETE=
. "$CONF/.shell"
[ -n "$COMPLETE" ] || die "cannot write to the temporary folder $CONF"
[ -x "$TENX" ] || die "no executable $TENX; this add-on is for another platform, or set engine in [tenx_pipe://templates]"

# Two instances would read the same files and write to the same spool.
# The lock is a symbolic link that names its owner, which a full disk still takes. The next start
# removes the lock of an owner that is gone. An empty file has the name the link points at, because
# the splunk command prints a warning on each start about a link to nothing.
NS=$(readlink /proc/$$/ns/pid)
started() { cut -d' ' -f22 "/proc/$1/stat" 2>/dev/null; }
LOCK="$$ $(started $$) $NS"
# owner_runs <pid> <start> <namespace>
owner_runs() {
	[ "$3" = "$NS" ] && [ "$(started "$1")" = "$2" ] && [ "$(cut -d' ' -f3 "/proc/$1/stat" 2>/dev/null)" != Z ]
}
mkdir -p "$CKPT" 2>/dev/null
n=0
while :; do
	if ln -s "$LOCK" "$CKPT/.lock" 2>/dev/null; then
		sleep 0.3
		[ "$(readlink "$CKPT/.lock")" = "$LOCK" ] && { (: > "$CKPT/$LOCK") 2>/dev/null; break; }
	fi
	OWNER=$(readlink "$CKPT/.lock") || [ "$n" -lt 3 ] || die "cannot write to $CKPT"
	if [ -n "$OWNER" ] && owner_runs $OWNER; then
		[ "$n" -lt 30 ] || die "another instance of this input runs on $CKPT"
		sleep 1
	elif [ -n "$OWNER" ]; then
		[ "$(readlink "$CKPT/.lock")" = "$OWNER" ] && rm -f "$CKPT/.lock" "$CKPT/${OWNER##*/}"
	else
		sleep 1
	fi
	n=$((n + 1))
done
LEFT=
for f in $(grep -laF "$CKPT/" /proc/[0-9]*/cmdline 2>/dev/null); do
	p=${f#/proc/}; p=${p%/cmdline}
	ours "$p" || continue
	echo "tenx_pipe: stopping the engine $p left by an earlier start" >&2
	LEFT="$LEFT $p"
done
stop_engines $LEFT
for p in $LEFT; do
	n=0
	while ours "$p"; do
		[ "$n" -lt 30 ] || die "the engine $p left by an earlier start does not end"
		sleep 1; n=$((n + 1))
	done
done

# use <n>: takes up the source stanza <n>, whose state is in the folder $DIR. keep puts it back.
VARS="PID SINCE DELAY W R POS BLOCK HIST SAVED CLOSED CLOSED_SAVED STALE SENT"
use() {
	I=$1
	eval "NAME=\$NAME_$I FIELDS=\$FIELDS_$I READ=\$READ_$I TAKES=\$KIND_$I"
	for v in $VARS; do eval "$v=\$${v}_$I"; done
	DIR="$CKPT/$NAME"; SPOOL="$DIR/spool"
}
keep() { for v in $VARS; do eval "${v}_$I=\$$v"; done; }

# splunkd points its children at its own libraries and OpenSSL. The engine does not take them.
unset LD_LIBRARY_PATH OPENSSL_CONF OPENSSL_MODULES SSL_CERT_FILE LDAPCONF
export TENX_CONFIG="$ENGINE/config" TENX_MODULES="$ENGINE/modules" TENX_SYMBOLS_PATH="$ENGINE/symbols"
export TENX_DRAIN_TIMEOUT_MS=3000

# An engine writes its events to a spool, a file in its folder of the checkpoint directory, and
# this script copies them to stdout. While the forwarder has no working connection to an indexer
# the script copies nothing: what splunkd takes then is held in memory only, and a restart loses
# it.
# The script works from its variables, and the files are for the next start. A file that cannot be
# written, as on a full disk, is written later. Without it the next start sends more events again.
# In $CKPT/<stanza>/spool:
#   events, events.<n>  the spool; events is the piece the engine writes, number $W
#   sent                $HIST: "<uptime> <piece> <offset> ." after each copy
#   closed              "<splunkd> $CLOSED", a piece and an offset: the connection is down, and a
#                       new splunkd starts from this place, $REPLAY seconds before it was seen to
#                       be down
# In $CKPT:
#   .run                "<splunkd> <time it started> $KIND" of the last run, then $INDEXERS
LOGS="$SPLUNK/var/log/splunk"
PIECE=$((LIMIT / 8)); [ "$PIECE" -gt 16777216 ] && PIECE=16777216
# The events go to file descriptor 4, so that a copy can return its count on stdout.
exec 4>&1

PARENT=$PPID
SPLUNKD=$(cut -d' ' -f4 "/proc/$PARENT/stat" 2>/dev/null)
[ "$SPLUNKD" = 1 ] && SPLUNKD=
RUN="${SPLUNKD:-$PARENT}.$(cut -d' ' -f22 "/proc/${SPLUNKD:-$PARENT}/stat" 2>/dev/null)"

uptime() { read -r NOW _ < /proc/uptime; NOW=${NOW%.*}; }
# put <file> <text>: replaces the file as a whole, and fails when it cannot write all of the text
put() {
	{ printf '%s\n' "$2" > "$1.new" && [ "$(cat "$1.new"; echo .)" = "$2$NL." ] && mv -f "$1.new" "$1"; } 2>/dev/null
}
# mark <time>: the place in the spool where copying stood at that time
mark() { echo "$HIST" | awk -v t="$1" 'NR == 1 || $1 <= t { m = $2 " " $3 } END { print m }'; }
size() { if [ -e "$1" ]; then wc -c < "$1"; else echo 0; fi; }
piece() { if [ "$1" -lt "$W" ]; then echo "$SPOOL/events.$1"; else echo "$SPOOL/events"; fi; }
pieces() { ls "$SPOOL" | sed -n 's/^events\.\([0-9][0-9]*\)$/\1/p'; }

splunkd_log() { cat "$LOGS/splunkd.log.1" "$LOGS/splunkd.log" 2>/dev/null; }
# crashed <time>: whether the splunkd that started at this time ended without sending all it held.
# When its start is no longer in the log, its lines are those before the first start there.
crashed() {
	[ "$(splunkd_log | awk -v start="$1" '
		/ - Splunkd starting / {
			if (mine) { ok = clean && !forced; found = 1 }
			else if (!n && !found) ok = clean && !forced
			n++; clean = forced = 0
			mine = $1 "T" $2 == start
		}
		/ TcpOutputProc .*Forcing TcpOutputGroups to shutdown after timeout/ { forced = 1 }
		/ Shutdown +\[[^]]*\] - Shutdown complete in / || / loader +\[[^]]*\] - All pipelines finished/ { clean = 1 }
		END {
			if (mine || !n) ok = clean && !forced
			print ok ? "clean" : "crashed"
		}')" != clean ]
}

# resume: finds the place in the spool where copying goes on
resume() {
	HIST=$(awk 'NF == 4 && $4 == "." && ($1 $2 $3) !~ /[^0-9]/' "$SPOOL/sent" 2>/dev/null)
	CLOSED=; CLOSED_SAVED=; STALE=; T=; R=; POS=0
	[ -z "$HIST" ] || read -r T R POS _ <<EOT
${HIST##*"$NL"}
EOT
	if [ -s "$SPOOL/closed" ]; then
		read -r OLD MR MP < "$SPOOL/closed"
		if [ "$OLD" = "$RUN" ]; then CLOSED="$MR $MP"; CLOSED_SAVED=1; else R=$MR; POS=$MP; STALE=1; fi
	elif [ -n "$CRASHED" ] && [ -n "$R" ]; then
		read -r R POS <<EOT
$(mark $((T - REPLAY)))
EOT
	fi
	# A piece that is gone was sent, and copying goes on with the next one.
	read -r NEXT HIGH <<EOT
$(pieces | awk -v r="${R:-0}" '$1 + 0 >= r + 0 && (!n || $1 + 0 < n) { n = $1 + 0 } $1 + 0 > h { h = $1 + 0 } END { print n + 0, h + 0 }')
EOT
	W=$((HIGH + 1)); [ "${R:-0}" -gt "$W" ] && W=$R
	[ "$NEXT" -gt 0 ] || NEXT=$W
	[ "$NEXT" = "$R" ] || { R=$NEXT; POS=0; }
	[ "$POS" -le "$(size "$(piece "$R")")" ] || POS=0
	HIST="0 $R $POS ."
	save
}
# save: writes $HIST. The place an earlier splunkd left in `closed` has then been taken over.
save() {
	put "$SPOOL/sent" "$HIST" || { SAVED=; return 0; }
	SAVED=1
	[ -z "$STALE" ] || { rm -f "$SPOOL/closed"; STALE=; }
}
# save_run: writes .run once the places of all stanzas are saved
save_run() {
	NEW="$RUN $BEGAN $KIND$NL$INDEXERS"
	[ "$RUN_SAVED" = "$NEW" ] && return
	for s in $SOURCES; do eval "[ -n \"\$SAVED_$s\" ]" || return; done
	put "$CKPT/.run" "$NEW" && RUN_SAVED=$NEW
}

DEATHSIG=
setpriv --help 2>/dev/null | grep -q pdeathsig && DEATHSIG="setpriv --pdeathsig KILL"
# The engine also looks for its configuration in its working folder, so that is one only this
# input writes. Its temporary files go there too, and each start begins with none.
start_engine() {
	uptime; SINCE=$NOW
	cd "$DIR" || return
	rm -r tmp 2>/dev/null; mkdir tmp
	TENX_LOG_PATH="$DIR/log/" $DEATHSIG "$TENX" -Xmx1g -Djava.io.tmpdir="$DIR/tmp" \
		@run/input/forwarder/splunkUF @apps/receiver receiverOptimize true groupJoinLines false \
		varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 forwarderInputBytesLimit "$READ" \
		${FIELDS:+"@run/fields/$FIELDS.yaml"} splunkUFSettings "$DIR/engine.conf" >/dev/null 4>&- &
	PID=$!
}
# supervise: starts an engine that ended again after ten seconds, or after one where splunkd sends to
# its port, since splunkd tries again without a pause. The wait doubles, up to five minutes, while the
# engine ends within a minute of its start.
supervise() {
	kill -0 "$PID" 2>/dev/null && return
	uptime
	if [ -n "$PID" ]; then
		if [ $((NOW - SINCE)) -ge 60 ]; then DELAY=10; [ "$TAKES" != port ] || DELAY=1; else DELAY=$((DELAY * 2)); fi
		[ "$DELAY" -gt 300 ] && DELAY=300
		echo "tenx_pipe: [tenx_pipe://$NAME] the engine ended; it starts again in $DELAY seconds" >&2
		PID=; SINCE=$NOW
	elif [ $((NOW - SINCE)) -ge "$DELAY" ]; then
		start_engine
	fi
}

# A stop waits for the piece being copied, so that its place is recorded.
STOP=; DOWN=; ENDED=
trap 'STOP=1; ENDED=1' TERM INT HUP
trap 'STOP=1; DOWN=1' USR1

# KIND is tcp for a forwarder that sends to indexers over TCP, open for one that sends over HTTP or
# not at all, and empty while that is not known.
KIND=; INDEXERS=; DOWNS=; RUN_SAVED=; CRASHED=
BEGAN=$(splunkd_log | awk '/ - Splunkd starting / { t = $1 "T" $2 } END { print t == "" ? "-" : t }')
if [ -s "$CKPT/.run" ]; then
	read -r OLD T K < "$CKPT/.run"
	if [ "$OLD" = "$RUN" ]; then KIND=$K; INDEXERS=$(sed -n 2,\$p "$CKPT/.run"); elif crashed "$T"; then CRASHED=1; fi
fi

printf '<stream>\n'
for s in $SOURCES; do
	use "$s"
	mkdir -p "$SPOOL" "$DIR/log" || die "cannot create $SPOOL"
	SETTINGS=$(cat "$CONF/$NAME")
	[ "$(cat "$DIR/engine.conf" 2>/dev/null)" = "$SETTINGS" ] || put "$DIR/engine.conf" "$SETTINGS" ||
		die "cannot write $DIR/engine.conf"
	BLOCK=262144; DELAY=5; [ "$TAKES" != port ] || DELAY=1; PID=; SENT=
	resume
	[ "$TAKES" = left ] || start_engine
	STARTED="$STARTED $PID"
	keep
done
save_run
drop_conf
trap - EXIT
[ -n "$SOURCES" ] || echo "tenx_pipe: no stanza reads files and no props.conf names a rule tenx_compact, so no engine runs" >&2

# As splunkd sends SIGTERM to its inputs it closes its outputs, and it drops what an input
# writes from then on. It logs the shutdown first, so that line ends the copying. The script
# then waits for the SIGTERM, because splunkd starts an input that exits again.
SHUTDOWN='^[-0-9]+ [0-9:.]+ [-+0-9]+ [A-Z]+ +Shutdown +\[[0-9]+ Shutdown\] - Shutting down splunkd'
{ tail --pid=$$ -s 0.2 --max-unchanged-stats=1 -q -n 0 -F "$LOGS/splunkd.log" "$LOGS/splunkd_stderr.log" 2>/dev/null | {
	grep -q -m 1 -E "$SHUTDOWN|^[-0-9]+ [0-9:.]+ [-+0-9]+ Interrupt signal received" && kill -USR1 $$
}; } >/dev/null 4>&- &
# going_down: whether splunkd has logged its shutdown
going_down() {
	[ -n "$DOWN" ] || tail -c 200000 "$LOGS/splunkd.log" 2>/dev/null |
		grep -aE "$SHUTDOWN| - Splunkd starting " | tail -n 1 | grep -q 'Shutting down'
}

# known: finds KIND and the addresses of the indexers in the lines of splunkd.log since the last
# start of splunkd
known() {
	FOUND=$(if [ "$LOOP" -le 40 ] && [ "$KIND" != tcp ] || [ "$LOOP" -le 20 ]; then
		splunkd_log
	else
		tail -c 500000 "$LOGS/splunkd.log" 2>/dev/null
	fi | awk '
		/ - Splunkd starting / { start = 1; group = none = conn = 0 }
		/ TcpOutputProc .*tcpout group / { group = 1 }
		/ TcpOutputProc .*_isHttpOutConfigured=NOT_CONFIGURED/ { none = 1 }
		match($0, /Connected to idx=([0-9.]+|\[[0-9A-Fa-f:.]+(%[^]]*)?\]):[0-9]+/) {
			conn = 1; a[substr($0, RSTART + 17, RLENGTH - 17)] = 1
		}
		END {
			print conn || (group && none) ? "tcp" : start ? "open" : "none"
			for (k in a) print "known", k
		}')
	# splunkd sets up its output in its first seconds.
	case "$FOUND" in
	tcp*) KIND=tcp ;;
	open*) [ -n "$KIND" ] || [ "$LOOP" -le 20 ] || KIND=open ;;
	esac
	case "$FOUND" in
	*"$NL"*) INDEXERS=$(printf '%s\n%s\n' "$INDEXERS" "${FOUND#*"$NL"}" | awk 'NF && !seen[$0]++') ;;
	esac
}
# gate: sets G to open or closed, or to nothing when the connections could not be read
gate() {
	if [ "$KIND" != tcp ] || [ "$G" != open ]; then
		n=4; [ -z "$KIND" ] && [ "$LOOP" -gt 40 ] && n=20
		[ $((LOOP % n)) = 0 ] && known
	fi
	case "$KIND" in
	tcp)
		FOUND=$({ echo "$INDEXERS"; echo "$DOWNS"; cat /proc/net/tcp /proc/net/tcp6; } 2>/dev/null | awk -f "$BIN/tenx_gate.awk")
		G=${FOUND%%"$NL"*}
		case "$G" in
		open | closed) DOWNS=; case "$FOUND" in *"$NL"*) DOWNS=${FOUND#*"$NL"} ;; esac ;;
		*) G= ;;
		esac
		[ "$G" = closed ] || SHUT=
		[ "$G" = closed ] && {
			uptime
			[ $((NOW - ${SHUT:=$NOW})) -lt 120 ] ||
				say "no working connection to an indexer for $(((NOW - SHUT) / 60)) minutes; the events wait on disk. Indexers in splunkd.log:$(echo "$INDEXERS" | sed 's/^known//' | tr -d '\n')"
		}
		;;
	open) G=open ;;
	*)
		G=closed
		[ "$LOOP" -gt 20 ] && say "splunkd.log does not show where the forwarder sends; the events wait on disk"
		;;
	esac
}
# say <message>: at most once in ten minutes
SAID=
say() {
	uptime
	[ -z "$SAID" ] || [ $((NOW - SAID)) -ge 600 ] || return
	SAID=$NOW
	echo "tenx_pipe: $1" >&2
}
# hold: keeps the place in the spool from which a new splunkd starts while the gate is closed
hold() {
	if [ "$G" = closed ]; then
		[ -n "$CLOSED" ] || { uptime; CLOSED=$(mark $((NOW - REPLAY))); CLOSED_SAVED=; }
		[ -n "$CLOSED_SAVED" ] || { put "$SPOOL/closed" "$RUN $CLOSED" && CLOSED_SAVED=1 && STALE=; }
	elif [ "$G" = open ] && [ -z "$STOP" ] && [ -n "$CLOSED" ]; then
		[ -n "$STALE" ] || rm -f "$SPOOL/closed"
		CLOSED=; CLOSED_SAVED=
	fi
}
# finished: whether piece $R gets no more bytes, which is so once the engine writes a later one.
# At the limit of the spool there may be no events file until pieces are removed.
finished() { [ "$R" -lt $((W - 1)) ] || { [ "$R" -lt "$W" ] && [ "$(size "$SPOOL/events")" -gt 0 ]; }; }
# copy: one block of whole events from the spool to splunkd. Fails when there was none.
copy() {
	f=$(piece "$R"); n=$(size "$f"); EMPTY=
	if [ "$n" -le "$POS" ]; then
		[ "$R" -lt "$W" ] || EMPTY=1
		finished && [ "$(size "$f")" -le "$POS" ] || return 1
		R=$((R + 1)); POS=0
		return 0
	fi
	c=$(tail -c +$((POS + 1)) "$f" | head -c "$BLOCK" | LC_ALL=C awk -f "$BIN/tenx_send.awk" 2>&1 >&4)
	case "$c" in
	'' | *[!0-9]*)
		say "a copy to the forwarder failed and is tried again${c:+: $c}"
		return 1
		;;
	0)
		if [ $((n - POS)) -gt "$BLOCK" ]; then
			BLOCK=$((BLOCK * 4))
			return 0
		fi
		# A finished piece may end in an event that an engine killed while writing left cut.
		finished && [ "$(size "$f")" = "$n" ] || { EMPTY=1; return 1; }
		c=$((n - POS))
		;;
	*)
		# splunkd may have dropped this block, so the next start sends it again.
		going_down && { STOP=1; DOWN=1; return 1; }
		;;
	esac
	BLOCK=262144; POS=$((POS + c)); uptime
	HIST="$HIST$NL$NOW $R $POS ."
	[ -z "$SAVED" ] || { echo "$NOW $R $POS ." >> "$SPOOL/sent"; } 2>/dev/null || SAVED=
}
# tidy: starts a new piece when the current one is full, and removes pieces no longer needed
tidy() {
	[ "$(size "$SPOOL/events")" -gt "$PIECE" ] && mv "$SPOOL/events" "$SPOOL/events.$W" && W=$((W + 1))
	uptime
	KEPT=$(echo "$HIST" | awk -v t=$((NOW - REPLAY)) '
		$1 <= t { old = $0; next }
		{ if (old != "") print old; old = ""; print }
		END { if (old != "") print old }')
	[ -n "$KEPT" ] || return
	[ "$KEPT" = "$HIST" ] && [ -n "$SAVED" ] || { HIST=$KEPT; save; }
	read -r _ KEEP _ <<EOT
$HIST
EOT
	[ -n "$CLOSED" ] && KEEP=${CLOSED%% *}
	for f in $(pieces); do
		[ "$f" -lt "$KEEP" ] || continue
		# The next start numbers the pieces from the last one here, unless `sent` tells it.
		[ -z "$SAVED" ] && [ "$f" = $((W - 1)) ] && continue
		rm -f "$SPOOL/events.$f"
	done
}

# leave: removes the folder of a stanza that takes no more events, once splunkd has had all of them for
# $REPLAY seconds
leave() {
	uptime
	[ -n "$EMPTY" ] || { SENT=; return; }
	[ $((NOW - ${SENT:=$NOW})) -gt "$REPLAY" ] || return
	rm -r "$DIR" 2>/dev/null
	SOURCES=$(for s in $SOURCES; do [ "$s" = "$I" ] || printf ' %s' "$s"; done)
}

LOOP=0; G=; SHUT=
# splunkd's process runner can outlive splunkd for a few seconds, so the script also watches
# splunkd itself.
splunkd_runs() {
	[ "$(cut -d' ' -f4 /proc/$$/stat)" = "$PARENT" ] && { [ -z "$SPLUNKD" ] || kill -0 "$SPLUNKD" 2>/dev/null; }
}
# A signal ends the pause at once.
pause() { sleep 0.5 >/dev/null 4>&- & wait $!; }
while [ -z "$STOP" ] && splunkd_runs; do
	[ -z "$SOURCES" ] || gate
	more=
	for s in $SOURCES; do
		use "$s"
		hold
		EMPTY=
		[ "$G" = open ] && [ -z "$STOP" ] && copy && more=1
		{ [ $((LOOP % 20)) = 0 ] || [ "$(size "$SPOOL/events")" -gt "$PIECE" ]; } && tidy
		if [ "$TAKES" = left ]; then leave; elif [ -z "$STOP" ]; then supervise; fi
		keep
	done
	[ $((LOOP % 20)) = 0 ] && save_run
	LOOP=$((LOOP + 1))
	[ -n "$more" ] && continue
	pause
done

exec 2>/dev/null
# splunkd still sends events to a port as it shuts down, so that engine runs until the SIGTERM.
PIDS=; PORTS=
for s in $SOURCES; do
	use "$s"
	if [ "$TAKES" = port ]; then PORTS="$PORTS $PID"; else PIDS="$PIDS $PID"; fi
	[ -n "$SAVED" ] || save
done
stop_engines $PIDS
if [ -n "$DOWN" ]; then
	while [ -z "$ENDED" ] && splunkd_runs; do pause; done
	STOP=1
fi
stop_engines $PORTS
# With no source there is no state to keep.
[ -n "$SOURCES" ] || { rm -f "$CKPT/.lock" "$CKPT/$LOCK" "$CKPT/.run"; rmdir "$CKPT"; }
[ -n "$STOP" ]
