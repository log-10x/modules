#!/bin/sh
# Splunk modular input: splunkd starts this process and indexes the events it writes to stdout
# in Splunk's XML streaming format. One instance serves all stanzas.
# Reads the configuration splunkd sends on stdin, writes a Fluent Bit configuration to the
# checkpoint directory (the folder splunkd keeps for this input's state) and runs Fluent Bit.
# Fluent Bit tails the files of each source stanza, hands each line to that stanza's Receiver
# on 127.0.0.1 or a Unix socket, takes the compact events and template records back on
# 127.0.0.1, and writes them as <event> elements to a spool on disk, which this script copies
# to stdout. It stays as Fluent Bit's parent and stops it when splunkd stops the input or exits.

BIN=$(cd "$(dirname "$0")" && pwd)

case "${1:-}" in
--scheme)
	cat <<'EOF'
<scheme>
    <title>Log10x compact events</title>
    <description>Tails files, compacts each line with a Log10x Receiver on this host and indexes the compact events.</description>
    <use_external_validation>false</use_external_validation>
    <use_single_instance>true</use_single_instance>
    <streaming_mode>xml</streaming_mode>
    <endpoint>
        <args>
            <arg name="path">
                <title>File path or glob</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="receiver">
                <title>Port of the Receiver on 127.0.0.1, or its Unix socket</title>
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
                <title>Most each buffer on disk may hold</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="replay">
                <title>Seconds of events sent again after a restart without a connection to an indexer</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="port">
                <title>Port on 127.0.0.1 where the Receivers return records</title>
                <required_on_create>false</required_on_create>
            </arg>
            <arg name="fluentbit">
                <title>Fluent Bit executable</title>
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

# The script is killed when its parent, splunkd's process runner, exits, and Fluent Bit with it.
if [ -z "${TENX_PIPE_PDEATHSIG:-}" ] && setpriv --help 2>/dev/null | grep -q pdeathsig; then
	export TENX_PIPE_PDEATHSIG=1
	exec setpriv --pdeathsig KILL /bin/sh "$0" "$@"
fi

CONF=$(mktemp) || exit 1
trap 'rm -f "$CONF" "$CONF.fb"' EXIT
awk -v bin="$BIN" -v conf="$CONF" -f "$BIN/tenx_pipe.awk" || exit 1
. "$CONF"
mv "$CONF.fb" "$CKPT/fluent-bit.conf" || exit 1
rm -f "$CONF"
trap - EXIT
if [ ! -x "$FLUENTBIT" ]; then
	echo "tenx_pipe: Fluent Bit not found at $FLUENTBIT; set fluentbit in [tenx_pipe://templates]" >&2
	exit 1
fi

# A Fluent Bit left by an earlier start holds the port and the file positions. It is killed
# without a flush, so the records it holds are sent again by the new one.
PIDFILE="$CKPT/fluent-bit.pid"
if [ -s "$PIDFILE" ]; then
	old=$(cat "$PIDFILE")
	if tr '\0' ' ' < "/proc/$old/cmdline" 2>/dev/null | grep -qF "$CKPT/fluent-bit.conf"; then
		echo "tenx_pipe: stopping Fluent Bit $old left by an earlier start" >&2
		kill -KILL "$old" 2>/dev/null
		while kill -0 "$old" 2>/dev/null; do sleep 1; done
	fi
fi

# splunkd points its children at its own libraries and OpenSSL; Fluent Bit uses the host's.
unset LD_LIBRARY_PATH OPENSSL_CONF OPENSSL_MODULES SSL_CERT_FILE LDAPCONF

