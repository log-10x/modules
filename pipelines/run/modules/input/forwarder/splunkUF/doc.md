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
- Splunk Universal Forwarder 10, or a [heavy forwarder](#receiver-beside-a-heavy-forwarder) on Splunk 10.
- The user the forwarder runs as can read the log files and search their folders.
- The forwarder runs as a user other than root.
- For each source stanza, memory for its engine, whose heap can grow to 1 GB.
- For each source stanza, disk space for events that wait for the forwarder, up to 1 GB by default.
- On a heavy forwarder, the same memory and disk space for each [rule](#receiver-beside-a-heavy-forwarder) in use.

## Setup

Run every command as the user that the Universal Forwarder, or Splunk, runs as on that host. None needs root, except the restart of a systemd unit on a host that keeps it to root.

The lines that restart Splunk use systemd where a systemd unit runs it. On a host where only root may do that, they print the one line for root to run.

The setup restarts the Universal Forwarder once, and a second time where the forwarder also monitors the same files.

??? tenx-step-deploy "Step 1: Prepare Splunk"

    Create two indexes on the indexers:

    - `tenx_dml` holds the templates from which compact events are expanded.
    - An index of any name holds the compact events. The examples below call it `app_compact`.

    Install the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) on the search heads. Install the app or its `_indexers` package where the events are parsed, on the indexers or on a heavy forwarder in front of them. The app's page shows [what goes where](https://github.com/log-10x/splunk-app/blob/main/tenx-for-splunk/README.md#what-to-install-on-each-tier).

??? tenx-deploy "Step 2: Install the add-on"

    Download the add-on and extract it into the forwarder's apps folder. A failed download or checksum, or an archive this user cannot read, stops the block:

    ```bash
    sum="<sha256>  /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz"
    { [ ! -e /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz ] || [ -r /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz ] || { echo "$(id -un) cannot read /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz. The login that saved it runs: chmod a+r /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz"; false; }; } \
      && { echo "$sum" | sha256sum -c > /dev/null 2>&1 || curl -fL -o /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz https://github.com/log-10x/pipeline-releases/releases/download/<version>/TA-tenx-pipe-<version>-linux-x86_64.tar.gz; } \
      && echo "$sum" | sha256sum -c \
      && tar -xzf /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz -C "$SPLUNK_HOME/etc/apps" \
      && mkdir -p "$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local" \
      && rm -f "$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local/app.conf" \
      && { rm -f /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz 2> /dev/null || echo "The add-on is installed. The login that saved /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz can delete it."; }
    ```

    `<version>` is an engine release from the [releases](https://github.com/log-10x/pipeline-releases/releases) page, and `<sha256>` is the checksum that page shows beside the archive.

    If the host has no outbound route, download the archive on another machine and copy it to `/tmp`. The block then skips the download.

    The login that saves the archive lets the user of these commands read it: `chmod a+r /tmp/TA-tenx-pipe-<version>-linux-x86_64.tar.gz`.

    On a deployment server, use `$SPLUNK_HOME/etc/deployment-apps` in place of `$SPLUNK_HOME/etc/apps`.

    The extracted folder `TA-tenx-pipe` must hold the folders `engine` and `linux_x86_64`. The add-on's source folder on GitHub does not have them, and the input does not start without them.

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
    | `path` | An absolute file path, or a pattern with `*`, `?` or `[..]` | Required |
    | `index` | The index for the compact events | The forwarder's default index |
    | `host` | The host of each event | The forwarder's host name |
    | `start` | Where the first start reads existing files: `end` or `head` | `end` |
    | `read_limit` | The most bytes the engine reads in a second, such as `20M`. `0` sets no limit | `2M`. In `[tenx_pipe://routed]`, the heavy forwarder's stanza, `0` |
    | `event_start` | A Java regular expression found in the first line of each event. Other lines join the event before them | Each line is an event |
    | `fields` | The name of the source's field profile, explained below this table. In `[tenx_pipe://routed]`, the profile of the rule `tenx_compact` only | None |

    A [field profile](https://doc.log10x.com/run/transform/fields/#profiles) is a ready-made list of the fields to keep readable in one kind of log, such as `EventCode` in Windows Security events. The engine writes those fields into each compact event, and the Log10x App gives them their names at search time.

    Searches, data models and detections that read only those fields then run as they do on the raw events.

    Without a profile, field searches need the app's `tx` macro, which turns compact events back into their original text, and data models do not read the events. A search for words of the original text needs `tx` with a profile too.

    To use a profile, index the compact events under their original sourcetype. The `_meta` line of the stanza names it, and two lines apply it.

    Add them where the events are parsed, on the indexers or on a heavy forwarder in front of them, and restart Splunk there:

    ```ini title="$SPLUNK_HOME/etc/apps/tenx-for-splunk/local/props.conf"
    [tenx_encoded]
    TRANSFORMS-tenx_type = tenx-original-sourcetype
    ```

    For Splunk Cloud Platform, or to apply this to some sources only, see step 3 of the [app's setup](https://doc.log10x.com/apps/receiver/compact/splunk/#step-3-configure-the-app).

    A stanza takes one profile, such as `fields = sysmon`:

    | Value of `fields` | Logs it is for |
    |------|---------|
    | `windows-security-xml` | Windows Security events in XML |
    | `windows-security-classic` | Windows Security events in classic text |
    | `sysmon` | Sysmon events in XML |
    | `fortigate` | FortiGate `key=value` logs |
    | `stream-dns`, `stream-ip`, `stream-tcp` | Splunk Stream DNS, IP and TCP events in JSON |
    | `kubernetes-json` | Kubernetes container logs as whole JSON records, with the pod's metadata inside |

    For any other log, leave `fields` out.

    These settings go in `[tenx_pipe://templates]`:

    | Name | Meaning | Default |
    |------|---------|---------|
    | `buffer_limit` | The most disk space the waiting events of each source stanza, or of each rule on a heavy forwarder, can take, at least `32M` | `1G` |
    | `replay` | Seconds of events to send again after a hard kill, or a restart while no indexer is connected | `5` |
    | `engine` | A folder with an engine: the executable `tenx`, `config`, `modules` and `symbols` | The add-on's own engine |

??? tenx-run "Step 4: Restart the forwarder"

    Set `SPLUNK_HOME` to the forwarder's folder, such as `/opt/splunkforwarder`, and run this as the user the forwarder runs as:

    ```bash
    { [ -x "$SPLUNK_HOME/etc/apps/TA-tenx-pipe/linux_x86_64/bin/tenx" ] || { echo "Not restarted: the add-on is not in $SPLUNK_HOME/etc/apps/TA-tenx-pipe. Run the step that installs it first."; false; }; } && {
    unit=$(sed -n 's/^SPLUNK_SERVER_NAME *= *//p' "$SPLUNK_HOME"/etc/splunk-launch.conf | tail -n 1)
    if [ -z "$unit" ] || ! systemctl show -p LoadState "$unit" 2> /dev/null | grep -qx LoadState=loaded; then "$SPLUNK_HOME"/bin/splunk restart
    elif ! systemctl --no-ask-password restart "$unit"; then
      echo "This host did not let $(id -un) restart the systemd unit $unit. Run this line as root, then go on: systemctl restart $unit"; false
    fi
    }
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

    If the forwarder also monitors these files, leave that `[monitor://...]` stanza on until this prints `The add-on runs.` The name `app` in it is that of the stanza that reads the files:

    ```bash
    timeout 60 sh -c "runs() { [ -s $SPLUNK_HOME/var/lib/splunk/modinputs/tenx_pipe/app/positions ] && ! grep -qs '^state *= *disabled' $SPLUNK_HOME/etc/apps/TA-tenx-pipe/local/app.conf && pgrep -f '^$SPLUNK_HOME/etc/apps/[T]A-tenx-pipe/linux_x86_64/bin/tenx .*/app/engine.conf' > /dev/null; }; until runs && sleep 5 && runs; do sleep 1; done" && echo "The add-on runs." || echo "The add-on does not run. Where root restarts the forwarder, check first that root has run the line the last restart printed. Otherwise read the lines with tenx_pipe in $SPLUNK_HOME/var/log/splunk/splunkd.log."
    ```

    Then disable the `[monitor://...]` stanza, and restart the forwarder as in step 4.

    From the restart that started the add-on to this one, each new line reaches Splunk raw and compact, so a count over that window counts it twice. Where root runs this last restart, the window lasts until then.

<a id="receiver-beside-a-heavy-forwarder"></a>

## Heavy forwarder

The add-on also runs on a heavy forwarder. Splunk's S3 output sends the chosen events to the add-on on the same host, and the add-on hands the compact events back to Splunk. Each event keeps its time, host, source and index.

Lines in `props.conf` choose the events and name one of the add-on's rules for them:

| Rule | Field profile | Port | Destination stanza |
|------|---------|---------|---------|
| `tenx_compact` | None, or the one set in `fields` | 9710 | `[rfs:tenx]` |
| `tenx_compact_sysmon` | `sysmon` | 9711 | `[rfs:tenx_sysmon]` |
| `tenx_compact_windows_security_xml` | `windows-security-xml` | 9712 | `[rfs:tenx_windows_security_xml]` |

Each rule that a `props.conf` names has an engine of its own, which takes events on the rule's port of `127.0.0.1`. The other rules have no engine and open no port.

Where a port is taken, set another in the add-on's `local/outputs.conf`, under the rule's destination stanza, and restart Splunk:

```ini title="$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local/outputs.conf"
[rfs:tenx_sysmon]
remote.s3.endpoint = http://127.0.0.1:<port>
```

!!! note "Delivery"

    The same as Splunk's own S3 output: while the engine is down, Splunk keeps the events in its memory and sends them again.

    A restart of Splunk loses the events still in its memory: those that reached it in its last seconds, or all that wait while the engine is down.

    An engine stopped in the middle of a batch gets the whole batch again, so some events can arrive twice.

??? tenx-deploy "Step 1: Install the add-on"

    Create the indexes and install the Log10x App on the search heads, as in step 1 of the [setup](#setup).

    Install the add-on on the heavy forwarder as in step 2 of the setup, with `SPLUNK_HOME` set to Splunk's folder, such as `/opt/splunk`.

    To use a [field profile](https://doc.log10x.com/run/transform/fields/#profiles), which step 3 of the setup explains, install the Log10x App on the heavy forwarder too.

??? tenx-step-config "Step 2: Choose the events to compact"

    === "Without a field profile"

        Add two lines for each sourcetype:

        ```ini title="$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local/props.conf"
        [XmlWinEventLog]
        TRANSFORMS-zzz_tenx = tenx_compact
        ```

    === "With a field profile"

        This example compacts Windows Security and Sysmon events, each with its own profile. Create both files on the heavy forwarder.

        1. Index the compact events under their original sourcetype. Without these lines, field searches on that sourcetype do not find them:

            ```ini title="$SPLUNK_HOME/etc/apps/tenx-for-splunk/local/props.conf"
            [tenx_encoded]
            TRANSFORMS-tenx_type = tenx-original-sourcetype
            ```

        2. Give each source the rule of its profile:

            ```ini title="$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local/props.conf"
            [source::XmlWinEventLog:Security]
            TRANSFORMS-zzz_tenx = tenx_compact_windows_security_xml

            [source::XmlWinEventLog:Microsoft-Windows-Sysmon/Operational]
            TRANSFORMS-zzz_tenx = tenx_compact_sysmon
            ```

        The two share the sourcetype `XmlWinEventLog`, so the stanzas name the source. To compact only one of them, add only its stanza.

        For a profile without a rule of its own, such as `fortigate`, name the rule `tenx_compact` in `props.conf`, and set the profile:

        ```ini title="$SPLUNK_HOME/etc/apps/TA-tenx-pipe/local/inputs.conf"
        [tenx_pipe://routed]
        fields = fortigate
        ```

        That profile then applies to all events with the rule `tenx_compact`.

    Do this on the first heavy forwarder the events pass through, and only for sourcetypes with no ingest actions ruleset of their own. If an add-on renames the sourcetype, use the name from before the change.

    Restart Splunk after any later change to these files.

??? tenx-run "Step 3: Restart Splunk and check"

    Restart Splunk with the commands in step 4 of the setup. Then search for new compact events:

    ```spl
    index=<index> tenx_sourcetype=XmlWinEventLog `tx`
    ```

    The compact events come back as their original text. If none arrive, the lines with `tenx_pipe` in `$SPLUNK_HOME/var/log/splunk/splunkd.log` give the reason, such as a taken port.

    Without a profile, searches, alerts and dashboards on the sourcetype need the app's [`tx` macro](https://doc.log10x.com/apps/receiver/compact/splunk/#step-6-search) before it.

    With a profile, searches that read only its fields run as typed, on Windows Security and Sysmon events included. A search for words of the original text still needs `tx`:

    ```spl
    index=<index> `tx` sourcetype=XmlWinEventLog "connection refused"
    ```

    To get the raw events of the sourcetype from this search too, add `(index=<index> sourcetype::XmlWinEventLog)` to the app's `tenx-raw-events` macro.

??? tenx-delete "Remove the add-on"

    Delete the lines that name the add-on's rules from its `local/props.conf`, and restart Splunk as in step 3. New events then go to the indexers raw.

    The add-on's folder can be deleted once its waiting events are sent. That is when no folder whose name begins with `routed` is left in `$SPLUNK_HOME/var/lib/splunk/modinputs/tenx_pipe`.

    The `[tenx_encoded]` lines act only on compact events. Leave them until the add-on's folder is deleted.

<a id="file-relay"></a>

## Windows hosts

The add-on runs on Linux only. For Windows events, run it on a Linux [heavy forwarder](#receiver-beside-a-heavy-forwarder) that receives them.

That route takes events with the sourcetypes `XmlWinEventLog` and `WinEventLog`, and an event of several lines stays one event. Step 2 of that section compacts Windows Security and Sysmon, each with its field profile.

## Restarts and outages

This section is about log files the add-on reads. For events a heavy forwarder sends to it, see [Heavy forwarder](#receiver-beside-a-heavy-forwarder).

The add-on keeps its read positions, and the events that wait for the forwarder, in `$SPLUNK_HOME/var/lib/splunk/modinputs/tenx_pipe`. Do not delete this folder while the add-on is in use.

Before the add-on is removed, let it send the events that wait there. Lines that have rotated out of the log are not sent again.

- **Restart:** the add-on goes on from its saved positions. No line is lost, and lines being sent at that moment can arrive twice.
- **Restart while the indexer is unreachable:** no line is lost, and some of the last lines can arrive twice.
- **Hard kill:** the lines of the last `replay` seconds are sent again. On a slow link, raise `replay`, or older lines can be lost.
- **Indexer outage:** events wait on disk. At `buffer_limit` the add-on stops reading, and it goes on when there is room.
- **HTTP output:** with `[httpout]` the add-on does not see an outage, so events do not wait on its disk.

## Limits

- Each source stanza runs its own engine, with a heap of up to 1 GB. A stanza can match many files.
- On a heavy forwarder, each rule in use runs its own engine, with a heap of up to 1 GB and its own waiting events.
- Splunk takes at most [eight S3 destinations](https://help.splunk.com/en/splunk-enterprise/forward-and-process-data/ingest-actions/create-an-s3-destination), and the add-on defines three of them.
- The name of a source stanza may not begin with `routed_`.
- Fields that other rules on the heavy forwarder add at index time, with `WRITE_META`, are not on the compact events.
- On a heavy forwarder, the engine takes events only from the user Splunk runs as.
- While the engine on a heavy forwarder is down, another user logged in to the same server could take the port.
- Splunk also writes many lines a second to `splunkd.log` while that engine is down.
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
