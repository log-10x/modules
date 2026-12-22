[tenx_pipe://<name>]
* A source stanza: files to tail, compact and index. The stanza named
  "templates" takes the template records of every Receiver instead.
* A stanza with an invalid setting is skipped, with an error in splunkd.log.

path = <string>
* A file path or glob, as in Fluent Bit's tail input. Required in a source stanza.
* May not hold a comma or a line break.
* Each event's source is the path of the file it was read from.

receiver = <string>
* This source's Receiver: its port on 127.0.0.1, or the path of its Unix
  socket (the Receiver's fluentbitInputPath).
* Default: 24224

event_start = <regular expression>
* Joins lines into multi-line events, such as stack traces: a line that
  matches starts an event, and every other line joins the event before it.
  Write it to match the start of a line, for example ^\d{4}-\d{2}-\d{2}.
  It may not hold " or /.
* Default: each line is an event.

start = end|head
* Where the stanza's first start reads the files that already exist: from
  their end, or from their start. Later starts go on from the saved
  positions, and files that appear later are read from their start.
* Default: end

port = <integer>
* Only in [tenx_pipe://templates]: the port on 127.0.0.1 to which every
  Receiver returns compact events and template records.
* Default: 24225

fluentbit = <string>
* Only in [tenx_pipe://templates]: the Fluent Bit executable.
* Default: /opt/fluent-bit/bin/fluent-bit

buffer_limit = <size>
* Only in [tenx_pipe://templates]: the most each source's buffer, and the spool
  of events on their way to the forwarder, may hold on disk, such as 512M or
  1G. When a limit is reached, the oldest records are dropped.
* Default: 1G

replay = <integer>
* Only in [tenx_pipe://templates]: seconds. The input passes no events to the
  forwarder while the forwarder has no working connection to an indexer. If the
  forwarder restarts before the connection is back, the input sends the events
  again from this many seconds before the connection was seen to be down.
* 0 sends none again.
* Default: 5
