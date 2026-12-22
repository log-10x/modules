# Prints "open" when the forwarder has a working connection to an indexer, else "closed".
# Input: the indexer addresses splunkd has logged, one <IPv4>:<port> a line, then
# /proc/net/tcp and /proc/net/tcp6. With no known address the answer is "open".
# An address works when it has an established connection and none of its connections is
# sending data again unanswered or waits for a receiver that takes no more data.

function hex(ip_port,    p, o) {
	split(ip_port, p, ":"); split(p[1], o, ".")
	return sprintf("%02X%02X%02X%02X:%04X", o[4], o[3], o[2], o[1], p[2])
}
FNR == 1 { file++ }
file == 1 && /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+$/ { known[hex($1)] = 1; n++; next }
$4 == "01" {
	a = $3
	sub(/^0000000000000000FFFF0000/, "", a)
	if (!(a in known)) next
	up[a] = 1
	if ($7 !~ /^0+$/ || $6 ~ /^04:/) stuck[a] = 1
}
END {
	open = !n
	for (a in up) if (!(a in stuck)) open = 1
	print open ? "open" : "closed"
}
