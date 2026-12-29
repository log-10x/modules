[tenx_pipe://<name>]
* A source stanza: the files to tail, compact and index. Each source stanza
  runs an engine of its own. The stanza named "templates" takes the template
  records and holds the settings of the engines.
* A stanza with an invalid setting is skipped, with an error in splunkd.log.

path = <string>
* An absolute file path or a glob with *, ? or [..]. Required in a source stanza
  with format = text.
* Default with format = rfs:
  $SPLUNK_HOME/var/tenx_rfs/year=*/month=*/day=*/sourcetype=*/*.ndjson

format = text|rfs
* text: each line is an event, and its source is the path of the file.
* rfs: for a heavy forwarder. The files are the ndjson files of an ingest
  actions file destination. Each event keeps the time, host, source and index of
  its line, and its sourcetype becomes the indexed field tenx_sourcetype. The
  Log10x App on this heavy forwarder sets them. The tenx_sourcetype of a line
  that is not a whole record is unknown.
* Default: text

fields = <string>
* The field profile of this source, such as sysmon, windows-security-xml or
  kubernetes-json.
* Default: none

event_start = <regular expression>
* Joins lines into multi-line events, such as stack traces: a line in which
  the expression is found starts an event, and every other line joins the event
  before it. Java syntax. Begin it with ^ to match the start of a line, for
  example ^\d{4}-\d{2}-\d{2}.
* Not with format = rfs.
* Default: each line is an event.

start = end|head
* Where the stanza's first start reads the files that already exist: from
  their end, or from their start. Later starts go on from the saved
  positions, and files that appear later are read from their start.
* Default: end, or head with format = rfs

read_limit = <size>
* The most bytes the stanza's engine reads from its files in a second, such as
  20M. Below 2G. 0 sets no limit.
* Default: 2M

engine = <string>
* Only in [tenx_pipe://templates]: the folder of the Log10x engine, which holds
  the executable tenx and the folders config, modules and symbols.
* Default: the engine in this add-on, linux_x86_64/bin/tenx, with the folders in
  its folder "engine"

buffer_limit = <size>
* Only in [tenx_pipe://templates]: the most the events of one source stanza
  may take on disk on their way to the forwarder, such as 512M or 1G, and at
  least 32M. At the limit the engine of that stanza stops reading its files,
  and goes on when there is room.
* Default: 1G

replay = <integer>
* Only in [tenx_pipe://templates]: seconds. The input passes no events to the
  forwarder while the forwarder has no working connection to an indexer. If the
  forwarder restarts before the connection is back, the input sends the events
  again from this many seconds before the connection was seen to be down. After
  a hard kill of the forwarder, it sends the events of this many seconds before
  the last one again. Raise it when the forwarder sends over a slow link and can
  hold events for longer.
* 0 sends none again.
* Default: 5
