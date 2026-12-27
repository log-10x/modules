---
icon: material/greater-than
---

`TA-tenx-pipe` is an add-on for the Splunk Universal Forwarder. The forwarder starts it, and it reads the log files named in a stanza and hands [compact](https://doc.log10x.com/apps/receiver/compact/splunk/) events to the forwarder, which sends them with its own outputs.

It needs no Docker, no Fluent Bit, no root access and no Java on the host.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📝 Log Files</div><div style='font-size: 10px;'>named in a stanza</div>"] --> B["<div style='font-size: 14px;'>🔌 TA-tenx-pipe</div><div style='font-size: 10px;'>10x Engine</div>"]
    B --> C["<div style='font-size: 14px;'>📤 Splunk UF</div><div style='font-size: 10px;'>its own outputs</div>"]
    C --> D["<div style='font-size: 14px;'>🔍 Splunk</div><div style='font-size: 10px;'>Indexers</div>"]

    classDef logs fill:#2563eb,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef engine fill:#7c3aed,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef uf fill:#0891b2,stroke:#0e7490,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef splunk fill:#16a34a,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A logs
    class B engine
    class C uf
    class D splunk
```

</div>

## Requirements

- Linux on x86_64. For Windows hosts, see [Windows hosts](#file-relay).
- Splunk Universal Forwarder 10.4.3, or a [heavy forwarder](#receiver-beside-a-heavy-forwarder) of the same version.
- The user the forwarder runs as can read the log files and search their folders.
- The forwarder runs as a user other than root.
- For each source stanza, memory for its engine, whose heap can grow to 1 GB.
- For each source stanza, disk space for events that wait for the forwarder, up to 1 GB by default.

## Setup

??? tenx-step-deploy "Step 1: Prepare Splunk"

    Create two indexes on the indexers:

    - `tenx_dml` holds the templates from which compact events are expanded.
    - An index of any name holds the compact events. The examples below call it `app_compact`.

    Install the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) on the search heads and on the instances that parse the events, which are the indexers or a heavy forwarder in front of them.

??? tenx-deploy "Step 2: Install the add-on"

    Download the add-on and extract it into the forwarder's apps folder, as the user the forwarder runs as:

    ```bash
    curl -LO https://github.com/log-10x/pipeline-releases/releases/download/<version>/TA-tenx-pipe-<version>-linux-x86_64.tar.gz
    echo "<sha256>  TA-tenx-pipe-<version>-linux-x86_64.tar.gz" | sha256sum -c \
      && tar -xzf TA-tenx-pipe-<version>-linux-x86_64.tar.gz -C "$SPLUNK_HOME/etc/apps"
    mkdir -p "$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local"
    ```

    `<version>` is an engine release from the [releases](https://github.com/log-10x/pipeline-releases/releases) page, and `<sha256>` is the checksum that page shows beside the archive.

    On a deployment server, use `$SPLUNK_HOME/etc/deployment-apps` in place of `$SPLUNK_HOME/etc/apps`.

    The extracted folder `TA-tenx-pipe` must hold the folder `engine`. The add-on's source folder on GitHub does not have it, and the input does not start without it.

??? tenx-step-config "Step 3: Add the stanzas"

    Create `$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local/inputs.conf` with the template stanza and a stanza for each source:

    === "One line per event"

        ```ini title="inputs.conf"
        [tenx_pipe://templates]
        disabled = 0

        [tenx_pipe://app]
        path = /var/log/app/*.log
        index = app_compact
        _meta = tenx_sourcetype::<original sourcetype>
        ```

    === "Multi-line events"

        ```ini title="inputs.conf"
        [tenx_pipe://templates]
        disabled = 0

        [tenx_pipe://app]
        path = /var/log/app/*.log
        index = app_compact
        _meta = tenx_sourcetype::<original sourcetype>
        event_start = ^\d{4}-\d{2}-\d{2}
        ```

    If a deployment server installs the add-on, create the file in `etc/deployment-apps/TA-tenx-pipe/local` on that server. Each push replaces the whole add-on folder on the forwarder, `local` included.

    With the `_meta` line, the app applies the search-time field extractions of the original sourcetype to the expanded events.

    If the forwarder already monitors these files, disable that `[monitor://...]` stanza. Otherwise each line is indexed twice.

    These settings go in a source stanza:

    | Name | Meaning | Default |
    |------|---------|---------|
    | `path` | An absolute file path, or a pattern with `*`, `?` or `[..]` | Required. With `format = rfs`, the files under `/opt/tenx/rfs` |
    | `format` | `text`, or `rfs` for the files of a [heavy forwarder](#receiver-beside-a-heavy-forwarder) | `text` |
    | `index` | The index for the compact events | The forwarder's default index |
    | `host` | The host of each event | The forwarder's host name |
    | `start` | Where the first start reads existing files: `end` or `head` | `end`. With `format = rfs`, `head` |
    | `read_limit` | The most bytes read from the files in a second, such as `20M`. `0` sets no limit | `2M` |
    | `event_start` | A Java regular expression found in the first line of each event. Other lines join the event before them | Each line is an event |
    | `fields` | The source's [field profile](https://doc.log10x.com/run/transform/fields/), such as `sysmon` | None |

    These settings go in `[tenx_pipe://templates]`:

    | Name | Meaning | Default |
    |------|---------|---------|
    | `buffer_limit` | The most disk space the waiting events of each source stanza can take, at least `32M` | `1G` |
    | `replay` | Seconds of events to send again after a hard kill, or a restart while no indexer is connected | `5` |
    | `engine` | The folder of the engine | `engine` in the add-on |

??? tenx-run "Step 4: Restart the forwarder"

    Run this as the user the forwarder runs as:

    ```bash
    "$SPLUNK_HOME/bin/splunk" restart
    ```

    If a deployment server installs the add-on, set `restartSplunkd = true` for it, because the add-on starts only after a restart:

    ```ini title="serverclass.conf"
    [serverClass:<server class>:app:TA-tenx-pipe]
    restartSplunkd = true
    ```

??? tenx-validate "Step 5: Check the result"

    Write a new line to one of the log files, then search the compact index with the app's `tx` macro:

    ```spl
    index=app_compact `tx`
    ```

    The events come back as their original text. An event that is still compact is waiting for its template, which the app loads every 5 minutes.

    If no event arrives, look for the add-on's messages on the forwarder:

    ```bash
    grep tenx_pipe "$SPLUNK_HOME/var/log/splunk/splunkd.log"
    ```

<a id="receiver-beside-a-heavy-forwarder"></a>

## Heavy forwarder

The add-on can also run on a heavy forwarder. The heavy forwarder writes the chosen events to an ingest actions file destination, and the add-on reads those files. Each event keeps its time, host, source and index.

!!! warning "Keep free space on the disk of the file destination"

    When that disk is full, Splunk loses events and may not report it. Set an alert that fires well before the disk is full.

??? tenx-step-deploy "Step 1: Prepare the heavy forwarder"

    Create the indexes as in step 1 of the [setup](#setup). Then install the Log10x App and `TA-tenx-pipe` on the heavy forwarder.

    Put `/opt/tenx/rfs` on a disk of its own where possible. When that disk is full, Splunk loses only events that are routed to it.

    Size the disk for twice the raw volume of the routed sourcetypes over the longest stop of the add-on or the indexers plus 130 minutes.

    Create the folder of the file destination, and give it to the user Splunk runs as, here `splunk`:

    ```bash
    mkdir -p /opt/tenx/rfs
    chown splunk: /opt/tenx/rfs
    ```

??? tenx-step-config "Step 2: Route the events to files"

    The route goes on the first heavy forwarder the events pass through. It does not apply to events that another heavy forwarder has already parsed.

    Put these files in the `local` folder of an app on the heavy forwarder. This example takes the sourcetype `XmlWinEventLog` in the index `<index>`:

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
    # $pd:_destinationKey$ is the key in which Splunk's ingest actions name the destination of an event.
    [tenx_route_file]
    INGEST_EVAL = $pd:_destinationKey$=if(index=="<index>" AND isnull(tenx_sourcetype), "rfs:tenx", null())
    ```

    Keep `isnull(tenx_sourcetype)`. Compact events carry that field, and the condition stops them from going to the files again.

    The heavy forwarder's masks, `nullQueue` filters and index routing for the sourcetype take effect before the events are written to the files.

    `<index>` is the index the events already have on the heavy forwarder. If its rules route events to other indexes, name every index in the condition. Events in an index it does not name go to the indexers raw.

    Events that a forwarder sends with no `index` setting carry the index name `default`, and the indexers store them in `main`. For `main`, name both:

    ```ini title="transforms.conf"
    [tenx_route_file]
    INGEST_EVAL = $pd:_destinationKey$=if((index=="main" OR index=="default") AND isnull(tenx_sourcetype), "rfs:tenx", null())
    ```

    Name the sourcetype the heavy forwarder receives. If an add-on renames it, use the name from before the change.

??? tenx-run "Step 3: Add the stanza and restart"

    Create `$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local/inputs.conf`, then restart the heavy forwarder:

    ```ini title="inputs.conf"
    [tenx_pipe://templates]
    disabled = 0

    [tenx_pipe://files]
    format = rfs
    index = <index>
    ```

    The stanza reads every sourcetype under `/opt/tenx/rfs`. It takes no `_meta` line, because each event brings its own sourcetype.

    To give one sourcetype a field profile, add a stanza with its own `path` and `fields`. Its files must not match the `path` of another stanza.

??? tenx-config "Step 4: Delete the files that have been read"

    Splunk does not delete the files, and neither does the add-on. Schedule a job that deletes the files the add-on has read.

    Create these two files. They are for Splunk in `/opt/splunk` and the stanza `[tenx_pipe://files]`:

    ```bash title="/opt/tenx/rfs.sh"
    #!/bin/sh
    # Compares the event files with the read positions the Log10x add-on saves. A line a full disk cut at the end of a file does not count.
    #   unread           lists the files the add-on has not read to the end
    #   clean <minutes>  deletes the files the add-on has read that are older than <minutes>
    files=/opt/tenx/rfs
    positions=/opt/splunk/var/lib/splunk/modinputs/tenx_pipe/files/positions
    [ -r "$positions" ] || { echo "Cannot read $positions, so no file counts as read."; exit 1; }
    cd "$files" || exit 1
    list() {
      want=$1; shift
      find "$files" -name '*.ndjson' "$@" -printf '%s %p\n' | awk '
        !files { n = $2; sub(/!$/, "", n); read[substr($0, index($0, "/"))] = n; next }
        { n = $1; sub(/^[0-9]+ /, ""); print n - read[$0], $0 }' "$positions" files=1 - |
      while read -r rest f; do
        done=0
        if [ "$rest" -eq 0 ]; then done=1
        elif [ "$rest" -gt 0 ] && [ "$rest" -lt 1048576 ] && [ "$(tail -c "$rest" "$f" | wc -l)" -eq 0 ]; then done=1; fi
        [ $done -ne "$want" ] || printf '%s\n' "$f"
      done
    }
    case $1 in
      unread) list 0 ;;
      clean) list 1 -mmin "+$2" | while IFS= read -r f; do rm -f -- "$f"; done ;;
      *) echo "Usage: $0 unread | clean <minutes>"; exit 2 ;;
    esac
    ```

    ``` title="/etc/cron.d/tenx-rfs"
    */10 * * * * root sudo -u "$(stat -c \%U /opt/splunk/var)" sh /opt/tenx/rfs.sh clean 60
    ```

    Cron runs the job only when root owns its file and no other user can write to it:

    ```bash
    chown root: /opt/tenx/rfs.sh /etc/cron.d/tenx-rfs
    chmod 644 /opt/tenx/rfs.sh /etc/cron.d/tenx-rfs
    ```

    Every ten minutes the job deletes files older than 60 minutes once the add-on has read them. When it cannot read the saved positions, it deletes nothing.

    Files the add-on has not read stay, and they fill the disk while the add-on is stopped. In an indexer outage the add-on stops reading at `buffer_limit`.

    To list the files that have not been read to the end, run `sh /opt/tenx/rfs.sh unread` as the user Splunk runs as.

    For each further stanza, add a copy of the script under another name, with the stanza's name in place of `files` in the `positions=` line, and a job that runs it.

??? tenx-monitoring "Step 5: Monitor the disk and the add-on"

    Run both lines every few minutes from the host's monitoring, and alert when one fails. Set `20480`, in MB, to twice the raw volume that arrives in the time needed to react:

    ```bash
    df -Pm /opt/tenx/rfs | awk 'END { print $4 " MB free"; exit $4 < 20480 }'
    pgrep -f '^/opt/splunk/etc/apps/[T]A-tenx-pipe/engine/tenx ' > /dev/null && echo "The add-on runs." || { echo "The add-on does not run."; false; }
    ```

    - **The add-on does not run:** read the lines with `tenx_pipe` in `$SPLUNK_HOME/var/log/splunk/splunkd.log`, then restart the heavy forwarder, which starts the add-on.
    - **The disk fills up:** take the route off. Remove the `props.conf` stanza of step 2 and restart the heavy forwarder. New events then go to the indexers raw, and the add-on reads the files that are there.

??? tenx-validate "Step 6: Check the result"

    More than ten minutes after the restart, count the compact and the raw events of the last ten minutes:

    ```spl
    | tstats count as total count(tenx_sourcetype) as compact where index=* (sourcetype="XmlWinEventLog" OR tenx_sourcetype="XmlWinEventLog") _index_earliest=-10m earliest=0 by index | eval raw=total-compact | table index compact raw
    ```

    Each index with these events has a row, with `compact` above 0 and `raw` 0. Raw events are in an index the condition does not name, or do not pass through this heavy forwarder.

<a id="file-relay"></a>

## Windows hosts

The add-on runs on Linux only. For Windows events, run it on a Linux [heavy forwarder](#receiver-beside-a-heavy-forwarder) that receives them.

That route takes events with the sourcetypes `XmlWinEventLog` and `WinEventLog`, and an event of several lines stays one event. For `WinEventLog`, add a `[WinEventLog]` stanza to `props.conf` with the same `TRANSFORMS-zzz_tenx` line.

## Restarts and outages

The add-on keeps its read positions, and the events that wait for the forwarder, in `$SPLUNK_HOME/var/lib/splunk/modinputs/tenx_pipe`. Do not delete this folder while the add-on is in use.

- **Restart:** the add-on goes on from its saved positions. No line is lost, and lines being sent at that moment can arrive twice.
- **Restart while the indexer is unreachable:** no line is lost, and some of the last lines can arrive twice.
- **Hard kill:** the lines of the last `replay` seconds are sent again. On a slow link, raise `replay`, or older lines can be lost.
- **Indexer outage:** events wait on disk. At `buffer_limit` the add-on stops reading, and it goes on when there is room.
- **HTTP output:** with `[httpout]` the add-on does not see an outage, so events do not wait on its disk.

## Limits

- Each source stanza runs its own engine, with a heap of up to 1 GB. A stanza can match many files.
- A file that two stanzas match is indexed twice.
- The forwarder must log at the level `INFO`, its default. The add-on learns from `splunkd.log` where the forwarder sends.
- The forwarder must connect to its indexers directly. Through a SOCKS proxy the add-on sees no connection, and the events wait on disk.
- Symbolic links that `path` matches are followed. Anyone who can create files there can have any file the forwarder's user can read sent to Splunk.
- A file created and renamed within a second, or while the forwarder is stopped, is not read unless `path` matches its new name.
- Lines written to a renamed file more than a minute after its last write are not read, unless `path` matches its new name.
- With `start = end`, a log folder created after the first start has its files read from their end. Use `head` to read them whole.
- With a pattern in the folder part, such as `/var/log/*/app.log`, this applies to `/var/log`. Files in folders that appear later are read from their beginning.
- If the log folder is an empty mount point at the first start, files that appear in it are read from their beginning.
- On a network file system, a file can be read again from its start, and text that fills a gap already read is not sent.
- A rotated file that is already compressed is not read. Choose a `path` that does not match compressed files.
- `path` must match only files that programs append to. A file whose last bytes change in place is read again from its start each time.
- A line longer than 1 MB arrives as several events, with a message in `splunkd.log`.
- Index-time rules for the original sourcetype, such as masks and `nullQueue` filters, do not apply to compact events.