# Fluent Bit writes the events to the spool, a file in the checkpoint directory, and this script
# copies them to stdout. While the forwarder has no working connection to an indexer the script
# copies nothing: what splunkd takes then is held in memory only, and a restart loses it.
# State, all in $CKPT/spool:
#   events, events.<n>  the spool; events is the piece Fluent Bit writes, number $W
#   seq                 $W
#   sent                "<uptime> <piece> <offset>" after each copy
#   closed              "<splunkd> <piece> <offset>": the connection is down, and a new splunkd
#                       starts from this place, $REPLAY seconds before it was seen to be down
#   indexers, down      the indexer addresses, and the state of tenx_gate.awk
LOGS="${SPLUNK_HOME:-$BIN/../../../..}/var/log/splunk"
SPOOL="$CKPT/spool"
mkdir -p "$SPOOL" || exit 1
PIECE=$((LIMIT / 8)); [ "$PIECE" -gt 16777216 ] && PIECE=16777216
W=1; [ -s "$SPOOL/seq" ] && read -r W < "$SPOOL/seq"
[ -e "$SPOOL/events.$W" ] && W=$((W + 1))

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

R=$W; POS=0
if [ -s "$SPOOL/sent" ]; then
	read -r T R POS <<EOT
$(tail -n 1 "$SPOOL/sent")
EOT
	F=$(forced_stop); FSEEN=; [ -s "$SPOOL/forced" ] && read -r FSEEN < "$SPOOL/forced"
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

DEATHSIG=
setpriv --help 2>/dev/null | grep -q pdeathsig && DEATHSIG="setpriv --pdeathsig KILL"
printf '<stream>\n'
$DEATHSIG "$FLUENTBIT" -q -c "$CKPT/fluent-bit.conf" >/dev/null &
FB=$!
echo "$FB" > "$PIDFILE"

# A stop waits for the piece being copied, so that its place is recorded.
STOP=; DOWN=
trap 'STOP=1' TERM INT HUP
trap 'STOP=1; DOWN=1' USR1

# As splunkd sends SIGTERM to its inputs it closes its outputs, and it drops what an input
# writes from then on. It logs the shutdown first, so that line ends the copying. The script
# then waits for the SIGTERM, because splunkd starts an input that exits again.
tail --pid=$$ -s 0.2 --max-unchanged-stats=1 -q -n 0 -F "$LOGS/splunkd.log" "$LOGS/splunkd_stderr.log" 2>/dev/null | {
	grep -q -m 1 -E '^[-0-9]+ [0-9:.]+ [-+0-9]+ ([A-Z]+ +Shutdown +\[[0-9]+ Shutdown\] - Shutting down splunkd|Interrupt signal received)' && kill -USR1 $$
} >/dev/null &

