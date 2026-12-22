# Prints "open" when the forwarder has a working connection to an indexer, else "closed".
# Input: the indexer addresses splunkd has logged, one <IPv4>:<port> a line, the state this
# script wrote the last time, then /proc/net/tcp and /proc/net/tcp6. With no known address the
# answer is "open". Run with -v state=<file>, where it writes the new state.
# A connection is stuck while it sends data again unanswered or waits for a receiver that takes
# no more data. An address goes down when a connection to it is stuck. A connection that sends
# nothing looks sound after its indexer is gone, so an address that is down comes back only with
# a new connection, or when a stuck one moves again.
# State, a line for each connection to an address that is down: <address> <local address> <kind>,
# where kind is stuck, sound or, for one that was there and showed nothing, idle.

function hex(ip_port,    p, o) {
	split(ip_port, p, ":"); split(p[1], o, ".")
	return sprintf("%02X%02X%02X%02X:%04X", o[4], o[3], o[2], o[1], p[2])
}
FILENAME == ARGV[1] {
	if ($1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+$/) { known[hex($1)] = 1; n++ }
	next
}
FILENAME == ARGV[2] { down[$1] = 1; was[$1, $2] = $3; next }
$4 == "01" {
	a = $3
	sub(/^0000000000000000FFFF0000/, "", a)
	if (!(a in known)) next
	c++; addr[c] = a; from[c] = $2
	stuck[c] = $7 !~ /^0+$/ || $6 ~ /^04:/
	if (stuck[c]) bad[a] = 1
}
END {
	open = !n
	for (i = 1; i <= c; i++) {
		a = addr[i]; w = was[a, from[i]]
		if (stuck[i]) kind[i] = "stuck"
		else if ((a in down) ? w != "idle" : !(a in bad)) { kind[i] = "sound"; open = 1; sound[a] = 1 }
		else kind[i] = "idle"
	}
	printf "" > state
	for (i = 1; i <= c; i++) {
		a = addr[i]
		if ((a in bad) || ((a in down) && !(a in sound))) print a, from[i], kind[i] > state
	}
	print open ? "open" : "closed"
}
