---
icon: material/greater-than
---

On each Linux host, the Log10x add-on for the Splunk Universal Forwarder reads log files with Fluent Bit and hands each line to a Receiver on the same host. The forwarder takes the compact events and ships them with its own outputs.

The add-on reads files only, and each line is one event unless its stanza sets `event_start`. It runs on Linux only. On Windows, use the [file relay](#file-relay).

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📝 App Logs</div><div style='font-size: 10px;'>original files</div>"] --> B["<div style='font-size: 14px;'>🔌 Add-on</div><div style='font-size: 10px;'>Fluent Bit</div>"]
    B <--> C["<div style='font-size: 14px;'>🔟 Receiver</div><div style='font-size: 10px;'>same host</div>"]
    B --> D["<div style='font-size: 14px;'>📤 Splunk UF</div><div style='font-size: 10px;'>reads the add-on</div>"]
    D --> E["<div style='font-size: 14px;'>🔍 Splunk</div><div style='font-size: 10px;'>Indexers</div>"]

    classDef logs fill:#2563eb,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef fluentbit fill:#ea580c,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef processed fill:#7c3aed,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef uf fill:#0891b2,stroke:#0e7490,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef splunk fill:#16a34a,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A logs
    class B fluentbit
    class C processed
    class D uf
    class E splunk
```

</div>

### Data Flow

- 📝 **App Logs**: the application writes its logs to their usual location.
- 🔌 **Add-on**: a program the forwarder starts. It runs Fluent Bit, which reads the files and hands each line to the Receiver.
- 🔟 **Receiver**: takes the lines on a Unix socket or a port and returns compact events and new templates to the add-on on 127.0.0.1.
- 📤 **Splunk UF**: takes the compact events and template records from the add-on and forwards them with its outputs.
- 🔍 **Splunk Indexers**: the indexers receive the compact events over the standard S2S protocol.

The add-on keeps a bounded buffer on disk, so that nothing is lost when the forwarder restarts.

### Why the Add-on?

| Benefit | Description |
|---------|-------------|
| 🔧 **Standard UF** | The forwarder's own outputs, buffering and retries ship the events |
| ➡️ **Direct** | The add-on hands the compact events to the forwarder, with no second folder and nothing for the forwarder to monitor |
| 💾 **Buffered** | Lines and compact events wait on disk, up to a limit, while a Receiver or the indexers are down |
| 🔒 **Local Only** | The add-on listens on 127.0.0.1 only, the Receiver can take a Unix socket, and no token is involved |
| 📦 **Deployment Server** | A deployment server pushes the add-on with its stanzas |

### When to Use

The add-on suits Linux hosts where the Splunk Universal Forwarder reads log files. Windows hosts take the [file relay](#file-relay). On Kubernetes, use the [Fluent Bit](../fluentbit/) or [OTel Collector](../otel-collector/) module instead.

??? tenx-keyfiles "Key Files"

    The add-on is the folder `TA-tenx-pipe` in the modules [repository](https://github.com/log-10x/modules/tree/main/pipelines/run/modules/input/forwarder/splunkUF/addon/TA-tenx-pipe):

    | File | Purpose |
    |------|---------|
    | `bin/tenx_pipe.sh` | The modular input the forwarder starts. It runs Fluent Bit, passes the events to the forwarder while an indexer is connected, and stops Fluent Bit when the forwarder stops the input |
    | `bin/tenx_pipe.awk` | Checks each stanza and writes the Fluent Bit configuration |
    | `bin/tenx_pipe.lua` | Turns each record the Receiver returns into an event of the XML stream |
    | `bin/tenx_gate.awk` | Tells from the host's connection table whether the forwarder has a working connection to an indexer |
    | `bin/tenx_send.awk` | Copies whole events to the forwarder |
    | `default/inputs.conf` | Default settings and the template stanza, disabled until enabled in `local` |
    | `README/inputs.conf.spec` | The settings of a stanza |

## Setup

??? tenx-step-deploy "Step 1: Set up Splunk"

    Create the `tenx_dml` index and a compact index of any name on the indexers. Step 5 sends each source to the compact index and the template records to `tenx_dml`.

    Install the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) on:

    - the search heads, where its `tx` search macro expands compact events
    - the instances that parse the events: the indexers, or the heavy forwarder the Universal Forwarder sends to

    On the parsing tier, the app sets each compact event's time from the compact text. It keeps compact events up to 256 KB whole, where Splunk's default cuts an event at 10,000 bytes.

    Without the app there, an event keeps the time the add-on sends with it.

    !!! warning

        With the Receiver on each host, before the heavy forwarder, the heavy forwarder's index-time rules do not apply to compact events:

        - index overrides
        - masks (`SEDCMD`, `_raw` rewrites)
        - `nullQueue` filters
        - index-time fields

        A value such a mask hides on raw events is readable after expansion, and events such a filter drops are indexed and counted against the license. To keep these rules, [place the Receiver after the heavy forwarder's parsing](#receiver-beside-a-heavy-forwarder).

??? tenx-run "Step 2: Run a Receiver for each source"

    Install Log10x on the host ([Linux](https://doc.log10x.com/install/linux/)) and run a Receiver for each source, with the arguments the Log10x App needs and the source's field profile. Each Receiver returns its records to port 24225 on 127.0.0.1, where the add-on listens.

    === "Unix socket"

        ```bash
        tenx @run/input/forwarder/fluentbit @apps/receiver receiverOptimize true varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 groupJoinLines false fluentbitInputPath /run/tenx/app.sock fluentbitOutputPort 24225 @run/fields/kubernetes-json.yaml
        ```

        A socket takes no connections from other hosts. The Receiver runs as the user the forwarder runs as, so that Fluent Bit can write to the socket. `/run` is emptied at each boot, so a `tmpfiles.d` entry creates the folder:

        ```ini title="/etc/tmpfiles.d/tenx.conf"
        d /run/tenx 0750 splunk splunk -
        ```

        `systemd-tmpfiles --create /etc/tmpfiles.d/tenx.conf` creates it the first time.

    === "Port"

        ```bash
        tenx @run/input/forwarder/fluentbit @apps/receiver receiverOptimize true varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 groupJoinLines false fluentbitInputPort 24224 fluentbitOutputPort 24225 @run/fields/kubernetes-json.yaml
        ```

        Each Receiver takes a port of its own. The port accepts connections from other hosts as well. Port 24224 is also the default forward port of Fluentd and Fluent Bit, so where an agent on the host already holds it, the Receiver takes another port, and the source's stanza names it in step 5.

    The last argument names the source's [field profile](https://doc.log10x.com/run/transform/fields/). With it, the Receiver writes the event's fields into the compact text and keeps an event as its original text when compacting would save too little. A source with no profile leaves the argument out.

    | Source | Profile |
    |--------|---------|
    | Kubernetes JSON | `kubernetes-json` |
    | Windows Security, classic | `windows-security-classic` |
    | Windows Security, XML | `windows-security-xml` |
    | Sysmon | `sysmon` |
    | FortiGate | `fortigate` |

    Fluent Bit joins the lines of a multi-line event before the Receiver sees them, as step 5 sets out, so `groupJoinLines false` turns off the Receiver's own joining.

??? tenx-fluentbit "Step 3: Install Fluent Bit"

    Install Fluent Bit from its [Linux packages](https://docs.fluentbit.io/manual/installation/downloads/linux), which place it at `/opt/fluent-bit/bin/fluent-bit`. The add-on runs Fluent Bit itself, so the package's own service stays stopped:

    ```bash
    sudo systemctl disable --now fluent-bit
    ```

??? tenx-deploy "Step 4: Install the add-on"

    The add-on is a Splunk app and needs no Python. Its `bin/tenx_pipe.sh` must keep its execute bit, so the folder comes from the repository's archive, which keeps file modes. A file saved from a GitHub page loses the bit.

    === "Forwarder"

        ```bash
        curl -sSL https://github.com/log-10x/modules/archive/refs/heads/main.tar.gz \
          | tar -xz -C "$SPLUNK_HOME/etc/apps" --strip-components=8 \
            modules-main/pipelines/run/modules/input/forwarder/splunkUF/addon/TA-tenx-pipe
        chown -R splunk:splunk "$SPLUNK_HOME/etc/apps/TA-tenx-pipe"
        ```

        Step 5 writes the stanzas to `$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local/inputs.conf`.

    === "Deployment server"

        Extract the folder into `$SPLUNK_HOME/etc/deployment-apps` on the deployment server, with the same command. Step 5 writes the stanzas to `deployment-apps/TA-tenx-pipe/local/inputs.conf` there: each push replaces the app on the forwarder, `local` included, so stanzas written on the forwarder are lost at the next push.

        ```ini title="serverclass.conf"
        [serverClass:tenx_pipe]
        whitelist.0 = <forwarder host names>

        [serverClass:tenx_pipe:app:TA-tenx-pipe]
        restartSplunkd = true
        stateOnClient = enabled
        ```

        The push carries each file's mode as it is in `deployment-apps`. Where `bin/tenx_pipe.sh` lost its execute bit there, the forwarder logs `Unable to run ".../tenx_pipe.sh --scheme": child failed to start: Permission denied` and the input does not start.

    Indexer acknowledgement in the forwarder's `outputs.conf` is recommended: with it, a restarting forwarder waits until the indexers confirm the events it has sent.

    ```ini title="outputs.conf"
    [tcpout:<group>]
    useACK = true
    ```

    The setting applies to everything the forwarder sends to that group. When an acknowledgement is lost, for example in an indexer restart, the forwarder sends the block again and its events are indexed twice.

    The user the forwarder runs as reads the add-on's folder, runs `bin/tenx_pipe.sh`, and reads each log file. A user other than root needs read on each log file and search on its folders, for example through the group `splunk` with modes `640` and `750`.

    A file it cannot read is not indexed, and Fluent Bit logs `read error, check permissions` with the file's path.

??? tenx-step-config "Step 5: Add a stanza for each source"

    Enable the template stanza and add a stanza for each source to the add-on's `local/inputs.conf`:

    ```ini title="inputs.conf"
    [tenx_pipe://templates]
    disabled = 0

    [tenx_pipe://app]
    path = /var/log/app/*.log
    receiver = /run/tenx/app.sock
    index = <compact index>
    _meta = tenx_sourcetype::<original sourcetype>
    disabled = 0
    ```

    | Setting | Meaning |
    |---------|---------|
    | `path` | A file or a glob, as Fluent Bit's tail input reads it ([rules](https://docs.fluentbit.io/manual/data-pipeline/inputs/tail)). Each event's source is the file it was read from |
    | `receiver` | The source's Receiver: the path of its socket, or its port. Default `24224` |
    | `index` | The compact index |
    | `_meta` | `tenx_sourcetype::` and the sourcetype the events have when sent raw, such as `XmlWinEventLog`. The app's `tx` macro reads it to apply that sourcetype's field extractions |
    | `event_start` | A regular expression that matches the first line of a multi-line event, such as `^\d{4}-\d{2}-\d{2} `. Fluent Bit joins each following line that does not match to the event before it |
    | `start` | Where the stanza's first start reads the files that already exist. `end`, the default, takes only lines written after the add-on starts; `head` reads the files from their start |
    | `host` | The host of each event. Default: the forwarder's host name |

    The add-on gives each event the sourcetype `tenx_encoded`, the sourcetype the app expands. The template stanza sends the template records of every Receiver to `tenx_dml`, from which the app fills its KV Store. These settings go in `[tenx_pipe://templates]` and apply to every source:

    | Setting | Meaning |
    |---------|---------|
    | `buffer_limit` | The most each source's buffer, and the spool of events on their way to the forwarder, may hold on disk, such as `512M`. At the limit, the oldest records are dropped. Default `1G` |
    | `replay` | Seconds of events the add-on sends again when the forwarder restarts while no indexer is connected. `0` sends none again. Default `5` |
    | `port` | The port on 127.0.0.1 to which every Receiver returns its records. Default `24225` |
    | `fluentbit` | The Fluent Bit executable. Default `/opt/fluent-bit/bin/fluent-bit` |

    Restart the forwarder, or let the deployment server push the app. One process serves every stanza. Fluent Bit keeps its position in each file and its buffer in the input's checkpoint folder, the folder splunkd keeps for its state, `$SPLUNK_HOME/var/lib/splunk/modinputs/tenx_pipe`.

    **Switching a source from a monitor.** Remove the forwarder's monitor of the files and add the stanza in one restart.

    - With `start = end`, the lines written between the monitor's last read and Fluent Bit's first are not indexed.
    - With `start = head`, the lines the monitor already sent are indexed a second time, compact.

    **Files read twice.** Two stanzas whose `path` matches the same file each read it, so each line of that file is indexed twice. The forwarder's own monitor of a file the add-on reads does the same.

    **Long lines.** A line longer than 1 MB is skipped, and the lines after it are read. Fluent Bit logs a warning that names the file.

    **Characters.** Control characters arrive as they are in the file. Bytes that are not valid UTF-8, and NUL, arrive as `\xHH` text, as the forwarder's file monitor writes them.

    **Buffers.** Both are in the checkpoint folder, and `buffer_limit` caps each:

    - Fluent Bit keeps the lines on their way to each Receiver in a buffer.
    - The add-on writes each compact event and template record to a spool, and removes them after the forwarder has taken them.

    A full buffer drops its oldest records. Fluent Bit then logs `evicted from output queue`, and the add-on logs `dropped the oldest <n> bytes of the spool`.

    **Invalid stanzas.** A stanza with an invalid setting is skipped, and the others run. The input stops only when no source stanza is valid or the template stanza is missing.

??? tenx-validate "Step 6: Check results"

    Search the compact index through the app's `tx` macro, for example `` index=<compact index> `tx` ``. The events come back as their original text.

    A new template takes about a minute to reach the indexers, and the Log10x App loads new templates every 5 minutes. Until then, its compact events can come back unexpanded.

    The add-on's errors, such as a skipped stanza or a missing Fluent Bit, appear in the forwarder's `splunkd.log` as `ERROR ExecProcessor` lines that name `tenx_pipe.sh`. The forwarder also sends them to the `_internal` index:

    ```spl
    index=_internal host=<forwarder host> sourcetype=splunkd component=ExecProcessor tenx_pipe
    ```

??? tenx-recovery "Restarts and outages"

    **A forwarder restart.** Fluent Bit starts with the forwarder and reads on from its saved position in each file, so lines written while the forwarder was stopped are read then. With the indexers reachable, a restart loses no line and indexes none twice.

    **An indexer outage.** The add-on holds the events on disk, up to `buffer_limit`. If the forwarder restarts before the indexers are back, the add-on sends the last seconds before the outage again (`replay`). Within the limit no event is lost, and some are indexed twice.

    **A stopped Receiver.** Fluent Bit keeps the lines in its buffer and sends them on its retry schedule once the Receiver is back. The wait between tries grows, so their compact events can arrive minutes later.

    **A stopped add-on.** The forwarder starts it again after the `interval` of the `[tenx_pipe]` stanza, 10 seconds by default, and Fluent Bit reads on from its saved positions and buffer.

??? tenx-rollback "Switching it off"

    Set `disabled = 1` on a source's stanza and enable the forwarder's monitor of its files. That source stops once the forwarder reloads its inputs, and the other stanzas run on.

    - Lines of that source still on their way to the forwarder at that moment are not indexed.
    - The monitor reads on from the position it saved before the switch, so the lines the add-on sent since then are indexed again, raw.

    To remove the add-on, delete the `TA-tenx-pipe` folder, restart the forwarder, then delete the checkpoint folder. Until the restart, the forwarder keeps trying to start the add-on and logs an error each time.

    Then stop the Receivers and delete `/run/tenx` and `/etc/tmpfiles.d/tenx.conf`.

## File relay

In a **file relay**, [Fluent Bit + 10x](../fluentbit/) reads the application's log files in Folder A, filters and optionally compacts the events, and writes them to a second folder, Folder B. The Splunk Universal Forwarder ships Folder B to the Splunk indexers and keeps its own buffering, retries and timeouts.

| Benefit | Description |
|---------|-------------|
| 🔧 **Standard UF** | No protocol changes, no `enableOldS2SProtocol` flag |
| 👤 **App Team Control** | Configure without Splunk admin involvement |
| 🔒 **UF Handles Reliability** | Buffering, retries, and timeouts stay with UF |
| ✅ **Proven Pattern** | Uses existing [Fluent Bit + 10x](../fluentbit/) integration |

**1. Run Log10x** on the host that runs Fluent Bit ([install on Linux](https://doc.log10x.com/install/linux/)), with the five arguments the Splunk app needs:

```bash
tenx @run/input/forwarder/fluentbit @apps/receiver receiverOptimize true varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 groupJoinLines false
```

**2. Write the processed events to Folder B.** Fluent Bit reads Folder A, hands each record to Log10x, and writes what comes back into Folder B.

Each source's compact events go to a file of their own, one event per line. The template records go to another file, one JSON object per line. Fluent Bit runs as two processes, each with its own `storage.path`: the first reads Folder A, and the second takes the records back and writes them.

```ini title="fluent-bit.conf"
[SERVICE]
    HTTP_Server     On
    HTTP_Port       2020
    storage.path    /var/log/app/flb-storage

[INPUT]
    Name            tail
    Path            /var/log/app/app.log
    DB              /var/log/app/app.log.db
    Tag             app.logs
    Read_from_Head  true
    storage.type    filesystem

[OUTPUT]
    Name            forward
    Match           app.*
    Host            127.0.0.1
    Port            24224
    Retry_Limit     False
```

```ini title="fluent-bit-back.conf"
[SERVICE]
    HTTP_Server     On
    HTTP_Port       2021
    storage.path    /var/log/app/flb-storage-back

[INPUT]
    Name            forward
    Listen          0.0.0.0
    Port            24225
    Tag_Prefix      tenx.
    storage.type    filesystem

[OUTPUT]
    Name            file
    Match           tenx.app.logs
    Path            /var/log/tenx
    File            app.log
    Format          template
    Template        {log}

[OUTPUT]
    Name            file
    Match           tenx.tenx-template
    Path            /var/log/tenx
    File            templates.log
    Format          plain
```

Start Fluent Bit once with each file, the one that writes Folder B first: `fluent-bit -c fluent-bit-back.conf` and `fluent-bit -c fluent-bit.conf`.

**3. Monitor Folder B with the Universal Forwarder.** Add both files to `inputs.conf` on the forwarder:

```ini title="inputs.conf"
[monitor:///var/log/tenx/app.log]
source = /var/log/app/app.log
index = your_logs_index
sourcetype = tenx_encoded
_meta = tenx_sourcetype::your:original:sourcetype

[monitor:///var/log/tenx/templates.log]
index = tenx_dml
sourcetype = tenx_dml_raw_json
```

`tenx_encoded` is the sourcetype the app expands. `_meta` adds the indexed field `tenx_sourcetype`, which holds the sourcetype the events have when sent raw, for example `XmlWinEventLog` or `aws:cloudtrail`. The app's `tx` macro reads it to apply that sourcetype's field extractions.

`source` gives the compact events the path of the original log, so that a search on that source finds them.

Where the stanzas are in an app of their own, such as `tenx_relay`, give the app to the user the forwarder runs as, then restart the forwarder:

```bash
chown -R "$(stat -c %U:%G /opt/splunkforwarder/var)" /opt/splunkforwarder/etc/apps/tenx_relay
```

The template records go to the `tenx_dml` index, from which the app fills its KV Store. Before the forwarder starts sending, create both indexes, `tenx_dml` and the compact index, where the events are indexed.

**4. Install the Log10x App** as in step 1 of the [setup](#setup).

## Receiver beside a heavy forwarder

Where Universal Forwarders send to a heavy forwarder, the Receiver can run on the heavy forwarder's host, and the Universal Forwarders stay as they are. No HTTP Event Collector or token is involved.

- The heavy forwarder parses the events with its add-ons and writes the chosen sourcetypes to its ingest actions file destination, one JSON line per event with its time, host, source, sourcetype and index.
- Fluent Bit on the same host reads those files, hands each event to the Receiver, and writes what comes back to a second folder, again one JSON line per event.
- The heavy forwarder reads that folder and sends the compact events to the indexers with its own outputs, each with the time, host, source and index it had.

Every other event goes to the indexers unchanged. Because files sit between the heavy forwarder and the Receiver, a stopped or slow Receiver does not hold up the heavy forwarder.

**1. Prerequisites.**

- A heavy forwarder that parses the chosen sourcetypes, with the add-ons that parse them installed and the add-ons' inputs disabled. The file destination works on Splunk 9.4 through 10.6.
- On the heavy forwarder's host: Docker, for Fluent Bit and the Receiver, and Python 3.9 or later, for the clean-up job.

**2. Write the chosen sourcetypes to a file destination.** In an app on the heavy forwarder, add the destination beside the existing `[tcpout]` groups, and route each chosen sourcetype to it:

```ini title="outputs.conf"
[rfs:tenx]
path = file:///opt/tenx/rfs
format = ndjson
compression = none
partitionBy = day, sourcetype
batchTimeout = 5
fs.timeBeforeClosingFileSecs = 30
```

```ini title="props.conf"
[XmlWinEventLog]
TRANSFORMS-zzz_tenx = tenx_route_file
```

```ini title="transforms.conf"
[tenx_route_file]
INGEST_EVAL = $pd:_destinationKey$=if(index=="<index>" AND isnull(tenx_sourcetype), "rfs:tenx", null())
```

`<index>` is the index the Universal Forwarders give the events. The route sends those events to the file only. An event the heavy forwarder reads back from the second folder carries `tenx_sourcetype`, so the route never takes it again.

Restart the heavy forwarder after the first install. Splunk writes one file per sourcetype and hour of events, under `/opt/tenx/rfs/year=<YYYY>/month=<MM>/day=<DD>/sourcetype=<sourcetype>/`. Only the user Splunk runs as can read these folders, so Fluent Bit runs as root or as that user.

Where one of the heavy forwarder's own rules sets the index before the route runs, route by sourcetype instead with `if(sourcetype=="XmlWinEventLog" AND isnull(tenx_sourcetype), "rfs:tenx", null())`. The events are then written with the index that rule set.

**3. Run Fluent Bit and the Receiver on the heavy forwarder's host.** Fluent Bit runs as two processes, each with its buffer on disk.

The first reads each sourcetype's folder and hands each event to the Receiver. The second writes what comes back to `/opt/tenx/compact`. Put these two files in `/opt/tenx/fluent-bit` for the first:

```ini title="fluent-bit.conf"
[SERVICE]
    Flush                      1
    Parsers_File               /fluent-bit/etc/parsers.conf
    HTTP_Server                On
    HTTP_Port                  2020
    storage.path               /opt/tenx/fluent-bit-state/storage
    storage.sync               normal
    storage.backlog.mem_limit  16M

[INPUT]
    Name               tail
    Path               /opt/tenx/rfs/*/*/*/sourcetype=XmlWinEventLog/*.ndjson
    Tag                rfs.win.*
    Parser             json
    Read_from_Head     true
    Refresh_Interval   1
    Buffer_Chunk_Size  64k
    Buffer_Max_Size    4M
    DB                 /opt/tenx/fluent-bit-state/tail_win.db
    Mem_Buf_Limit      16MB
    storage.type       filesystem

[OUTPUT]
    Name         forward
    Match        rfs.win.*
    Host         127.0.0.1
    Port         24224
    Retry_Limit  False
```

```ini title="parsers.conf"
[PARSER]
    Name    json
    Format  json
```

Put this one in `/opt/tenx/fluent-bit-back` for the second:

```ini title="fluent-bit.conf"
[SERVICE]
    Flush                      1
    HTTP_Server                On
    HTTP_Port                  2021
    storage.path               /opt/tenx/fluent-bit-state/storage-back
    storage.sync               normal
    storage.backlog.mem_limit  16M

[INPUT]
    Name          forward
    Listen        0.0.0.0
    Port          24225
    Tag_Prefix    tenx.
    storage.type  filesystem

[OUTPUT]
    Name         file
    Match        tenx.rfs.win.*
    Path         /opt/tenx/compact/events/win
    Format       plain
    Mkdir        On
    Retry_Limit  False

[OUTPUT]
    Name         file
    Match        tenx.tenx-template
    Path         /opt/tenx/compact/templates
    File         templates.ndjson
    Format       plain
    Mkdir        On
    Retry_Limit  False
```

`Format plain` writes each record as one JSON object: the time, host, source, sourcetype and index of the file destination's line, and the compact text in `event`. The template records go to `templates.ndjson`.

The tag `rfs.win.*` holds the path of the file Fluent Bit read, and with no `File` the output names each file after its tag. Each file in `/opt/tenx/compact/events/win` therefore holds the events of one file of the file destination.

Create the folders:

```sh
mkdir -p /opt/tenx/fluent-bit-state /opt/tenx/compact/events/win /opt/tenx/compact/templates
```

Start the Fluent Bit that writes the second folder, then the Receiver and the Fluent Bit that reads the files, both in its network:

```sh
docker run -d --name tenx-fluentbit-back \
  -v /opt/tenx/fluent-bit-back:/fluent-bit/etc:ro -v /opt/tenx/fluent-bit-state:/opt/tenx/fluent-bit-state \
  -v /opt/tenx/compact:/opt/tenx/compact fluent/fluent-bit:5.1.5
docker run -d --name tenx-receiver-win --network container:tenx-fluentbit-back log10x/edge-10x:1.1.183 \
  @run/input/forwarder/fluentbit @apps/receiver receiverOptimize true varMaxRecurIndexes 0 timestampZone UTC \
  timestampMaxPerObject 1 groupJoinLines false fluentbitInputPort 24224 fluentbitOutputHost 127.0.0.1 \
  fluentbitOutputPort 24225 fluentbitInputMessageField event @run/fields/windows-security-xml.yaml
docker run -d --name tenx-fluentbit --network container:tenx-fluentbit-back \
  -v /opt/tenx/fluent-bit:/fluent-bit/etc:ro -v /opt/tenx/fluent-bit-state:/opt/tenx/fluent-bit-state \
  -v /opt/tenx/rfs:/opt/tenx/rfs:ro fluent/fluent-bit:5.1.5
```

The Receiver and the Fluent Bit that reads the files run in the network of `tenx-fluentbit-back`, so restart both whenever it restarts.

The last argument, `@run/fields/windows-security-xml.yaml`, is the field profile of the source. With it, the Receiver writes each event's fields into its compact text as `key|value` pairs, the labelled form. The add-on's searches, event types and data models then read the fields the profile writes from the event as indexed.

Each Receiver takes the profile of its own source. The labelled [field profiles](https://doc.log10x.com/run/transform/fields/) are:

- `windows-security-xml.yaml`
- `windows-security-classic.yaml`: Windows Security events in classic text (sourcetype `WinEventLog`)
- `sysmon.yaml`: Sysmon
- `fortigate.yaml`: FortiGate
- `kubernetes-json.yaml`: Kubernetes JSON logs

`windows-security-classic.yaml` writes each line of the message under its section and key, such as `Subject.Account_Name` for the account name under `Subject:`. The Log10x App's search-time rules give the event the fields Splunk and the Windows add-on give its raw text. An event with a value that runs over several lines, such as a list of privileges, is sent whole.

`timestampZone UTC` reads a timestamp with no zone in its text as UTC. For a source that writes local time, such as a FortiGate set to its local zone, give the zone of the source instead, for example `timestampZone America/New_York`.

The Receiver writes the zone into the source's template records, and `tx` rebuilds the timestamp text in that zone. The zone applies to every source of the Receiver, so sources in different zones each go to a Receiver of their own, routed as in step 6.

**4. Read the second folder on the heavy forwarder.** Install the Log10x App's `_indexers` package on the heavy forwarder (see [What to Install on Each Tier](https://github.com/log-10x/splunk-app/blob/main/tenx-for-splunk/README.md#what-to-install-on-each-tier)).

In the app of step 2, monitor each Receiver's folder with the compact sourcetype of its events, and monitor the template records:

```ini title="inputs.conf"
[monitor:///opt/tenx/compact/events/win]
sourcetype = tenx_encoded
index = <index>
crcSalt = <SOURCE>

[monitor:///opt/tenx/compact/templates]
sourcetype = tenx_dml_raw_json
index = tenx_dml
crcSalt = <SOURCE>
```

Restart the heavy forwarder. On every file under `/opt/tenx/compact/events/`, the app's rule `tenx-record-unwrap` gives each event the time, host, source and index its line holds, sets `tenx_sourcetype` to its original sourcetype, and makes the compact text the event. The `index` above applies only to a line that names none.

For data models, add this line to `local/props.conf` of the Log10x App on the heavy forwarder. Each compact event is then indexed under its original sourcetype, with the fields its Receiver's profile writes:

```ini title="props.conf"
[tenx_encoded]
TRANSFORMS-tenx_type = tenx-original-sourcetype
```

Turn it on only where every Receiver runs a field profile, as [Compact Events Under the Original Sourcetype](https://github.com/log-10x/splunk-app/blob/main/tenx-for-splunk/README.md#compact-events-under-the-original-sourcetype) describes.

`crcSalt = <SOURCE>` makes the heavy forwarder read a file even when its first 256 bytes match those of a file it has already read, as two compact files can. Set it before the first file is read, because changing it later makes the heavy forwarder read every file again.

For a second folder elsewhere, see [Receiver Beside a Heavy Forwarder](https://github.com/log-10x/splunk-app/blob/main/tenx-for-splunk/README.md#receiver-beside-a-heavy-forwarder) in the app's README.

**5. Set up the indexers and the search head.** On the indexers, create the compact indexes and `tenx_dml`.

The indexers need nothing else from Log10x, because the heavy forwarder sends them parsed events. On the search head, install the Log10x App and the add-ons. Also create `tenx_dml` where the search head's own events are indexed, since the app writes copies of the templates there.

Create the indexes the events go to and restart the indexers before the first event is sent. The search below returns no row once every indexer has loaded them.

```spl
index=_internal sourcetype=splunkd component=IndexerService "unconfigured/disabled/deleted index" | stats count by host
```

**6. Choose the sourcetypes.** Each sourcetype needs the following on the heavy forwarder's host.

- On the heavy forwarder: a stanza in `props.conf` that names the route, and a monitor of its folder in `/opt/tenx/compact/events`.
- In Fluent Bit: a `tail` input on its folder, a `forward` output to a Receiver of its own on a port of its own, and a `file` output for its tag.

A Windows Universal Forwarder's event log input gives the sourcetype `XmlWinEventLog:Security`, which the Windows add-on renames to `XmlWinEventLog` on the heavy forwarder. Give `[XmlWinEventLog:Security]` the same `TRANSFORMS-zzz_tenx` line. Classic text events take it on `[WinEventLog:Security]`.

The route goes on the sourcetype the heavy forwarder receives, because Splunk picks the `props.conf` stanza before an add-on renames the sourcetype. The FortiGate add-on renames `fgt_log` to `fortigate_traffic` and its siblings, so the line goes on `[fgt_log]`. The file destination writes the renamed sourcetype, so the `tail` input reads `sourcetype=fortigate_traffic`.

**Several sources of one sourcetype.** Windows Security and Sysmon events both have the sourcetype `XmlWinEventLog`, so the file destination writes them to one folder, yet each takes the profile of its own source.

In the first `fluent-bit.conf`, a `rewrite_tag` filter gives each source a tag of its own by the `source` of its line, and each tag goes to a Receiver of its own. These outputs replace the `forward` output of step 3:

```ini title="fluent-bit.conf"
[FILTER]
    Name                    rewrite_tag
    Match                   rfs.win.*
    Rule                    $source ^XmlWinEventLog:Security$ win.security false
    Rule                    $source ^XmlWinEventLog:Microsoft-Windows-Sysmon/Operational$ win.sysmon false
    Emitter_Name            route_by_source
    Emitter_Storage.type    filesystem
    Emitter_Mem_Buf_Limit   0

[OUTPUT]
    Name         forward
    Match        win.security
    Host         127.0.0.1
    Port         24224
    Retry_Limit  False

[OUTPUT]
    Name         forward
    Match        win.sysmon
    Host         127.0.0.1
    Port         24234
    Retry_Limit  False

[OUTPUT]
    Name         forward
    Match        rfs.win.*
    Host         127.0.0.1
    Port         24225
    Tag          raw.win
    Retry_Limit  False
```

The last field of each rule, `false`, removes the event from its first tag, so a Security or Sysmon event goes only to its Receiver. An event of any other source, for example `XmlWinEventLog:System`, keeps its first tag. It goes straight to the Fluent Bit that writes the second folder, which writes it unchanged.

Start the second Receiver as in step 3, named `tenx-receiver-sysmon`, with `fluentbitInputPort 24234` and `@run/fields/sysmon.yaml` as its last argument. In the second Fluent Bit, replace the `file` output of the events with one that takes all three tags:

```ini title="fluent-bit.conf"
[OUTPUT]
    Name         file
    Match_Regex  ^tenx\.(win\.(security|sysmon)|raw\.win)$
    Path         /opt/tenx/compact/events/win
    Format       out_file
    Mkdir        On
    Retry_Limit  False
```

`Format out_file` writes each record on one line after its tag and time, and the app's rule `tenx-relay-line` reads that line before `tenx-record-unwrap` does. An event that went straight to the second Fluent Bit is indexed with its raw text, and `tx` returns it with the compact events.

**7. Check that it works.** Send a sample of the source a second time into a baseline index that the route does not take.

For example, read a copy of a file through a second monitor stanza with `crcSalt = <SOURCE>`. About a minute later, once the templates are in the KV store and the next knowledge bundle has taken them to the indexers, count the events of both indexes on the search head. Then compare the text and time of every event:

```spl
| tstats count where (index=<baseline index> OR index=<index>) host=<host> by index sourcetype
```

```spl
| multisearch [search index=<baseline index> host=<host> | eval arm="raw", m=md5(_raw . strftime(_time, "%s.%6N")) | fields arm m] [search index=<index> host=<host> `tx` | eval arm="10x", m=md5(_raw . strftime(_time, "%s.%6N")) | fields arm m] | stats count(eval(arm="raw")) as raw count(eval(arm="10x")) as tenx by m | stats sum(raw) as raw_events sum(tenx) as tenx_events sum(eval(min(raw,tenx))) as equal sum(eval(if(tenx>raw,tenx-raw,0))) as doubled sum(eval(if(raw>tenx,raw-tenx,0))) as lost
```

When every event arrived once with its text and time unchanged, `equal` is the same as both counts, and `doubled` and `lost` are 0. Before the templates reach the indexers, compact events come back unexpanded with `tenx_expand_refused` set to `no-template`, and every event counts as both doubled and lost.

**8. Delete the files that have been read.** Neither Splunk nor Fluent Bit deletes them.

A scheduled job on the heavy forwarder's host deletes the file destination's files, for example in `/etc/cron.d/tenx-rfs`:

```
*/10 * * * * root find /opt/tenx/rfs -name '*.ndjson' -mmin +<minutes> -delete
```

Set `<minutes>` above the longest time the Receivers may be stopped, because a file deleted before Fluent Bit has read it is lost.

The second folder takes a job of its own, which deletes a file only when the heavy forwarder has read it to the end and it has not changed for `<minutes>` minutes:

```sh title="/opt/tenx/compact-clean.sh"
status=$(curl -skf -K /opt/tenx/splunk-auth "https://localhost:8089/services/admin/inputstatus/TailingProcessor:FileStatus?output_mode=json") || {
  m="The clean-up deleted nothing: Splunk refused the login in /opt/tenx/splunk-auth or did not answer on port 8089."
  echo "$m" >&2
  logger -t tenx-compact-clean "$m" 2>/dev/null
  exit 1
}
printf '%s' "$status" | python3 -c 'import json, os, sys
for path, status in json.load(sys.stdin)["entry"][0]["content"]["inputs"].items():
    if (status.get("type") in ("open file", "finished reading", "done reading (batch)") and os.path.isfile(path)
            and status.get("file position") == os.path.getsize(path)):
        print(path)' > /opt/tenx/compact-finished.txt
find /opt/tenx/compact -type f -mmin +"$MINUTES" | grep -Fx -f /opt/tenx/compact-finished.txt |
  while read -r f; do rm -f "$f"; done
```

```
*/10 * * * * root MINUTES=<minutes> sh /opt/tenx/compact-clean.sh
```

The job signs in to Splunk as the user `tenx_cleanup`, whose role has the one capability `list_inputs`. When Splunk refuses that login, the job deletes nothing and writes a line to the system log.

??? tenx-config "Create the user and store its login"

    Run this block as root in your own terminal, in `bash`. It asks for the heavy forwarder's admin password, creates the user with a generated password, and does not store the admin password.

    ```bash
    (
      unset P N D; S=https://localhost:8089/services
      printf 'Splunk admin password: '; read -rs P; echo
      api() { printf 'user = "admin:%s"\n%s\n' "$(printf '%s' "$P" | sed 's/[\\"]/\\&/g')" "$D" | curl -skf -o /dev/null -K - "$@"; }
      api $S/authentication/current-context || { echo "Nothing was changed: Splunk refused the admin password or did not answer on port 8089. Run this again."; exit 1; }
      N="Tx1-$(head -c 30 /dev/urandom | base64 | tr -d '+/=\n')"
      api -X DELETE $S/authentication/users/tenx_cleanup
      api -d name=tenx_cleanup $S/authorization/roles
      if api -d capabilities=list_inputs $S/authorization/roles/tenx_cleanup \
        && D="data = \"password=$N\"" && api -d name=tenx_cleanup -d roles=tenx_cleanup $S/authentication/users && D= \
        && install -m 600 -o root /dev/null /opt/tenx/splunk-auth && printf 'user = "tenx_cleanup:%s"\n' "$N" > /opt/tenx/splunk-auth \
        && curl -skf -o /dev/null -K /opt/tenx/splunk-auth 'https://localhost:8089/services/admin/inputstatus/TailingProcessor:FileStatus?output_mode=json'
      then echo "Splunk accepts the login of tenx_cleanup; it is stored."
      else D=; rm -f /opt/tenx/splunk-auth; api -X DELETE $S/authentication/users/tenx_cleanup; api -X DELETE $S/authorization/roles/tenx_cleanup; echo "No login was stored: Splunk did not create the user tenx_cleanup or refused its login. Run this again."; fi
    )
    ```

    The login of `tenx_cleanup` goes to `/opt/tenx/splunk-auth`, which only root can read. To replace it, run the block again.

**Several Receivers for one sourcetype.** List the Receivers in an upstream file in `/opt/tenx/fluent-bit`, and in the sourcetype's `forward` output, replace `Host` and `Port` with `Upstream /fluent-bit/etc/receivers-win.conf`:

```ini title="receivers-win.conf"
[UPSTREAM]
    Name  receivers-win

[NODE]
    Name  receiver-win-1
    Host  127.0.0.1
    Port  24224

[NODE]
    Name  receiver-win-2
    Host  127.0.0.1
    Port  24227
```

Start the second Receiver as in step 3, named `tenx-receiver-win-2` and with `fluentbitInputPort 24227`.

**The heavy forwarder's own rules** apply before compaction: the file holds each event as its `SEDCMD`, `_raw` masks and other index-time rules left it. Events a `nullQueue` filter drops are not written. Fields that one of the heavy forwarder's own rules writes with `WRITE_META` are not on the compact events.

**A source that can be read only once**, such as an event log channel, gets its baseline from a clone on the heavy forwarder:

```ini title="transforms.conf"
[tenx_route_file]
INGEST_EVAL = $pd:_destinationKey$=if(index=="<index>" AND isnull(tenx_sourcetype), "rfs:tenx", null()), $pd:_doRouteClone$=if(index=="<index>" AND isnull(tenx_sourcetype), "true", null())
```

The heavy forwarder writes each event to the file and also sends it to the indexers raw, both copies in the index the Universal Forwarder gave it. In the searches of step 7, read the raw copies with `index=<index> NOT sourcetype::tenx_*` and the compact ones with `index=<index>` before `` `tx` ``.

A sender pointed at a Fluent Bit HEC input in front of the Receiver is compacted. A source that posts straight to Splunk's own HEC endpoint is not compacted.

With indexer acknowledgement on the heavy forwarder's output to the indexers (`useACK = true`), an indexer restart loses no compact event. A block whose acknowledgement is lost in the restart is sent again, and its events are indexed twice.

After a Receiver is stopped and started, Fluent Bit sends the records that waited on its retry schedule. The wait between tries grows, so their compact events can arrive minutes after the Receiver is back.

Each Receiver reads up to 2 MB a second by default (`forwarderInputBytesLimit`), and records that arrive faster wait in Fluent Bit's buffer on disk. For a sourcetype that sends more, raise the limit, set it to 0 for no byte limit, or add Receivers as above.

**Switching it off.** Remove the `TRANSFORMS-zzz_tenx` lines from the heavy forwarder's `props.conf` and restart it. The chosen sourcetypes then go to the indexers raw, and no new file reaches `/opt/tenx/rfs`.

Once the files in `/opt/tenx/compact/events` stop changing and the heavy forwarder has read them to the end, stop Fluent Bit and the Receivers.

??? tenx-rollback "Remove the clean-up job and its user"

    Run this block as root in your own terminal, in `bash`, once the files are read. It asks for the heavy forwarder's admin password and removes the user and the role.

    ```bash
    (
      unset P N D; S=https://localhost:8089/services
      printf 'Splunk admin password: '; read -rs P; echo
      api() { printf 'user = "admin:%s"\n%s\n' "$(printf '%s' "$P" | sed 's/[\\"]/\\&/g')" "$D" | curl -skf -o /dev/null -K - "$@"; }
      api $S/authentication/current-context || { echo "Nothing was changed: Splunk refused the admin password or did not answer on port 8089. Run this again."; exit 1; }
      api -X DELETE $S/authentication/users/tenx_cleanup; api -X DELETE $S/authorization/roles/tenx_cleanup
      if api $S/authentication/users/tenx_cleanup || api $S/authorization/roles/tenx_cleanup; then echo "The user or the role tenx_cleanup is still there. Run this again."; else echo "The user and the role tenx_cleanup are removed."; fi
    )
    ```

    Then delete the job and the stored login:

    ```bash
    rm -f /etc/cron.d/tenx-rfs /opt/tenx/compact-clean.sh /opt/tenx/compact-finished.txt /opt/tenx/splunk-auth
    ```

Keep the Log10x App on the search head for the compact events already indexed. A `tx` search over an index that also holds raw events warns that it leaves them out. Name them in the app's `tenx-raw-events` macro to return both.
