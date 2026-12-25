# Copies the whole events of a piece of the spool to stdout and, once stdout has taken them all,
# writes the number of bytes they take in the spool to stderr. An event ends with </event> at the
# end of a line. Bytes after the last whole event are left for the next piece. What the engine had
# written of an event when it was killed stands before the next event, and is left out.
{
	rec = rec $0 "\n"
	if ($0 !~ /<\/event>$/) next
	bytes += length(rec)
	while (i = index(substr(rec, 2), "<event stanza=\"")) rec = substr(rec, i + 1)
	printf "%s", rec
	rec = ""
}
END {
	if (fflush() != 0) exit 1
	print bytes + 0 > "/dev/stderr"
}
