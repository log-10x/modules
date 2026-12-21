[tenx_pipe://<name>]
* A source stanza: files to tail, compact and index. The stanza named
  "templates" takes the template records of every Receiver instead.

path = <string>
* A file path or glob, as in Fluent Bit's tail input. Required in a source stanza.
* Each event's source is the path of the file it was read from.

receiver = <string>
* This source's Receiver: its port on 127.0.0.1, or the path of its Unix
  socket (the Receiver's fluentbitInputPath).
* Default: 24224

port = <integer>
* Only in [tenx_pipe://templates]: the port on 127.0.0.1 to which every
  Receiver returns compact events and template records.
* Default: 24225

fluentbit = <string>
* Only in [tenx_pipe://templates]: the Fluent Bit executable.
* Default: /opt/fluent-bit/bin/fluent-bit
