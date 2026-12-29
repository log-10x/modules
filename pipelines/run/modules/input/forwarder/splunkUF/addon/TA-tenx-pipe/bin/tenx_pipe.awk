# Reads the input configuration splunkd writes on stdin. Writes shell assignments to `out`/.shell
# and the settings of the engine of each source stanza to `out`/<stanza>, one name=value a line. A
# stanza with an error is skipped with a message on stderr, which splunkd writes to splunkd.log.
# The stanza "routed" takes the events of the sourcetypes a props.conf routes to the add-on, on the
# local port `port`. `routed` tells whether there are any, and `left` whether events of it still
# wait to be sent.

function unesc(s) {
	gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&apos;/, "'", s)
	gsub(/&amp;/, "\\&", s)
	return s
}
function trim(s) { sub(/^[ \t\r\n]+/, "", s); sub(/[ \t\r\n]+$/, "", s); return s }
function attr(tag, key,    s) {
	s = tag
	if (!match(s, key "=\"[^\"]*\"")) return ""
	s = substr(s, RSTART + length(key) + 2, RLENGTH - length(key) - 3)
	return unesc(s)
}
function set(key, value) { if (value != "") print key "=" value > settings }
function shq(s) { gsub(/'/, "'\\''", s); return "'" s "'" }
function warn(msg) { print "tenx_pipe: " msg > "/dev/stderr" }
function fatal(msg) { warn(msg); bad = 1 }
function word(s) { return s ~ /^[A-Za-z0-9_.:-]+$/ }
function size(s) { return s ~ /^[0-9]+[KMG]?$/ }
function bytes(s,    u) {
	u = substr(s, length(s)); s += 0
	return sprintf("%.0f", s * (u == "K" ? 1024 : u == "M" ? 1048576 : u == "G" ? 1073741824 : 1))
}
function on(s) { return s ~ /^(1|[Tt]|[Tt][Rr][Uu][Ee]|[Yy]|[Yy][Ee][Ss])$/ }

BEGIN { RS = "<"; n = 0 }
{
	i = index($0, ">")
	if (!i) next
	tag = substr($0, 1, i - 1); text = substr($0, i + 1)
	if (tag == "server_host") server_host = trim(unesc(text))
	else if (tag == "checkpoint_dir") ckpt = trim(unesc(text))
	else if (tag ~ /^stanza[ \t]/) { n++; name[n] = attr(tag, "name"); sub(/^[^:]*:\/\//, "", name[n]) }
	else if (tag ~ /^param[ \t]/ && n > 0) val[n, attr(tag, "name")] = trim(unesc(text))
}
END {
	shell = out "/.shell"
	t = 0
	for (k = 1; k <= n; k++) if (name[k] == "templates" && !on(val[k, "disabled"])) t = k
	if (!t) fatal("enable the stanza [tenx_pipe://templates]")
	if (ckpt == "") fatal("splunkd sent no checkpoint_dir")
	engine = val[t, "engine"] != "" ? val[t, "engine"] : home "/engine"
	tenx = val[t, "engine"] != "" ? engine "/tenx" : home "/linux_" arch "/bin/tenx"
	limit = val[t, "buffer_limit"] != "" ? val[t, "buffer_limit"] : "1G"
	replay = val[t, "replay"] != "" ? val[t, "replay"] : "5"
	if (replay !~ /^[0-9]+$/) fatal("[tenx_pipe://templates] replay must be a number of seconds")
	# The engine pauses at the limit. Below 32M one unfinished piece of the spool could hold it there.
	if (!size(limit) || bytes(limit) + 0 < 33554432) fatal("[tenx_pipe://templates] buffer_limit must be a size of 32M or more, such as 1G")
	thost = word(val[t, "host"]) ? val[t, "host"] : server_host
	if (bad) exit 1

	sources = 0
	for (k = 1; k <= n; k++) {
		if (k == t || on(val[k, "disabled"])) continue
		s = name[k]; p = val[k, "path"]; es = val[k, "event_start"]; st = val[k, "start"]; fields = val[k, "fields"]
		h = val[k, "host"]; if (h == "" || h ~ /^\$/) h = server_host
		r = s == "routed"
		if (r && !routed && !left) continue
		read = val[k, "read_limit"]; if (read == "") read = r ? "0" : "2M"
		if (st == "" && !r) st = "end"
		e = ""
		if (!word(s) || s ~ /^\./) e = "the stanza name may hold only letters, digits and _ . : -, and may not begin with ."
		else if (r && p st es != "") e = "path, start and event_start are for a stanza that reads files; give it another name"
		else if (r && routed && port !~ /^[0-9]+$/) e = "remote.s3.endpoint of [rfs:tenx] in outputs.conf must be http://127.0.0.1:<port>"
		else if (!r && p == "") e = "path is required"
		else if (!r && p !~ /^\//) e = "path must begin with /"
		else if (p ~ /[\r\n]/) e = "path may not hold a line break"
		else if (!word(h)) e = "host may hold only letters, digits and _ . : -"
		else if (val[k, "index"] != "" && !word(val[k, "index"])) e = "index may hold only letters, digits and _ . : -"
		else if (es ~ /[\r\n]/) e = "event_start may not hold a line break"
		else if (!r && st != "end" && st != "head") e = "start must be end or head"
		else if (fields != "" && fields !~ /^[A-Za-z0-9_-]+$/) e = "fields must be the name of a field profile, such as sysmon"
		else if (!size(read) || bytes(read) + 0 > 2147483647) e = "read_limit must be a size below 2G, such as 20M, or 0 for no limit"
		if (e != "") { warn("[tenx_pipe://" s "] skipped: " e); skipped = 1; continue }

		settings = out "/" s
		set("path", p)
		if (r) { set("format", "rfs"); set("port", port) }
		set("start", st)
		set("event_start", es)
		set("stanza", "tenx_pipe://" s)
		set("host", h)
		set("index", val[k, "index"])
		set("templates_stanza", "tenx_pipe://templates")
		set("templates_host", thost)
		if (word(val[t, "index"])) set("templates_index", val[t, "index"])
		set("spool", ckpt "/" s "/spool")
		if (!r) set("positions", ckpt "/" s "/positions")
		set("limit", bytes(limit))
		if (close(settings) != 0) { warn("cannot write to the temporary folder " out); exit 1 }

		sources++
		list = list " " sources
		print "NAME_" sources "=" shq(s) > shell
		print "KIND_" sources "=" (!r ? "files" : routed ? "port" : "left") > shell
		print "FIELDS_" sources "=" shq(fields) > shell
		print "READ_" sources "=" (bytes(read) + 0 ? bytes(read) "B" : 0) > shell
	}
	if (!sources && skipped) exit 1

	print "SOURCES=" shq(list) > shell
	print "CKPT=" shq(ckpt) > shell
	print "ENGINE=" shq(engine) > shell
	print "TENX=" shq(tenx) > shell
	print "LIMIT=" bytes(limit) > shell
	print "REPLAY=" sprintf("%.0f", replay) > shell
	print "COMPLETE=1" > shell
	close(shell)
	exit 0
}
