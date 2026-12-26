# Prints "open" when the forwarder has a working connection to an indexer, else "closed", and then
# the state to pass to the next call.
# Input: a line "known <address>:<port>" for each indexer splunkd has connected to, with an IPv6
# address in brackets, the state the last call printed, then /proc/net/tcp and /proc/net/tcp6.
# With no known address the answer is "closed".
# A connection is stuck while it sends data again unanswered or waits for a receiver that takes
# no more data. An address goes down when a connection to it is stuck. A connection that sends
# nothing looks sound after its indexer is gone, so an address that is down comes back only with
# a new connection, or when a stuck one moves again.
# State, a line for each connection to an address that is down:
# down <address> <local address> <kind>, where kind is stuck, sound or, for one that was there and
# showed nothing, idle.

# The kernel prints each 32 bits of an address with the lowest byte first.
function hex4(ip,    o) {
	split(ip, o, ".")
	return sprintf("%02X%02X%02X%02X", o[4], o[3], o[2], o[1])
}
function hex6(ip,    i, k, n, m, h, w, o, all, out) {
	sub(/%.*/, "", ip); ip = toupper(ip)
	if (match(ip, /[0-9]+\.[0-9.]+$/)) {
		split(substr(ip, RSTART), o, ".")
		ip = substr(ip, 1, RSTART - 1) sprintf("%02X%02X:%02X%02X", o[1], o[2], o[3], o[4])
	}
	i = index(ip, "::")
	if (i) {
		n = i > 1 ? split(substr(ip, 1, i - 1), h, ":") : 0
		m = length(ip) > i + 1 ? split(substr(ip, i + 2), w, ":") : 0
		for (k = n + 1; k <= 8 - m; k++) h[k] = "0"
		for (k = 1; k <= m; k++) h[8 - m + k] = w[k]
	} else split(ip, h, ":")
	for (k = 1; k <= 8; k++) all = all substr("0000" h[k], length(h[k]) + 1)
	for (k = 1; k <= 32; k += 8)
		out = out substr(all, k + 6, 2) substr(all, k + 4, 2) substr(all, k + 2, 2) substr(all, k, 2)
	return out
}
$1 == "known" {
	match($2, /:[0-9]+$/)
	ip = substr($2, 1, RSTART - 1); port = sprintf(":%04X", substr($2, RSTART + 1))
	if (ip ~ /^\[/) {
		ip = hex6(substr(ip, 2, length(ip) - 2))
		sub(/^0000000000000000FFFF0000/, "", ip)
	} else ip = hex4(ip)
	known[ip port] = 1
	next
}
$1 == "down" { down[$2] = 1; was[$2, $3] = $4; next }
$4 == "01" {
	a = $3
	sub(/^0000000000000000FFFF0000/, "", a)
	if (!(a in known)) next
	c++; addr[c] = a; from[c] = $2
	stuck[c] = $7 !~ /^0+$/ || $6 ~ /^04:/
	if (stuck[c]) bad[a] = 1
}
END {
	for (i = 1; i <= c; i++) {
		a = addr[i]; w = was[a, from[i]]
		if (stuck[i]) kind[i] = "stuck"
		else if ((a in down) ? w != "idle" : !(a in bad)) { kind[i] = "sound"; open = 1; sound[a] = 1 }
		else kind[i] = "idle"
	}
	print open ? "open" : "closed"
	for (i = 1; i <= c; i++) {
		a = addr[i]
		if ((a in bad) || ((a in down) && !(a in sound))) print "down", a, from[i], kind[i]
	}
}
