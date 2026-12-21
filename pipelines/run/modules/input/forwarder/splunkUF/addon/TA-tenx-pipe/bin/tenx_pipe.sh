#!/bin/sh
# Splunk modular input in XML streaming mode, one instance for all stanzas.
# Reads the configuration splunkd sends on stdin, writes a Fluent Bit configuration to the
# checkpoint directory and replaces itself with Fluent Bit. Fluent Bit tails the files of each
# source stanza, hands each line to that stanza's Receiver on 127.0.0.1, takes the compact
# events and template records back on 127.0.0.1, and writes them to stdout as <event> elements.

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

CONF=$(mktemp) || exit 1
trap 'rm -f "$CONF" "$CONF.fb"' EXIT
awk -v bin="$BIN" -v conf="$CONF" -f "$BIN/tenx_pipe.awk" || exit 1
. "$CONF"

mkdir -p "$CKPT" || exit 1
mv "$CONF.fb" "$CKPT/fluent-bit.conf" || exit 1
if [ ! -x "$FLUENTBIT" ]; then
	echo "tenx_pipe: Fluent Bit not found at $FLUENTBIT; set fluentbit in [tenx_pipe://templates]" >&2
	exit 1
fi
rm -f "$CONF"
trap - EXIT
# splunkd points its children at its own libraries and OpenSSL; Fluent Bit uses the host's.
unset LD_LIBRARY_PATH OPENSSL_CONF OPENSSL_MODULES SSL_CERT_FILE LDAPCONF
printf '<stream>\n'
exec "$FLUENTBIT" -q -c "$CKPT/fluent-bit.conf"
