#!/bin/sh
# Splunk modular input: splunkd starts this process and indexes the events it writes to stdout
# in Splunk's XML streaming format. One instance serves all stanzas.
# Reads the configuration splunkd sends on stdin, writes the engine's settings to the checkpoint
# directory (the folder splunkd keeps for this input's state) and runs one Log10x engine for each
# source stanza. An engine tails the files of its stanza, compacts each event and writes the
# compact events and template records as <event> elements to a spool on disk. This script copies
# the spools to stdout. It stays as the engines' parent, starts an engine that ended again, and
# stops them when splunkd stops the input or exits.

BIN=$(cd "$(dirname "$0")" && pwd)

case "${1:-}" in
--scheme)
	cat <<'EOF'
<scheme>
    <title>Log10x compact events</title>
    <description>Tails files, compacts each event with the Log10x engine and indexes the compact events.</description>
    <use_external_validation>false</use_external_validation>
    <use_single_instance>true</use_single_instance>
    <streaming_mode>xml</streaming_mode>
    <endpoint>
        <args>
            <arg name="path">
                <title>File path or glob</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="format">
                <title>text, or rfs for the files of an ingest actions file destination</title>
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

CONF=$(mktemp -d) || exit 1
trap 'rm -rf "$CONF"' EXIT
awk -v home="${BIN%/*}" -v out="$CONF" -f "$BIN/tenx_pipe.awk" || exit 1
. "$CONF/.shell"
if [ ! -x "$ENGINE/tenx" ]; then
	echo "tenx_pipe: no executable tenx in $ENGINE; set engine in [tenx_pipe://templates]" >&2
	exit 1
fi

# use <n>: takes up the source stanza <n>, whose state is in the folder $DIR. keep puts it back.
use() {
	I=$1
	eval "NAME=\$NAME_$I FIELDS=\$FIELDS_$I PID=\$PID_$I SINCE=\$SINCE_$I DELAY=\$DELAY_$I W=\$W_$I R=\$R_$I POS=\$POS_$I BLOCK=\$BLOCK_$I"
	DIR="$CKPT/$NAME"; SPOOL="$DIR/spool"
}
keep() { eval "PID_$I=\$PID SINCE_$I=\$SINCE DELAY_$I=\$DELAY W_$I=\$W R_$I=\$R POS_$I=\$POS BLOCK_$I=\$BLOCK"; }

