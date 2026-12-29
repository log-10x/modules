[tenx_pipe://<name>]
* A source stanza: the files to tail, compact and index. Each source stanza
  runs an engine of its own. The stanza named "templates" takes the template
  records and holds the settings of the engines.
* The stanza named "routed" is for a heavy forwarder. It takes the events of each
  sourcetype to which a props.conf gives the rule tenx_compact:
*   [<sourcetype>]
*   TRANSFORMS-zzz_tenx = tenx_compact
* Splunk sends them to its engine on port 9710 of this host. To use another
  port, set remote.s3.endpoint of [rfs:tenx] in the add-on's local/outputs.conf.
  Each event keeps its time, host, source and index, and its sourcetype becomes
  the indexed field tenx_sourcetype. Its engine runs only while a sourcetype has
  the rule.
* A stanza with an invalid setting is skipped, with an error in splunkd.log.

path = <string>
* An absolute file path or a glob with *, ? or [..]. Required in a source stanza
  other than [tenx_pipe://routed].

fields = <string>
* The field profile of this source, such as sysmon, windows-security-xml or
  kubernetes-json.
* Default: none

event_start = <regular expression>
* Joins lines into multi-line events, such as stack traces: a line in which
  the expression is found starts an event, and every other line joins the event
  before it. Java syntax. Begin it with ^ to match the start of a line, for
  example ^\d{4}-\d{2}-\d{2}.
* Default: each line is an event.

start = end|head
* Where the stanza's first start reads the files that already exist: from
  their end, or from their start. Later starts go on from the saved
  positions, and files that appear later are read from their start.
* Default: end

read_limit = <size>
* The most bytes the stanza's engine reads in a second, such as 20M. Below 2G.
  0 sets no limit.
* Default: 2M, or 0 for [tenx_pipe://routed]

engine = <string>
* Only in [tenx_pipe://templates]: the folder of the Log10x engine, which holds
  the executable tenx and the folders config, modules and symbols.
* Default: the engine in this add-on, linux_x86_64/bin/tenx, with the folders in
  its folder "engine"

buffer_limit = <size>
* Only in [tenx_pipe://templates]: the most the events of one source stanza
  may take on disk on their way to the forwarder, such as 512M or 1G, and at
  least 32M. At the limit the engine of that stanza stops reading its files or
  taking events, and goes on when there is room.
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
