# Reads the input configuration splunkd writes on stdin. Writes shell assignments to the file
# named by `conf` and the Fluent Bit configuration to `conf`.fb. A stanza with an error is
# skipped with a message on stderr, which splunkd writes to splunkd.log.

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
function out(s) { print s > fb }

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
	fb = conf ".fb"
	t = 0
	for (k = 1; k <= n; k++) if (name[k] == "templates" && !on(val[k, "disabled"])) t = k
	if (!t) fatal("enable the stanza [tenx_pipe://templates]")
	if (ckpt == "") fatal("splunkd sent no checkpoint_dir")
	port = val[t, "port"] != "" ? val[t, "port"] : "24225"
	fluentbit = val[t, "fluentbit"] != "" ? val[t, "fluentbit"] : "/opt/fluent-bit/bin/fluent-bit"
	limit = val[t, "buffer_limit"] != "" ? val[t, "buffer_limit"] : "1G"
	if (port !~ /^[0-9]+$/) fatal("[tenx_pipe://templates] port must be a number")
	replay = val[t, "replay"] != "" ? val[t, "replay"] : "5"
	if (replay !~ /^[0-9]+$/) fatal("[tenx_pipe://templates] replay must be a number of seconds")
	if (!size(limit)) fatal("[tenx_pipe://templates] buffer_limit must be a size such as 1G")
	thost = word(val[t, "host"]) ? val[t, "host"] : server_host
	if (bad) exit 1

	# Check each source stanza first: the multi-line parsers go to a file named in [SERVICE].
	sources = 0; ml = 0
	for (k = 1; k <= n; k++) {
		if (k == t || on(val[k, "disabled"])) continue
		s = name[k]; p = val[k, "path"]; rx = val[k, "receiver"]; es = val[k, "event_start"]; st = val[k, "start"]
		h = val[k, "host"]; if (h == "" || h ~ /^\$/) h = server_host
		if (rx == "") rx = "24224"
		if (st == "") st = "end"
		e = ""
		if (!word(s)) e = "the stanza name may hold only letters, digits and _ . : -"
		else if (p == "") e = "path is required"
		else if (p ~ /[\r\n,]/) e = "path may not hold a comma or a line break"
		else if (rx !~ /^[0-9]+$/ && rx !~ /^\/[^ \t\r\n,]+$/) e = "receiver must be a port number or a socket path"
		else if (!word(h)) e = "host may hold only letters, digits and _ . : -"
		else if (val[k, "index"] != "" && !word(val[k, "index"])) e = "index may hold only letters, digits and _ . : -"
		else if (index(es, "\"") || index(es, "/") || es ~ /[\r\n]/) e = "event_start may not hold \" or / or a line break"
		else if (st != "end" && st != "head") e = "start must be end or head"
		if (e != "") { warn("[tenx_pipe://" s "] skipped: " e); continue }
		sources++; src[sources] = k; host[k] = h; recv[k] = rx; head[k] = st
		if (es != "") ml = 1
	}
	if (!sources) { fatal("enable at least one source stanza with a path"); exit 1 }

	pf = ckpt "/parsers.conf"
	out("[SERVICE]")
	out("    Flush                     1")
	out("    Grace                     5")
	out("    Log_Level                 warn")
	out("    storage.path              " ckpt "/storage")
	out("    storage.sync              normal")
	out("    storage.backlog.mem_limit 16M")
	if (ml) { out("    Parsers_File              " pf); printf "" > pf }

	out("\n[FILTER]")
	out("    Name             lua")
	out("    Match            tenx_pipe.*")
	out("    script           " bin "/tenx_pipe.lua")
	out("    call             prepare")

	# Only this configuration names the stanza, host and index of a returned record.
	out("\n[FILTER]")
	out("    Name             modify")
	out("    Match            tenx.*")
	out("    Remove           _tenx_stanza")
	out("    Remove           _tenx_host")
	out("    Remove           _tenx_index")

	for (j = 1; j <= sources; j++) {
		k = src[j]; s = name[k]; es = val[k, "event_start"]; db = ckpt "/" s ".db"
		# A stanza's first start reads the files that already exist from their end, or from
		# their start with start = head. Later starts go on from the saved positions, and
		# files that appear later are read from their start.
		first = system("test -e " shq(db)) != 0
		if (es != "") {
			print "[MULTILINE_PARSER]" > pf
			print "    Name          tenx_" s > pf
			print "    Type          regex" > pf
			print "    Flush_Timeout 1000" > pf
			print "    Rule          \"start_state\"  \"/" es "/\"      \"cont\"" > pf
			print "    Rule          \"cont\"         \"/^(?!" es ")/\"  \"cont\"\n" > pf
		}
		out("\n[INPUT]")
		out("    Name             tail")
		out("    Path             " val[k, "path"])
		out("    Path_Key         source")
		out("    Tag              tenx_pipe." s)
		out("    DB               " db)
		out("    Read_from_Head   " ((!first || head[k] == "head") ? "true" : "false"))
		out("    Buffer_Max_Size  1M")
		out("    Skip_Long_Lines  On")
		if (es != "") out("    multiline.parser tenx_" s)
		out("    storage.type     filesystem")
		out("\n[OUTPUT]")
		out("    Name             forward")
		out("    Match            tenx_pipe." s)
		if (recv[k] ~ /^\//) out("    Unix_Path        " recv[k])
		else { out("    Host             127.0.0.1"); out("    Port             " recv[k]) }
		out("    Retry_Limit      False")
		out("    storage.total_limit_size " limit)
		out("\n[FILTER]")
		out("    Name             modify")
		out("    Match            tenx.tenx_pipe." s)
		out("    Set              _tenx_stanza tenx_pipe://" s)
		out("    Set              _tenx_host " host[k])
		if (val[k, "index"] != "") out("    Set              _tenx_index " val[k, "index"])
	}
	if (ml) close(pf)

	out("\n[INPUT]")
	out("    Name             forward")
	out("    Listen           127.0.0.1")
	out("    Port             " port)
	out("    Tag_Prefix       tenx.")
	out("    storage.type     filesystem")
	out("\n[FILTER]")
	out("    Name             modify")
	out("    Match            tenx.tenx-template")
	out("    Set              _tenx_stanza tenx_pipe://templates")
	out("    Set              _tenx_host " thost)
	if (word(val[t, "index"])) out("    Set              _tenx_index " val[t, "index"])
	out("\n[FILTER]")
	out("    Name             lua")
	out("    Match            tenx.*")
	out("    script           " bin "/tenx_pipe.lua")
	out("    call             to_xml")
	out("    time_as_table    On")
	out("\n[OUTPUT]")
	out("    Name             file")
	out("    Match            tenx.*")
	out("    Path             " ckpt "/spool")
	out("    File             events")
	out("    Format           template")
	out("    Template         {_tenx_xml}")
	out("    Retry_Limit      False")
	out("    storage.total_limit_size " limit)
	close(fb)

	print "CKPT=" shq(ckpt) > conf
	print "FLUENTBIT=" shq(fluentbit) > conf
	print "LIMIT=" bytes(limit) > conf
	print "REPLAY=" replay > conf
	close(conf)
	exit 0
}