# stop_engines <pid>...: SIGTERM lets an engine write the lines it has read. They then have five
# seconds together.
stop_engines() {
	[ $# -gt 0 ] || return 0
	kill -TERM "$@" 2>/dev/null
	n=0
	for p in "$@"; do
		while [ "$n" -lt 25 ] && kill -0 "$p" 2>/dev/null; do sleep 0.2; n=$((n + 1)); done
	done
	kill -KILL "$@" 2>/dev/null
}

# An engine left by an earlier start reads the same files and writes to the same spool.
LEFT=
for f in "$CKPT"/*/engine.pid; do
	[ -s "$f" ] || continue
	old=$(cat "$f")
	if tr '\0' ' ' < "/proc/$old/cmdline" 2>/dev/null | grep -qF "splunkUFSettings $CKPT/"; then
		echo "tenx_pipe: stopping the engine $old left by an earlier start" >&2
		LEFT="$LEFT $old"
	fi
	rm -f "$f"
done
stop_engines $LEFT
for old in $LEFT; do
	while kill -0 "$old" 2>/dev/null; do sleep 1; done
done

# splunkd points its children at its own libraries and OpenSSL. The engine does not take them.
unset LD_LIBRARY_PATH OPENSSL_CONF OPENSSL_MODULES SSL_CERT_FILE LDAPCONF
export TENX_CONFIG="$ENGINE/config" TENX_MODULES="$ENGINE/modules" TENX_SYMBOLS_PATH="$ENGINE/symbols"
export TENX_DRAIN_TIMEOUT_MS=3000

# An engine writes its events to a spool, a file in its folder of the checkpoint directory, and
# this script copies them to stdout. While the forwarder has no working connection to an indexer
# the script copies nothing: what splunkd takes then is held in memory only, and a restart loses
# it.
# State, in $CKPT/<stanza>/spool:
#   events, events.<n>  the spool; events is the piece the engine writes, number $W
#   seq                 $W
#   sent                "<uptime> <piece> <offset>" after each copy
#   closed              "<splunkd> <piece> <offset>": the connection is down, and a new splunkd
#                       starts from this place, $REPLAY seconds before it was seen to be down
# and in $CKPT: .indexers and .down, the indexer addresses and the state of tenx_gate.awk.
LOGS="${SPLUNK_HOME:-$BIN/../../../..}/var/log/splunk"
PIECE=$((LIMIT / 8)); [ "$PIECE" -gt 16777216 ] && PIECE=16777216

PARENT=$PPID
SPLUNKD=$(cut -d' ' -f4 "/proc/$PARENT/stat" 2>/dev/null)
[ "$SPLUNKD" = 1 ] && SPLUNKD=
RUN="${SPLUNKD:-$PARENT}.$(cut -d' ' -f22 "/proc/${SPLUNKD:-$PARENT}/stat" 2>/dev/null)"

uptime() { read -r NOW _ < /proc/uptime; NOW=${NOW%.*}; }
# mark <time>: the place in the spool where copying stood at that time
mark() { awk -v t="$1" 'NR == 1 || $1 <= t { m = $2 " " $3 } END { print m }' "$SPOOL/sent"; }
size() { if [ -e "$1" ]; then wc -c < "$1"; else echo 0; fi; }
piece() { if [ "$1" -lt "$W" ]; then echo "$SPOOL/events.$1"; else echo "$SPOOL/events"; fi; }

# The start of the last stop splunkd logged, when splunkd then gave up on events it still held.
forced_stop() {
	cat "$LOGS/splunkd.log.1" "$LOGS/splunkd.log" 2>/dev/null | tail -n 20000 | awk '
		/ Shutdown \[.*\] - Shutting down splunkd/ { stop = $1 "T" $2; forced = 0; starts = 0 }
		/ - Splunkd starting / { starts++ }
		/ TcpOutputProc .*Forcing TcpOutputGroups to shutdown after timeout/ { forced = 1 }
		END { if (forced && starts < 2) print stop }'
}

# resume: finds the place in the spool where copying goes on
resume() {
	W=1; [ -s "$SPOOL/seq" ] && read -r W < "$SPOOL/seq"
	[ -e "$SPOOL/events.$W" ] && W=$((W + 1))
	R=$W; POS=0
	if [ -s "$SPOOL/sent" ]; then
		read -r T R POS <<EOT
$(tail -n 1 "$SPOOL/sent")
EOT
		FSEEN=; [ -s "$SPOOL/forced" ] && read -r FSEEN < "$SPOOL/forced"
		if [ -s "$SPOOL/closed" ]; then
			read -r OLD MR MP < "$SPOOL/closed"
			[ "$OLD" = "$RUN" ] || { R=$MR; POS=$MP; rm -f "$SPOOL/closed"; }
		elif [ -n "$F" ] && [ "$F" != "$FSEEN" ]; then
			read -r R POS <<EOT
$(mark $((T - REPLAY)))
EOT
		fi
		[ -n "$F" ] && echo "$F" > "$SPOOL/forced"
	fi
	[ -e "$(piece "$R")" ] || { [ "$R" -ge "$W" ] || POS=0; }
	echo "0 $R $POS" > "$SPOOL/sent.new" && mv "$SPOOL/sent.new" "$SPOOL/sent"
	echo "$W" > "$SPOOL/seq"
}

DEATHSIG=
setpriv --help 2>/dev/null | grep -q pdeathsig && DEATHSIG="setpriv --pdeathsig KILL"
# The engine also looks for its configuration in its working folder, so that is one only this
# input writes.
start_engine() {
	uptime; SINCE=$NOW
	cd "$DIR" || return
	TENX_LOG_PATH="$DIR/log/" $DEATHSIG "$ENGINE/tenx" -Xmx1g \
		@run/input/forwarder/splunkUF @apps/receiver receiverOptimize true groupJoinLines false \
		varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 \
		${FIELDS:+"@run/fields/$FIELDS.yaml"} splunkUFSettings "$DIR/engine.conf" >/dev/null &
	PID=$!
	echo "$PID" > "$DIR/engine.pid"
}
# supervise: starts an engine that ended again after ten seconds. The wait doubles, up to five
# minutes, while the engine ends within a minute of its start.
supervise() {
	kill -0 "$PID" 2>/dev/null && return
	uptime
	if [ -n "$PID" ]; then
		if [ $((NOW - SINCE)) -ge 60 ]; then DELAY=10; else DELAY=$((DELAY * 2)); fi
		[ "$DELAY" -gt 300 ] && DELAY=300
		echo "tenx_pipe: [tenx_pipe://$NAME] the engine ended; it starts again in $DELAY seconds" >&2
		PID=; SINCE=$NOW
	elif [ $((NOW - SINCE)) -ge "$DELAY" ]; then
		start_engine
	fi
}

printf '<stream>\n'
F=$(forced_stop)
for s in $SOURCES; do
	use "$s"
	mkdir -p "$SPOOL" "$DIR/log" && mv "$CONF/$NAME" "$DIR/engine.conf" || exit 1
	BLOCK=262144; DELAY=5
	resume
	start_engine
	keep
done
rm -rf "$CONF"
trap - EXIT

# A stop waits for the piece being copied, so that its place is recorded.
STOP=; DOWN=; ENDED=
trap 'STOP=1; ENDED=1' TERM INT HUP
trap 'STOP=1; DOWN=1' USR1

# As splunkd sends SIGTERM to its inputs it closes its outputs, and it drops what an input
# writes from then on. It logs the shutdown first, so that line ends the copying. The script
# then waits for the SIGTERM, because splunkd starts an input that exits again.
tail --pid=$$ -s 0.2 --max-unchanged-stats=1 -q -n 0 -F "$LOGS/splunkd.log" "$LOGS/splunkd_stderr.log" 2>/dev/null | {
	grep -q -m 1 -E '^[-0-9]+ [0-9:.]+ [-+0-9]+ ([A-Z]+ +Shutdown +\[[0-9]+ Shutdown\] - Shutting down splunkd|Interrupt signal received)' && kill -USR1 $$
} >/dev/null &

# The addresses of the indexers, from the connections splunkd has logged. The file is empty when
# this splunkd has not set up its output to indexers, as on a forwarder that sends over HTTP. It
# holds 0.0.0.0:0, an address no connection has, until the first connection to an indexer.
known() {
	{ if [ "$LOOP" -le 20 ]; then
		cat "$LOGS/splunkd.log.1" "$LOGS/splunkd.log"
	else
		sed 's/^/Connected to idx=/' "$CKPT/.indexers"; tail -c 500000 "$LOGS/splunkd.log"
	fi; } 2>/dev/null | awk '
		/ - Splunkd starting / { tcp = 0; none = 0 }
		/ TcpOutputProc .*tcpout group / { tcp = 1 }
		/ TcpOutputProc .*_isHttpOutConfigured=NOT_CONFIGURED/ { none = 1 }
		/^Connected to idx=0\.0\.0\.0:0$/ { tcp = 1; none = 1; next }
		/Connected to idx=/ { some = 1 }
		/Connected to idx=[0-9.]+:[0-9]+/ {
			tcp = 1; match($0, /idx=[0-9.]+:[0-9]+/); a[substr($0, RSTART + 4, RLENGTH - 4)] = 1
		}
		END {
			if (tcp) for (k in a) print k
			if (tcp && none && !some) print "0.0.0.0:0"
		}' > "$CKPT/.indexers.new"
	mv "$CKPT/.indexers.new" "$CKPT/.indexers"
}
gate() {
	{ [ "$G" = closed ] || [ ! -s "$CKPT/.indexers" ]; } && [ $((LOOP % 4)) = 0 ] && known
	G=$(cat /proc/net/tcp /proc/net/tcp6 2>/dev/null |
		awk -v state="$CKPT/.down.new" -f "$BIN/tenx_gate.awk" "$CKPT/.indexers" "$CKPT/.down" -)
	mv "$CKPT/.down.new" "$CKPT/.down"
	# splunkd sets up its output in its first seconds.
	[ -s "$CKPT/.indexers" ] || [ "$LOOP" -gt 20 ] || G=closed
}
# hold: keeps the place in the spool from which a new splunkd starts while the gate is closed
hold() {
	if [ "$G" = closed ]; then
		[ -e "$SPOOL/closed" ] || { uptime; echo "$RUN $(mark $((NOW - REPLAY)))" > "$SPOOL/closed"; }
	elif [ "$G" = open ] && [ -z "$STOP" ]; then
		rm -f "$SPOOL/closed"
	fi
}
# finished: whether piece $R gets no more bytes, which is so once the engine writes a later one.
# At the limit of the spool there may be no events file until pieces are removed.
finished() { [ "$R" -lt $((W - 1)) ] || { [ "$R" -lt "$W" ] && [ "$(size "$SPOOL/events")" -gt 0 ]; }; }
# copy: one block of whole events from the spool to splunkd. Fails when there was none.
copy() {
	f=$(piece "$R"); n=$(size "$f")
	if [ "$n" -le "$POS" ]; then
		finished && [ "$(size "$f")" -le "$POS" ] || return 1
		R=$((R + 1)); POS=0
		return 0
	fi
	rm -f "$SPOOL/count"
	tail -c +$((POS + 1)) "$f" | head -c "$BLOCK" | LC_ALL=C awk -v count="$SPOOL/count" -f "$BIN/tenx_send.awk"
	c=0; [ -s "$SPOOL/count" ] && read -r c < "$SPOOL/count"
	if [ "$c" = 0 ]; then
		if [ $((n - POS)) -gt "$BLOCK" ]; then
			BLOCK=$((BLOCK * 4))
			return 0
		fi
		# A finished piece may end in an event that an engine killed while writing left cut.
		finished && [ -s "$SPOOL/count" ] && [ "$(size "$f")" = "$n" ] || return 1
		c=$((n - POS))
	fi
	BLOCK=262144; POS=$((POS + c)); uptime
	echo "$NOW $R $POS" >> "$SPOOL/sent"
}
# tidy: starts a new piece when the current one is full, and removes pieces no longer needed
tidy() {
	if [ "$(size "$SPOOL/events")" -gt "$PIECE" ]; then
		mv "$SPOOL/events" "$SPOOL/events.$W"; W=$((W + 1)); echo "$W" > "$SPOOL/seq"
	fi
	uptime
	awk -v t=$((NOW - REPLAY)) '$1 <= t { old = $0; next } { if (old != "") print old; old = ""; print }
		END { if (old != "") print old }' "$SPOOL/sent" > "$SPOOL/sent.new" && mv "$SPOOL/sent.new" "$SPOOL/sent"
	read -r _ KEEP _ < "$SPOOL/sent"
	[ -s "$SPOOL/closed" ] && read -r _ KEEP _ < "$SPOOL/closed"
	for f in $(ls "$SPOOL" | sed -n 's/^events\.//p'); do
		[ "$f" -lt "$KEEP" ] && rm -f "$SPOOL/events.$f"
	done
}

LOOP=0; G=; : > "$CKPT/.indexers"; : > "$CKPT/.down"
# splunkd's process runner can outlive splunkd for a few seconds, so the script also watches
# splunkd itself.
splunkd_runs() {
	[ "$(cut -d' ' -f4 /proc/$$/stat)" = "$PARENT" ] && { [ -z "$SPLUNKD" ] || kill -0 "$SPLUNKD" 2>/dev/null; }
}
# A signal ends the pause at once.
pause() { sleep 0.5 >/dev/null & wait $!; }
while [ -z "$STOP" ] && splunkd_runs; do
	gate
	more=
	for s in $SOURCES; do
		use "$s"
		hold
		[ "$G" = open ] && [ -z "$STOP" ] && copy && more=1
		{ [ $((LOOP % 20)) = 0 ] || [ "$(size "$SPOOL/events")" -gt "$PIECE" ]; } && tidy
		[ -z "$STOP" ] && supervise
		keep
	done
	LOOP=$((LOOP + 1))
	[ -n "$more" ] && continue
	pause
done

exec 2>/dev/null
PIDS=
for s in $SOURCES; do use "$s"; PIDS="$PIDS $PID"; done
stop_engines $PIDS
rm -f "$CKPT"/*/engine.pid
if [ -n "$DOWN" ]; then
	while [ -z "$ENDED" ] && splunkd_runs; do pause; done
	STOP=1
fi
[ -n "$STOP" ]