# The addresses of the indexers, from the connections splunkd has logged. The file is empty when
# this splunkd has not set up its output to indexers, as on a forwarder that sends over HTTP.
known() {
	{ if [ "$LOOP" -le 20 ]; then
		cat "$LOGS/splunkd.log.1" "$LOGS/splunkd.log"
	else
		sed 's/^/Connected to idx=/' "$SPOOL/indexers"; tail -c 500000 "$LOGS/splunkd.log"
	fi; } 2>/dev/null | awk '
		/ - Splunkd starting / { tcp = 0 }
		/ TcpOutputProc .*tcpout group / { tcp = 1 }
		/Connected to idx=[0-9.]+:[0-9]+/ {
			tcp = 1; match($0, /idx=[0-9.]+:[0-9]+/); a[substr($0, RSTART + 4, RLENGTH - 4)] = 1
		}
		END { if (tcp) for (k in a) print k }' > "$SPOOL/indexers.new"
	mv "$SPOOL/indexers.new" "$SPOOL/indexers"
}
gate() {
	{ [ "$G" = closed ] || [ ! -s "$SPOOL/indexers" ]; } && [ $((LOOP % 4)) = 0 ] && known
	G=$(cat /proc/net/tcp /proc/net/tcp6 2>/dev/null |
		awk -v state="$SPOOL/down.new" -f "$BIN/tenx_gate.awk" "$SPOOL/indexers" "$SPOOL/down" -)
	mv "$SPOOL/down.new" "$SPOOL/down"
	# splunkd sets up its output in its first seconds.
	[ -s "$SPOOL/indexers" ] || [ "$LOOP" -gt 20 ] || G=closed
	if [ "$G" = closed ]; then
		[ -e "$SPOOL/closed" ] || { uptime; echo "$RUN $(mark $((NOW - REPLAY)))" > "$SPOOL/closed"; }
	elif [ "$G" = open ] && [ -z "$STOP" ]; then
		rm -f "$SPOOL/closed"
	fi
}
# copy: one block of whole events from the spool to splunkd. Fails when there was none.
BLOCK=262144
copy() {
	f=$(piece "$R"); n=$(size "$f")
	if [ "$n" -le "$POS" ]; then
		[ "$R" -lt "$W" ] && [ "$(size "$SPOOL/events")" -gt 0 ] && [ "$(size "$f")" -le "$POS" ] || return 1
		R=$((R + 1)); POS=0
		return 0
	fi
	rm -f "$SPOOL/count"
	tail -c +$((POS + 1)) "$f" | head -c "$BLOCK" | LC_ALL=C awk -v count="$SPOOL/count" -f "$BIN/tenx_send.awk"
	c=0; [ -s "$SPOOL/count" ] && read -r c < "$SPOOL/count"
	if [ "$c" = 0 ]; then
		[ $((n - POS)) -gt "$BLOCK" ] || return 1
		BLOCK=$((BLOCK * 4))
		return 0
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
	total=$(size "$SPOOL/events")
	for f in $(ls "$SPOOL" | sed -n 's/^events\.//p' | sort -rn); do
		n=$(size "$SPOOL/events.$f")
		if [ "$f" -lt "$KEEP" ]; then rm -f "$SPOOL/events.$f"; continue; fi
		total=$((total + n))
		[ "$total" -gt "$LIMIT" ] || continue
		rm -f "$SPOOL/events.$f"
		[ "$f" -lt "$R" ] && continue
		[ "$f" = "$R" ] && n=$((n - POS))
		[ "$n" -gt 0 ] && echo "tenx_pipe: dropped the oldest $n bytes of the spool to stay under buffer_limit" >&2
		[ "$f" -ge "$DROP" ] && DROP=$((f + 1))
	done
	if [ "$DROP" -gt "$R" ]; then
		R=$DROP; POS=0
		echo "$NOW $R 0" > "$SPOOL/sent"
		[ -s "$SPOOL/closed" ] && echo "$RUN $R 0" > "$SPOOL/closed"
	fi
}

DROP=0; LOOP=0; G=; : > "$SPOOL/indexers"; : > "$SPOOL/down"
# splunkd's process runner can outlive splunkd for a few seconds, so the script also watches
# splunkd itself.
splunkd_runs() {
	[ "$(cut -d' ' -f4 /proc/$$/stat)" = "$PARENT" ] && { [ -z "$SPLUNKD" ] || kill -0 "$SPLUNKD" 2>/dev/null; }
}
# A signal ends the pause at once.
pause() { sleep 0.5 >/dev/null & wait $!; }
while [ -z "$STOP" ] && kill -0 "$FB" 2>/dev/null && splunkd_runs; do
	gate
	[ "$G" = open ] && [ -z "$STOP" ] && copy && more=1 || more=
	{ [ $((LOOP % 20)) = 0 ] || [ "$(size "$SPOOL/events")" -gt "$PIECE" ]; } && tidy
	LOOP=$((LOOP + 1))
	[ -n "$more" ] && continue
	pause
done

# What Fluent Bit still holds it sends again at the next start.
exec 2>/dev/null
kill -KILL "$FB"
rm -f "$PIDFILE"
if [ -n "$DOWN" ]; then
	STOP=
	while [ -z "$STOP" ] && splunkd_runs; do pause; done
	STOP=1
fi
[ -n "$STOP" ]
