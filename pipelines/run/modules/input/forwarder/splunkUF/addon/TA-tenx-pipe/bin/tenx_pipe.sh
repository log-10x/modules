#!/bin/sh
# Splunk modular input: splunkd starts this process and indexes the events it writes to stdout
# in Splunk's XML streaming format. One instance serves all stanzas.
# Reads the configuration splunkd sends on stdin, writes a Fluent Bit configuration to the
# checkpoint directory (the folder splunkd keeps for this input's state) and runs Fluent Bit.
# Fluent Bit tails the files of each source stanza, hands each line to that stanza's Receiver
# on 127.0.0.1 or a Unix socket, takes the compact events and template records back on
# 127.0.0.1, and writes them to stdout as <event> elements.
# This script stays as Fluent Bit's parent and stops it when splunkd stops the input or exits.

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

DEATHSIG=
setpriv --help 2>/dev/null | grep -q pdeathsig && DEATHSIG="setpriv --pdeathsig KILL"
printf '<stream>\n'
$DEATHSIG "$FLUENTBIT" -q -c "$CKPT/fluent-bit.conf" &
FB=$!
echo "$FB" > "$PIDFILE"

# Fluent Bit stops without a flush: what it still holds is sent again at the next start,
# where a flush into a closing pipe would count as delivered.
stop() {
	exec 2>/dev/null
	kill -KILL "$FB"
	rm -f "$PIDFILE"
	exit 0
}
trap stop TERM INT HUP

# As splunkd sends SIGTERM to its inputs it closes its outputs, and it drops what an input
# writes from then on. It logs the shutdown first, so that line stops Fluent Bit.
LOGS="${SPLUNK_HOME:-$BIN/../../../..}/var/log/splunk"
tail --pid=$$ -q -n 0 -F "$LOGS/splunkd.log" "$LOGS/splunkd_stderr.log" 2>/dev/null | {
	grep -q -m 1 -E '^[-0-9]+ [0-9:.]+ [-+0-9]+ ([A-Z]+ +Shutdown +\[[0-9]+ Shutdown\] - Shutting down splunkd|Interrupt signal received)' && kill -TERM $$
} >/dev/null &

# splunkd's process runner can outlive splunkd for a few seconds, so the script also watches
# splunkd itself and stops Fluent Bit as soon as splunkd is gone.
PARENT=$PPID
SPLUNKD=$(cut -d' ' -f4 "/proc/$PARENT/stat" 2>/dev/null)
[ "$SPLUNKD" = 1 ] && SPLUNKD=
while kill -0 "$FB" 2>/dev/null; do
	[ "$(cut -d' ' -f4 /proc/$$/stat)" = "$PARENT" ] || stop
	[ -z "$SPLUNKD" ] || kill -0 "$SPLUNKD" 2>/dev/null || stop
	# A signal ends the wait at once.
	sleep 0.2 >/dev/null &
	wait $!
done
rm -f "$PIDFILE"
wait "$FB"
