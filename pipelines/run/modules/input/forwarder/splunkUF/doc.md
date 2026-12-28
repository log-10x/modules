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

Run every command as the user that the Universal Forwarder, or Splunk, runs as on that host. None needs root, except the restart of a systemd unit on a host that keeps it to root.

The lines that restart Splunk use systemd where a systemd unit runs it. On a host where only root may do that, they print the one line for root to run.

??? tenx-step-deploy "Step 1: Prepare Splunk"

    Create two indexes on the indexers:

    - `tenx_dml` holds the templates from which compact events are expanded.
    - An index of any name holds the compact events. The examples below call it `app_compact`.

    Install the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) on the search heads and on the instances that parse the events, which are the indexers or a heavy forwarder in front of them.

??? tenx-deploy "Step 2: Install the add-on"

    Download the add-on and extract it into the forwarder's apps folder. A download or a checksum that fails stops the block:

    ```bash
    sum="<sha256>  /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz"
    { echo "$sum" | sha256sum -c > /dev/null 2>&1 || curl -fL -o /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz https://github.com/log-10x/pipeline-releases/releases/download/<version>/TA-tenx-pipe-<version>-linux-x86_64.tar.gz; } \
      && echo "$sum" | sha256sum -c \
      && tar -xzf /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz -C "$SPLUNK_HOME/etc/apps" \
      && mkdir -p "$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local" \
      && rm -f /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz
    ```

    `<version>` is an engine release from the [releases](https://github.com/log-10x/pipeline-releases/releases) page, and `<sha256>` is the checksum that page shows beside the archive.

    If the host has no outbound route, download the archive on another machine and copy it to `/tmp`. The block then skips the download.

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

    If the forwarder already monitors these files, leave that `[monitor://...]` stanza on until step 5, so that no line is lost at the switch.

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

    Set `SPLUNK_HOME` to the forwarder's folder, such as `/opt/splunkforwarder`, and run this as the user the forwarder runs as:

    ```bash
    unit=$(sed -n 's/^SPLUNK_SERVER_NAME *= *//p' "$SPLUNK_HOME"/etc/splunk-launch.conf | tail -n 1)
    if [ -z "$unit" ] || ! systemctl show -p LoadState "$unit" 2> /dev/null | grep -qx LoadState=loaded; then "$SPLUNK_HOME"/bin/splunk restart
    elif ! systemctl --no-ask-password restart "$unit"; then
      echo "This host did not let $(id -un) restart the systemd unit $unit. Run this line as root, then go on: systemctl restart $unit"; false
    fi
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

    If the forwarder also monitors these files, disable that `[monitor://...]` stanza once the compact events arrive, and restart the forwarder as in step 4.

    From the restart that started the add-on to this one, each new line reaches Splunk raw and compact, so a count over that window counts it twice. Where root runs this last restart, the window lasts until then.

<a id="receiver-beside-a-heavy-forwarder"></a>

## Heavy forwarder

The add-on can also run on a heavy forwarder. The heavy forwarder writes the chosen events to files through an ingest actions file destination, and the add-on reads these event files. Each event keeps its time, host, source and index.

!!! warning "Keep free space on the disk of the event files"

    The file destination of the route writes the events to files. A guard turns the route off when the disk of the event files runs low: the route stays off, and new events arrive raw, until `rfs.sh on` is run.

    Where the guard does not run, or that disk fills faster than the guard works, Splunk loses events and may not report it.

These steps are for Splunk in `/opt/splunk` and the stanza `[tenx_pipe://files]`. The route has been run on Splunk 10.4.3 and on no other version.

Run every command of these steps as the user Splunk runs as on that host. None needs root, except the optional mount of a disk, and the restart of a systemd unit on a host that keeps it to root.

The lines that restart Splunk use systemd where a systemd unit runs it. On a host where only root may do that, they print the one line for root to run.

??? tenx-step-deploy "Step 1: Prepare the heavy forwarder"

    Create the indexes as in step 1 of the [setup](#setup). Then install the Log10x App on the heavy forwarder.

    Install the add-on, and create the folders of the two apps. `<version>` and `<sha256>` are those of step 2 of the setup:

    ```bash
    sum="<sha256>  /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz"
    { echo "$sum" | sha256sum -c > /dev/null 2>&1 || curl -fL -o /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz https://github.com/log-10x/pipeline-releases/releases/download/<version>/TA-tenx-pipe-<version>-linux-x86_64.tar.gz; } \
      && echo "$sum" | sha256sum -c \
      && tar -xzf /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz -C /opt/splunk/etc/apps \
      && mkdir -p /opt/splunk/etc/apps/TA-tenx-pipe/local /opt/splunk/etc/apps/tenx_route/local /opt/splunk/etc/apps/tenx_route/bin \
      && rm -f /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz
    ```

    If the heavy forwarder has no outbound route, download the archive on another machine and copy it to `/tmp`. The block then skips the download.

    Create the folder of the event files. The block also prints the free space of its disk:

    ```bash
    mkdir -p /opt/splunk/var/tenx_rfs && df -h /opt/splunk/var/tenx_rfs
    ```

    When the disk of the event files is full, Splunk loses events and may not report it, and any other program that writes to the same disk fails too.

    The free space the disk needs is the sum of three:

    1. Twice the raw volume the routed sourcetypes bring during the longest stop of the add-on or the indexers.
    2. Twice the raw volume they bring in 130 minutes, the longest a file stays without a stop. A file takes events for up to 60, is kept 60 more, and the clean-up runs every 10.
    3. The guard's 2 GB. On the disk of Splunk's indexes add Splunk's `minFreeSpace`, 5 GB as shipped, because Splunk pauses indexing and starts no search below it.

    With 10 GB raw a day and a stop of 6 hours, that is 5 GB, 1.8 GB and 2 GB, so about 9 GB on a disk of its own.

    **Optional, and as root because mounting a disk takes root:** put the event files on a disk of their own. A full disk of event files then leaves the disk of Splunk free, and the size of the disk is known. Mount it before the restart in step 4:

    ```bash
    mount <device> /opt/splunk/var/tenx_rfs && chown "$(stat -c %U:%G /opt/splunk/var)" /opt/splunk/var/tenx_rfs
    ```

    Add the mount to `/etc/fstab`, so that it is there before Splunk starts.

??? tenx-config "Step 2: Set up the guard and the clean-up"

    The guard turns the route off when the disk of the event files runs low, with no restart. New events then go to the indexers raw.

    The clean-up deletes files older than 60 minutes once the add-on has read them. Neither Splunk nor the add-on deletes the files.

    Create these two files:

    ```bash title="/opt/splunk/etc/apps/tenx_route/bin/rfs.sh"
    #!/bin/sh
    # Turns the route to the Log10x add-on on and off, and deletes the event files the add-on has read. splunkd runs guard and clean as scripted inputs.
    #   guard            for a minute, turns the route off when the disk has less than the floor free
    #   on, off          turns the route on or off, with no restart
    #   state            prints whether the route is on, and fails when it is off or the guard has stopped
    #   unread           lists the files the add-on has not read to the end
    #   clean <minutes>  deletes the files the add-on has read that are older than <minutes>
    # The floor in MB. Splunk pauses indexing and starts no search when the disk of its indexes has less free than minFreeSpace, so on that disk the floor is counted from there.
    floor=2048
    files=/opt/splunk/var/tenx_rfs
    switch=/opt/splunk/etc/apps/tenx_route/lookups/tenx_route.csv
    stamp=/opt/splunk/etc/apps/tenx_route/lookups/tenx_route.stamp
    log=/opt/splunk/var/log/splunk/tenx_route.log
    positions=/opt/splunk/var/lib/splunk/modinputs/tenx_pipe/files/positions
    cd / || exit 1
    free() { df -Pm "$files" 2>/dev/null | awk 'END { print $4 + 0 }'; }
    disk() { df -Pm "$1" 2>/dev/null | awk 'END { print $1, $NF }'; }
    set_floor() {
      [ "$(disk "$files")" = "$(disk /opt/splunk/var/lib/splunk)" ] || return
      min=$(/opt/splunk/bin/splunk btool server list diskUsage 2>/dev/null | awk '$1 == "minFreeSpace" { print $3 }')
      size=$(df -Pm "$files" | awk 'END { print $2 + 0 }')
      floor=$(echo "${min:-5000}" | awk -v floor="$floor" -v size="$size" '{ print int(floor + (/%$/ ? size * $1 / 100 : $1)) }')
    }
    low() { [ "$(free)" -lt "$floor" ]; }
    is_on() { grep -qx 'tenx,on' "$switch" 2>/dev/null; }
    turn() {
      mkdir -p "${switch%/*}" && printf 'route,state\ntenx,%s\n' "$1" > "$switch.new" && mv -f "$switch.new" "$switch" || exit 1
      echo "$(date '+%Y-%m-%d %H:%M:%S %z') level=$2 route=$1 free_mb=$(free) floor_mb=$floor message=\"$3\"" >> "$log"
    }
    # A last line that a full disk cut short counts as read.
    list() {
      want=$1; shift
      find "$files" -name '*.ndjson' "$@" -printf '%s %p\n' 2>/dev/null | awk '
        !files { n = $2; sub(/!$/, "", n); read[substr($0, index($0, "/"))] = n; next }
        { n = $1; sub(/^[0-9]+ /, ""); print n - read[$0], $0 }' "$positions" files=1 - |
      while read -r rest f; do
        done=0
        if [ "$rest" -eq 0 ]; then done=1
        elif [ "$rest" -gt 0 ] && [ "$rest" -lt 1048576 ] && [ "$(tail -c "$rest" "$f" | wc -l)" -eq 0 ]; then done=1; fi
        [ $done -ne "$want" ] || printf '%s\n' "$f"
      done
    }
    case $1 in unread | clean) [ -n "$(find "$files" -name '*.ndjson' 2>/dev/null | head -n 1)" ] || exit 0
        [ -r "$positions" ] || { echo "Cannot read $positions, so no file counts as read."; exit 1; } ;;
      *) set_floor ;; esac
    case $1 in
      guard) for i in 1 2 3 4 5 6; do
          if is_on && low; then turn off ERROR "The disk of the event files is low, so new events go to the indexers raw."; fi
          touch "$stamp"
          [ $i = 6 ] || sleep 10
        done ;;
      on) if low; then echo "Not turned on: $(free) MB free, and the floor is $floor MB."; exit 1; fi
        turn on INFO "New events go to the Log10x add-on."; touch "$stamp"; sh "$0" state ;;
      off) turn off WARN "Turned off by hand, so new events go to the indexers raw."; sh "$0" state || true ;;
      state) is_on && now=on || now=off
        if [ -z "$(find "$stamp" -mmin -3 2>/dev/null)" ]; then
          echo "The guard has not run for 3 minutes. splunkd runs it as a scripted input of the app tenx_route: check that Splunk runs, that the input is not disabled, and the lines with rfs.sh in /opt/splunk/var/log/splunk/splunkd.log. The route is $now."; exit 1
        fi
        echo "The route is $now. $(free) MB free, and the guard turns it off below $floor MB."; [ $now = on ] ;;
      unread) list 0 ;;
      clean) list 1 -mmin "+$2" | while IFS= read -r f; do rm -f -- "$f"; done ;;
      *) echo "Usage: $0 guard | on | off | state | unread | clean <minutes>"; exit 2 ;;
    esac
    ```

    ```ini title="/opt/splunk/etc/apps/tenx_route/local/inputs.conf"
    # splunkd runs the guard, which looks at the disk every 10 seconds.
    [script://./bin/rfs.sh guard]
    interval = 60
    index = _internal
    sourcetype = tenx_route
    disabled = 0

    # splunkd runs the clean-up every ten minutes.
    [script://./bin/rfs.sh clean 60]
    interval = 600
    index = _internal
    sourcetype = tenx_route
    disabled = 0
    ```

    Splunk starts the guard and the clean-up at the restart in step 4, and runs them as long as it runs.

    Make the script executable. The last line writes the state `on` to `tenx_route.csv`, which the route of the next step reads:

    ```bash
    chmod u+x /opt/splunk/etc/apps/tenx_route/bin/rfs.sh
    sh /opt/splunk/etc/apps/tenx_route/bin/rfs.sh on
    ```

    The guard acts below 2048 MB free. Turning the route off takes up to 30 seconds, and half of the 2048 MB over 30 seconds is 34 MB of event files a second. For a faster source, raise `floor` in `rfs.sh`.

    On the disk of Splunk's indexes the guard adds Splunk's `minFreeSpace` to that, so that it acts before Splunk pauses indexing there.

    The guard reads the free space of the disk that holds `/opt/splunk/var/tenx_rfs`, also where `/opt/splunk` is on the same disk. The guard does not act when a separate disk of `/opt/splunk` is full, when a disk is out of inodes or over a quota, or when a disk fails.

    Files the add-on has not read stay on the disk. In an indexer outage the add-on stops reading at `buffer_limit`.

    For each further stanza, add a copy of the script under another name, with the stanza's name in place of `files` in the `positions=` line. Make the copy executable, and add a `clean` stanza that runs it to the `inputs.conf` of `tenx_route`.

??? tenx-step-config "Step 3: Route the events to files"

    The route goes on the first heavy forwarder the events pass through. It does not apply to events that another heavy forwarder has already parsed.

    The route is for a sourcetype with no ingest actions ruleset or destination of its own.

    Create these files. This example takes the sourcetype `XmlWinEventLog` in the index `<index>`:

    ```ini title="/opt/splunk/etc/apps/tenx_route/local/outputs.conf"
    [rfs:tenx]
    path = file:///opt/splunk/var/tenx_rfs
    format = ndjson
    compression = none
    partitionBy = day, sourcetype
    batchTimeout = 5
    fs.timeBeforeClosingFileSecs = 30
    ```

    ```ini title="/opt/splunk/etc/apps/tenx_route/local/props.conf"
    [XmlWinEventLog]
    TRANSFORMS-zzz_tenx = tenx_route_file

    [XmlWinEventLog:Security]
    TRANSFORMS-zzz_tenx = tenx_route_file
    ```

    ```ini title="/opt/splunk/etc/apps/tenx_route/local/transforms.conf"
    # The index in the condition is the one the events of XmlWinEventLog already have. The compact events stay in it.
    # $pd:_destinationKey$ names the destination of an event. Splunk's ingest actions write the same key in the route rules they generate in transforms.conf.
    [tenx_route_file]
    INGEST_EVAL = $pd:_destinationKey$=if(index=="<index>" AND isnull(tenx_sourcetype) AND json_extract(lookup("tenx_route", json_object("route", "tenx"), json_array("state")), "state")=="on", "rfs:tenx", null())

    # The lookup that says whether the route is on. When Splunk cannot read it, the events go to the indexers raw.
    [tenx_route]
    filename = tenx_route.csv
    ```

    ```ini title="/opt/splunk/etc/apps/tenx_route/local/limits.conf"
    # How often, in seconds, Splunk reads the lookup files of index-time rules again. One of them is tenx_route.csv, which says whether the route is on.
    # The setting applies to the whole forwarder: every lookup file that an index-time rule reads with lookup() is then read again every 10 seconds.
    [lookup]
    ingest_lookup_refresh_period_secs = 10
    ```

    `limits.conf` applies to the whole forwarder: every lookup file that an index-time rule reads with `lookup()` is then read again every 10 seconds.

    Keep `isnull(tenx_sourcetype)`. Compact events carry that field, and the condition stops them from going to the files again.

    The heavy forwarder's masks, `nullQueue` filters and index routing for the sourcetype take effect before the events are written to the files.

    `<index>` is the index the events already have on the heavy forwarder. Events in an index the condition does not name go to the indexers raw. These cases need two names in the index part of the condition:

    - **Rules that route events to another index:** write `(index=="<index>" OR index=="<other index>")`, and add that index to the app's `tenx-events` macro.
    - **Events in `main`:** write `(index=="main" OR index=="default")`. Events that a forwarder sends with no `index` setting carry the name `default`, and the indexers store them in `main`.

    Name the sourcetype the heavy forwarder receives. If an add-on renames it, use the name from before the change.

??? tenx-run "Step 4: Add the stanza and restart"

    Create the add-on's `inputs.conf`:

    ```ini title="/opt/splunk/etc/apps/TA-tenx-pipe/local/inputs.conf"
    [tenx_pipe://templates]
    disabled = 0

    # Each compact event keeps the index of its original event. Splunk uses the index below only when a line of the event files names no index.
    [tenx_pipe://files]
    format = rfs
    path = /opt/splunk/var/tenx_rfs/year=*/month=*/day=*/sourcetype=*/*.ndjson
    index = <index>
    ```

    Restart the heavy forwarder:

    ```bash
    unit=$(sed -n 's/^SPLUNK_SERVER_NAME *= *//p' /opt/splunk/etc/splunk-launch.conf | tail -n 1)
    if [ -z "$unit" ] || ! systemctl show -p LoadState "$unit" 2> /dev/null | grep -qx LoadState=loaded; then /opt/splunk/bin/splunk restart
    elif ! systemctl --no-ask-password restart "$unit"; then
      echo "This host did not let $(id -un) restart the systemd unit $unit. Run this line as root, then go on: systemctl restart $unit"; false
    fi
    ```

    Every source that passes through this heavy forwarder pauses during the restart.

    The stanza reads every sourcetype under `/opt/splunk/var/tenx_rfs`. It takes no `_meta` line, because each event brings its own sourcetype.

    To give one sourcetype a field profile, add a stanza with its own `path` and `fields`. Its files must not match the `path` of another stanza.

??? tenx-monitoring "Step 5: Monitor the guard and the add-on"

    Set a Splunk alert on this search, which finds the line the guard writes when it turns the route off:

    ```spl
    index=_internal source=*tenx_route.log route=off
    ```

    The search does not see a guard or an add-on that has stopped. For those, run these two lines every few minutes from the host's monitoring agent, or as a scheduled job of the user Splunk runs as, and alert when one fails:

    ```bash
    sh /opt/splunk/etc/apps/tenx_route/bin/rfs.sh state
    pgrep -f '^/opt/splunk/etc/apps/[T]A-tenx-pipe/engine/tenx ' > /dev/null && echo "The add-on runs." || { echo "The add-on does not run."; false; }
    ```

    Splunk starts the add-on again within seconds when it ends. When it stays down, the lines with `tenx_pipe` in `/opt/splunk/var/log/splunk/splunkd.log` give the reason.

    To turn the route on again once the disk has room, or off by hand, run the first line with `on` or `off` in place of `state`. With `unread`, it lists the files the add-on has not read to the end.

??? tenx-validate "Step 6: Check the result"

    More than ten minutes after the restart, count the compact and the raw events of the last ten minutes:

    ```spl
    | tstats count as total count(tenx_sourcetype) as compact where index=* (sourcetype="XmlWinEventLog" OR tenx_sourcetype="XmlWinEventLog") _index_earliest=-10m earliest=0 by index | eval raw=total-compact | table index compact raw
    ```

    Each index with these events has a row, with `compact` above 0 and `raw` 0. Raw events arrived while the route was off, are in an index the condition does not name, or do not pass through this heavy forwarder.

??? tenx-step-dashboard "Step 7: Change the searches on the sourcetype"

    Compact events are indexed under the sourcetype `tenx_encoded`, unless the app's `tenx-original-sourcetype` transform is turned on, and their field `tenx_sourcetype` holds the original sourcetype. Searches, alerts and dashboards on that sourcetype need the app's [`tx` macro](https://doc.log10x.com/apps/receiver/compact/splunk/#step-6-search).

    Without `tx`, a search on `sourcetype=XmlWinEventLog` does not return the compact events. Write the sourcetype after the macro:

    === "Before"

        ```spl
        index=<index> sourcetype=XmlWinEventLog "connection refused" | stats count by host
        ```

    === "After, for the raw and the compact events"

        ```spl
        index=<index> `tx` sourcetype=XmlWinEventLog "connection refused" | stats count by host
        ```

    Use this form in alerts too, because events that arrive while the route is off are raw.

    The search returns the raw events once the app's `tenx-raw-events` macro names them. Under **Settings** → **Advanced search** → **Search macros**, set the macro to this, or add this with `OR`:

    ```spl
    (index=<index> sourcetype::XmlWinEventLog)
    ```

    With `tenx_sourcetype=XmlWinEventLog` before `tx`, a search returns the compact events only. The app refuses a search with `sourcetype=XmlWinEventLog` before `tx`.

    A `tstats` count takes both names and no macro:

    === "Before"

        ```spl
        | tstats count where index=<index> sourcetype=XmlWinEventLog by host
        ```

    === "After, for the raw and the compact events"

        ```spl
        | tstats count where index=<index> (sourcetype=XmlWinEventLog OR tenx_sourcetype=XmlWinEventLog) by host
        ```

??? tenx-delete "Step 8: Remove the route to the Log10x add-on"

    Remove the route, and restart the heavy forwarder as in step 4. New events then go to the indexers raw, and the add-on reads the files that are there:

    ```bash
    rm -f /opt/splunk/etc/apps/tenx_route/local/props.conf
    unit=$(sed -n 's/^SPLUNK_SERVER_NAME *= *//p' /opt/splunk/etc/splunk-launch.conf | tail -n 1)
    if [ -z "$unit" ] || ! systemctl show -p LoadState "$unit" 2> /dev/null | grep -qx LoadState=loaded; then /opt/splunk/bin/splunk restart
    elif ! systemctl --no-ask-password restart "$unit"; then
      echo "This host did not let $(id -un) restart the systemd unit $unit. Run this line as root, then go on: systemctl restart $unit"; false
    fi
    ```

    Wait until the add-on has sent the last events. Go on only after this prints `The add-on has read every file and sent every event.`:

    ```bash
    (
      cd /opt/splunk/var/lib/splunk/modinputs/tenx_pipe/files 2>/dev/null || cd /
      unread() { sh /opt/splunk/etc/apps/tenx_route/bin/rfs.sh unread || echo "The unread files cannot be listed."; }
      # With no spool the add-on has read nothing.
      unsent() { [ -s spool/sent ] || { ls spool/events* 2>/dev/null; return; }; tail -n 1 spool/sent | { read -r _ piece bytes _; f=spool/events; [ -e "$f.$piece" ] && f=$f.$piece
        [ "$(stat -c %s "$f" 2>/dev/null || echo 0)" = "$bytes" ] && { [ "$f" = spool/events ] || [ ! -s spool/events ]; } || echo "events in $PWD/spool"; }; }
      n=0
      until [ -z "$(find /opt/splunk/var/tenx_rfs -type f -mmin -2; unread; unsent)" ]; do
        n=$((n+1))
        if [ $n -gt 60 ]; then echo "Still waiting after 30 minutes. Not read or not sent:"; unread; unsent; exit 1; fi
        sleep 30
      done
      echo "The add-on has read every file and sent every event."
    )
    ```

    If it lists files or events instead, read the lines with `tenx_pipe` in `/opt/splunk/var/log/splunk/splunkd.log`, then run it again.

    Turn the two apps off, one of which runs the guard and the clean-up, and restart:

    ```bash
    printf '[install]\nstate = disabled\n' > /opt/splunk/etc/apps/tenx_route/local/app.conf
    printf '[install]\nstate = disabled\n' > /opt/splunk/etc/apps/TA-tenx-pipe/local/app.conf
    unit=$(sed -n 's/^SPLUNK_SERVER_NAME *= *//p' /opt/splunk/etc/splunk-launch.conf | tail -n 1)
    if [ -z "$unit" ] || ! systemctl show -p LoadState "$unit" 2> /dev/null | grep -qx LoadState=loaded; then /opt/splunk/bin/splunk restart
    elif ! systemctl --no-ask-password restart "$unit"; then
      echo "This host did not let $(id -un) restart the systemd unit $unit. Run this line as root, then go on: systemctl restart $unit"; false
    fi
    ```

    Delete the two apps and their files. This deletes nothing while the add-on runs. Where root restarts Splunk, run it after root's line.

    ```bash
    if pgrep -f '^/opt/splunk/etc/apps/[T]A-tenx-pipe/engine/tenx ' > /dev/null; then echo "Nothing deleted: the add-on still runs until Splunk restarts."; else rm -rf /opt/splunk/etc/apps/tenx_route /opt/splunk/etc/apps/TA-tenx-pipe /opt/splunk/var/tenx_rfs /opt/splunk/var/lib/splunk/modinputs/tenx_pipe /opt/splunk/var/log/splunk/tenx_route.log; fi
    # The engine of the add-on works in this folder. Delete it once no engine runs:
    pgrep -f '[T]A-tenx-pipe/engine/tenx ' > /dev/null && echo "Kept /tmp/tenx: an engine of the add-on still runs." || rm -rf /tmp/tenx
    # This prints "nothing left", or the files that remain:
    find /opt/splunk/etc/apps/tenx_route /opt/splunk/etc/apps/TA-tenx-pipe /opt/splunk/var/tenx_rfs /opt/splunk/var/lib/splunk/modinputs/tenx_pipe /opt/splunk/var/log/splunk/tenx_route.log /tmp/tenx 2>/dev/null | grep . || echo "nothing left"
    ```

    Where `/opt/splunk/var/tenx_rfs` is a disk of its own, the block empties it and says that it is busy. The mount point stays until root unmounts the disk and removes its line from `/etc/fstab`.

    Optional, only where nobody searches on this instance and no other host sends compact events through it: remove the app's `_indexers` package. Splunk stops using it at its next restart.

    ```bash
    [ -f /opt/splunk/etc/apps/tenx-for-splunk/default/macros.conf ] && echo "Kept: this is the whole Log10x App, which searches need." || rm -rf /opt/splunk/etc/apps/tenx-for-splunk
    ```

    Keep the Log10x App on the search heads and the `tenx_dml` index as long as the compact events already indexed are searched.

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
