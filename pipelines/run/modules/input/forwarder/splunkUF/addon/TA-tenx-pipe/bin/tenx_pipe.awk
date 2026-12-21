# Reads the input configuration splunkd writes on stdin. Writes shell assignments to the file
# named by `conf` and the Fluent Bit configuration to `conf`.fb.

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
function fail(msg) { print "tenx_pipe: " msg > "/dev/stderr"; bad = 1 }
function word(s) { return s ~ /^[A-Za-z0-9_.:-]+$/ }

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
	for (k = 1; k <= n; k++) if (name[k] == "templates") t = k
	if (!t) fail("enable the stanza [tenx_pipe://templates]")
	if (ckpt == "") fail("splunkd sent no checkpoint_dir")
	port = (t && val[t, "port"] != "") ? val[t, "port"] : "24225"
	fluentbit = (t && val[t, "fluentbit"] != "") ? val[t, "fluentbit"] : "/opt/fluent-bit/bin/fluent-bit"
	if (port !~ /^[0-9]+$/) fail("port must be a number")

	ml = 0
	for (k = 1; k <= n; k++) if (k != t && val[k, "event_start"] != "") ml = 1
	pf = ckpt "/parsers.conf"
	if (ml) printf "" > pf

	print "[SERVICE]" > fb
	print "    Flush                     1" > fb
	print "    Grace                     5" > fb
	print "    Log_Level                 warn" > fb
	print "    storage.path              " ckpt "/storage" > fb
	print "    storage.sync              normal" > fb
	print "    storage.backlog.mem_limit 16M" > fb
	if (ml) print "    Parsers_File              " pf > fb

	sources = 0
	for (k = 1; k <= n; k++) {
		if (k == t) continue
		s = name[k]; path = val[k, "path"]; rx = val[k, "receiver"]
		if (rx == "") rx = "24224"
		host = val[k, "host"]; if (host == "" || host ~ /^\$/) host = server_host
		if (!word(s)) { fail("stanza name " s " may hold only letters, digits and _ . : -"); continue }
		if (path == "") { fail("[tenx_pipe://" s "] needs path"); continue }
		if (rx !~ /^[0-9]+$/ && rx !~ /^\/[^ \t]+$/) { fail("[tenx_pipe://" s "] receiver must be a port number or a socket path"); continue }
		if (!word(host) || (val[k, "index"] != "" && !word(val[k, "index"]))) { fail("[tenx_pipe://" s "] has an invalid host or index"); continue }
		es = val[k, "event_start"]
		if (es ~ /["\/]/) { fail("[tenx_pipe://" s "] event_start may not hold \" or /"); continue }
		sources++
		if (es != "") {
			print "[MULTILINE_PARSER]" > pf
			print "    Name          tenx_" s > pf
			print "    Type          regex" > pf
			print "    Flush_Timeout 1000" > pf
			print "    Rule          \"start_state\"  \"/" es "/\"      \"cont\"" > pf
			print "    Rule          \"cont\"         \"/^(?!" es ")/\"  \"cont\"\n" > pf
		}
		print "\n[INPUT]" > fb
		print "    Name             tail" > fb
		print "    Path             " path > fb
		print "    Path_Key         source" > fb
		print "    Tag              tenx_pipe." s > fb
		print "    DB               " ckpt "/" s ".db" > fb
		print "    Read_from_Head   true" > fb
		print "    Buffer_Max_Size  1M" > fb
		if (es != "") print "    multiline.parser tenx_" s > fb
		print "    storage.type     filesystem" > fb
		print "\n[OUTPUT]" > fb
		print "    Name             forward" > fb
		print "    Match            tenx_pipe." s > fb
		if (rx ~ /^\//) print "    Unix_Path        " rx > fb
		else {
			print "    Host             127.0.0.1" > fb
			print "    Port             " rx > fb
		}
		print "    Retry_Limit      False" > fb
		print "\n[FILTER]" > fb
		print "    Name             modify" > fb
		print "    Match            tenx.tenx_pipe." s > fb
		print "    Add              _tenx_stanza tenx_pipe://" s > fb
		print "    Add              _tenx_host " host > fb
		if (val[k, "index"] != "") print "    Add              _tenx_index " val[k, "index"] > fb
	}
	if (!sources) fail("enable at least one source stanza with a path")

	host = (t && val[t, "host"] != "" && val[t, "host"] !~ /^\$/) ? val[t, "host"] : server_host
	print "\n[INPUT]" > fb
	print "    Name             forward" > fb
	print "    Listen           127.0.0.1" > fb
	print "    Port             " port > fb
	print "    Tag_Prefix       tenx." > fb
	print "    storage.type     filesystem" > fb
	print "\n[FILTER]" > fb
	print "    Name             modify" > fb
	print "    Match            tenx.tenx-template" > fb
	print "    Add              _tenx_stanza tenx_pipe://templates" > fb
	if (word(host)) print "    Add              _tenx_host " host > fb
	if (t && word(val[t, "index"])) print "    Add              _tenx_index " val[t, "index"] > fb
	print "\n[FILTER]" > fb
	print "    Name             lua" > fb
	print "    Match            tenx.*" > fb
	print "    script           " bin "/tenx_pipe.lua" > fb
	print "    call             to_xml" > fb
	print "    time_as_table    On" > fb
	print "\n[OUTPUT]" > fb
	print "    Name             file" > fb
	print "    Match            tenx.*" > fb
	print "    Path             /dev" > fb
	print "    File             stdout" > fb
	print "    Format           template" > fb
	print "    Template         {_tenx_xml}" > fb
	print "    Retry_Limit      False" > fb
	close(fb)
	if (ml) close(pf)

	print "CKPT=" shq(ckpt) > conf
	print "FLUENTBIT=" shq(fluentbit) > conf
	close(conf)
	exit bad
}
