# Reads the input configuration splunkd writes on stdin. Writes shell assignments to `out`/.shell
# and the settings of the engine of each source stanza to `out`/<stanza>, one name=value a line. A
# stanza with an error is skipped with a message on stderr, which splunkd writes to splunkd.log.
# The stanza "routed" stands for the engines that take events from splunkd on a local port, one for each
# rule that a props.conf names: `routes` lists their state folders, routed for the rule tenx_compact and
# routed_<profile> for tenx_compact_<profile>. The setting fields is for the rule tenx_compact. In
# `ports` each folder is followed by its port. `left` lists the folders that exist. One that no rule has
# any more still has its waiting events sent.

function unesc(s) {
	gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&apos;/, "'", s)
	gsub(/&amp;/, "\\&", s)
	return s
}
# setting <k> <name>: "" when the stanza k does not have it. gawk 5.2 can end with a memory error when an
# element that is not there is read.
function setting(k, key) { return (k, key) in val ? val[k, key] : "" }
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

# source <kind> <name> <k>: writes the settings of one engine, which has those of the stanza k
function source(kind, s, k,    p, h, es, st, fields, read, e, r) {
	r = kind != "files"
	p = setting(k, "path"); es = setting(k, "event_start"); st = setting(k, "start"); fields = setting(k, "fields")
	h = setting(k, "host"); if (h == "" || h ~ /^\$/) h = server_host
	read = setting(k, "read_limit"); if (read == "") read = r ? "0" : "2M"
	if (st == "" && !r) st = "end"
	e = ""
	if (!word(s) || s ~ /^\./) e = "the stanza name may hold only letters, digits and _ . : -, and may not begin with ."
	else if (r && p st es != "") e = "path, start and event_start are for a stanza that reads files; give it another name"
	else if (kind == "port" && (!(s in port) || port[s] !~ /^[0-9]+$/)) e = "remote.s3.endpoint of [rfs:tenx" substr(s, 7) "] in outputs.conf must be http://127.0.0.1:<port>"
	else if (!r && s ~ /^routed_/) e = "a name that begins with routed_ is for events a props.conf routes; give the stanza another name"
	else if (!r && p == "") e = "path is required"
	else if (!r && p !~ /^\//) e = "path must begin with /"
	else if (p ~ /[\r\n]/) e = "path may not hold a line break"
	else if (!word(h)) e = "host may hold only letters, digits and _ . : -"
	else if (setting(k, "index") != "" && !word(setting(k, "index"))) e = "index may hold only letters, digits and _ . : -"
	else if (es ~ /[\r\n]/) e = "event_start may not hold a line break"
	else if (!r && st != "end" && st != "head") e = "start must be end or head"
	else if (fields != "" && fields !~ /^[A-Za-z0-9_-]+$/) e = "fields must be the name of a field profile, such as sysmon"
	else if (!size(read) || bytes(read) + 0 > 2147483647) e = "read_limit must be a size below 2G, such as 20M, or 0 for no limit"
	if (e != "") { warn("[tenx_pipe://" name[k] "] skipped: " e); skipped = 1; return }
	if (r && s != "routed") { fields = substr(s, 8); gsub(/_/, "-", fields) }

	settings = out "/" s
	set("path", p)
	if (r) { set("format", "rfs"); set("port", kind == "port" ? port[s] : "") }
	set("start", st)
	set("event_start", es)
	set("stanza", "tenx_pipe://" name[k])
	set("host", h)
	set("index", setting(k, "index"))
	set("templates_stanza", "tenx_pipe://templates")
	set("templates_host", thost)
	if (word(setting(t, "index"))) set("templates_index", setting(t, "index"))
	set("spool", ckpt "/" s "/spool")
	if (!r) set("positions", ckpt "/" s "/positions")
	set("limit", bytes(limit))
	if (close(settings) != 0) { warn("cannot write to the temporary folder " out); exit 1 }

	sources++
	list = list " " sources
	print "NAME_" sources "=" shq(s) > shell
	print "KIND_" sources "=" kind > shell
	print "FIELDS_" sources "=" shq(fields) > shell
	print "READ_" sources "=" (bytes(read) + 0 ? bytes(read) "B" : 0) > shell
}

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
	for (k = 1; k <= n; k++) if (name[k] == "templates" && !on(setting(k, "disabled"))) t = k
	if (!t) fatal("enable the stanza [tenx_pipe://templates]")
	if (ckpt == "") fatal("splunkd sent no checkpoint_dir")
	engine = setting(t, "engine") != "" ? setting(t, "engine") : home "/engine"
	tenx = setting(t, "engine") != "" ? engine "/tenx" : home "/linux_" arch "/bin/tenx"
	limit = setting(t, "buffer_limit") != "" ? setting(t, "buffer_limit") : "1G"
	replay = setting(t, "replay") != "" ? setting(t, "replay") : "5"
	if (replay !~ /^[0-9]+$/) fatal("[tenx_pipe://templates] replay must be a number of seconds")
	# The engine pauses at the limit. Below 32M one unfinished piece of the spool could hold it there.
	if (!size(limit) || bytes(limit) + 0 < 33554432) fatal("[tenx_pipe://templates] buffer_limit must be a size of 32M or more, such as 1G")
	thost = word(setting(t, "host")) ? setting(t, "host") : server_host
	if (bad) exit 1

	routed = split(routes, route, " ")
	for (i = 1; i <= routed; i++) taken[route[i]] = 1
	waiting = split(left, wait, " ")
	m = split(ports, w, " ")
	for (i = 1; i <= m; i++) if (w[i] ~ /^routed/) p = w[i]; else port[p] = w[i]

	sources = 0
	for (k = 1; k <= n; k++) {
		if (k == t || on(setting(k, "disabled"))) continue
		if (name[k] != "routed") { source("files", name[k], k); continue }
		for (i = 1; i <= routed; i++) source("port", route[i], k)
		for (i = 1; i <= waiting; i++) if (!(wait[i] in taken)) source("left", wait[i], k)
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
