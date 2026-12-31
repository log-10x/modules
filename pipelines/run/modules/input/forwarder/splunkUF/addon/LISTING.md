# Splunkbase listing: Log10x Compact Input

This file is the source of the Splunkbase listing of the add-on `TA-tenx-pipe`: each section below
is one part of the Splunkbase submission form, in the order the form asks for it, and each quoted
block is the text of one form field, pasted as written. The file to upload is named under
[For the submitter](#for-the-submitter).

## Basic information

| Field | Value |
|---|---|
| App name | Log10x Compact Input |
| Author | Log10x |
| Hosting | Splunkbase will host my app |
| Access level | Anyone can download the app |
| Content type | Add-on |

The app name must match `[ui] label` in `default/app.conf` exactly.

## Legal information

| Field | Value |
|---|---|
| End-user license | Other: MIT License for the add-on, https://github.com/log-10x/modules/blob/main/LICENSE; Log10x Proprietary Software License for the engine in the package, https://github.com/log-10x/pipeline-releases/blob/main/LICENSE |
| Export control | The package contains no encrypted code |

The package has both license texts: `LICENSE` for the add-on's files (MIT) and
`linux_x86_64/LICENSE-engine` for the engine.

## App description

**Summary**

> This add-on makes log events smaller on a Splunk forwarder before indexing. For Windows Security, Sysmon and Kubernetes application logs, Splunk's licence counts fewer bytes than for the same events indexed raw, leaving room for more data.
>
> On one Splunk Enterprise 10.4.3 node, license_usage.log counted 48% of raw bytes for Windows Security XML (95.4% of test events were event 4663), 53% for classic Windows Security, 56% for Kubernetes application logs and 63% for Sysmon. That count includes everything needed to rebuild events.
>
> On Linux x86_64 with Splunk 10, the add-on takes log files on a Universal Forwarder or sourcetypes on a heavy forwarder. Windows hosts send events to a Linux heavy forwarder running the add-on. Splunk starts the add-on without Docker, Java, a second forwarder or root.
>
> The Log10x App is required on the search heads, and usually where events are parsed. Its search macro rebuilds the original text. The add-on is free on up to 10 nodes.

**Short description**

> Makes Windows Security, Sysmon and Kubernetes application logs smaller on Splunk forwarders. The licence counts fewer bytes than for raw events, leaving room for more data. Install the add-on on Linux forwarders, and the Log10x App on search heads and usually where events are parsed.

**Details**

> **What the add-on does**
>
> The add-on rewrites the events of chosen log files or sourcetypes in a shorter form, called compact events. The text that events of one kind share goes to an index of its own, and the Log10x App rebuilds the original events from the two.
>
> **Requirements**
>
> - Linux x86_64, with Universal Forwarder 10 or a heavy forwarder on Splunk 10.
> - The forwarder runs as a user other than root, who can read the log files and search their folders.
> - One engine for each source block, or for each rule in use on a heavy forwarder.
> - For each engine, up to 1 GB of heap and, by default, 1 GB of disk for waiting events.
> - The [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) on the search heads.
> - The app also where Universal Forwarder events are parsed, and on a heavy forwarder that uses a field profile.
> - Two indexes: `tenx_dml` for the shared text, and one of any name for the shorter events of a Universal Forwarder.
>
> The host needs no Docker, second forwarder or Java. Each step runs as the user the forwarder runs as, except a restart of Splunk that the host keeps to root.
>
> Install the app and create the indexes before either setup below.
>
> **Setup on a Universal Forwarder**
>
> 1. Extract the add-on into the forwarder's `etc/apps` folder, or push it from a deployment server.
> 2. Create `local/inputs.conf` in the add-on with the `templates` block once and one block for each source, then restart the forwarder:
>
>    ```
>    [tenx_pipe://templates]
>    disabled = 0
>
>    [tenx_pipe://app]
>    path = /var/log/app/*.log
>    index = app_compact
>    _meta = tenx_sourcetype::<original sourcetype>
>    ```
>
> - The `templates` block sends the shared text to `tenx_dml`.
>
> - For events of several lines, add `event_start`, a regular expression found in the first line of each event, such as `^\d{4}-\d{2}-\d{2}`.
> - With a deployment server, create the file in `etc/deployment-apps/TA-tenx-pipe/local` there, and set `restartSplunkd = true` for the add-on in `serverclass.conf`.
>
> Where the forwarder already monitors these files, the [setup steps](https://doc.log10x.com/run/input/forwarder/splunkUF/#setup) show how to switch without losing a line.
>
> **Setup on a heavy forwarder**
>
> 1. Extract the add-on into the `etc/apps` folder of the first heavy forwarder the events pass through.
> 2. Add two lines for each sourcetype to `local/props.conf` of the add-on, and restart Splunk:
>
>    ```
>    [XmlWinEventLog]
>    TRANSFORMS-zzz_tenx = tenx_compact
>    ```
>
> Windows Security events in XML and Sysmon events each have a rule with their own field profile. For these, name the source and its rule in place of the lines in step 2:
>
> ```
> [source::XmlWinEventLog:Security]
> TRANSFORMS-zzz_tenx = tenx_compact_windows_security_xml
>
> [source::XmlWinEventLog:Microsoft-Windows-Sysmon/Operational]
> TRANSFORMS-zzz_tenx = tenx_compact_sysmon
> ```
>
> The [docs page](https://doc.log10x.com/run/input/forwarder/splunkUF/#heavy-forwarder) gives the parsing lines these rules need in the Log10x App, and the setup of any other profile.
>
> The sourcetype must have no ingest actions ruleset of its own. Where another add-on renames the sourcetype, use the name from before the change.
>
> Each event keeps its time, host, source and index. Windows hosts send their events to a Linux heavy forwarder, because the add-on runs on Linux only.
>
> **Searching**
>
> First set the app's `tenx-events` macro to the indexes with shorter events, under Settings > Advanced search > Search macros:
>
> ```
> index=app_compact (sourcetype::tenx_encoded OR tenx_sourcetype::*)
> ```
>
> The app's search macro `tx` then returns the original text:
>
> ```
> index=app_compact `tx` "connection refused"
> ```
>
> - **Without a field profile,** searches, alerts and dashboards on the compact events need `tx`.
> - **With a field profile,** searches that read only its fields run without `tx`. A search for words of the original text needs `tx`.
>
> On the heavy forwarder route, to include the raw events of a sourcetype in a `tx` search, add `(index=<index> sourcetype::<sourcetype>)` to the app's `tenx-raw-events` macro.
>
> Events with new shared text come back in the shorter form until the app loads that text, which it does every five minutes.
>
> **Measured license bytes**
>
> Shorter events plus their shared text, as what remains of the bytes of the same events indexed raw, counted by Splunk's license_usage.log on one Splunk Enterprise 10.4.3 server, each source with its field profile:
>
> - **Windows Security, XML: 47.7%.** 263,199 events, of which 95.4% are event 4663.
> - **Windows Security, classic text: 53.2%.** 23,724 events.
> - **Kubernetes application logs: 55.6%.** 197,430 lines of the OpenTelemetry demo.
> - **Sysmon: 62.6%.** 2,963 events.
>
> A field profile names the fields each event of a source keeps readable. On a Universal Forwarder, the `fields` setting of the source's block selects one, such as `fields = sysmon`. The [setup steps](https://doc.log10x.com/run/input/forwarder/splunkUF/#setup) give the parsing lines a profile also needs.
>
> With a profile, an event is sent at full size when its shorter form would be more than 0.7 of its size, or would not rebuild it exactly. FortiGate events are sent at full size.
>
> **Delivery and limits**
>
> - **Universal Forwarder.** After a restart some lines can arrive twice. After a hard kill on a slow link some can be lost.
> - **Heavy forwarder.** A restart of Splunk loses the events still in its memory, and some events can arrive twice.
> - **Fields added on a heavy forwarder.** Fields that other rules there add at index time, with `WRITE_META`, are not on the compact events.
> - **Index-time rules.** On a Universal Forwarder, masks and filters written for the original sourcetype do not apply to the shorter events.
>
> The docs page gives each case under [Heavy forwarder](https://doc.log10x.com/run/input/forwarder/splunkUF/#heavy-forwarder) and [Restarts and outages](https://doc.log10x.com/run/input/forwarder/splunkUF/#restarts-and-outages), and all [limits](https://doc.log10x.com/run/input/forwarder/splunkUF/#limits).
>
> **Removing the add-on**
>
> - **Universal Forwarder.** Let the add-on send the events that wait on its disk, then remove its folder and restart the forwarder.
> - **Heavy forwarder.** Delete the two lines of each sourcetype or source and restart Splunk.
> - **The add-on's folder on a heavy forwarder.** Delete it once `$SPLUNK_HOME/var/lib/splunk/modinputs/tenx_pipe` has no folder whose name begins with `routed`.
> - **Events already indexed.** They stay readable with the Log10x App alone.
>
> **Price**
>
> The add-on is free on up to 10 nodes with no license token. Above that, the price is a tier set by node count. A node is a host whose logs it handles, and a central aggregator does not reduce the count: https://www.log10x.com/pricing
>
> Full setup, settings and limits: https://doc.log10x.com/run/input/forwarder/splunkUF/

**Installation**

> Install the Log10x App and create the indexes first, then install the add-on on the forwarder, name the log files or sourcetypes, and restart Splunk there.
>
> The docs page has the steps for a [Universal Forwarder](https://doc.log10x.com/run/input/forwarder/splunkUF/#setup) and for a [heavy forwarder](https://doc.log10x.com/run/input/forwarder/splunkUF/#heavy-forwarder).

**Troubleshooting**

> - **No events arrive.** Run `grep tenx_pipe "$SPLUNK_HOME/var/log/splunk/splunkd.log"` on the forwarder. The lines give the reason, such as a taken port.
> - **The input does not start.** The folder `TA-tenx-pipe` must have the folders `engine` and `linux_x86_64`. The source folder on GitHub does not have them.
> - **Nothing changes after a push from a deployment server.** Set `restartSplunkd = true` for the add-on in `serverclass.conf`.
> - **`tx` returns an event in its shorter form.** The app loads new shared text every five minutes.
> - **A port is taken.** `splunkd.log` names the port. Set another in `remote.s3.endpoint` of the rule's own `[rfs:...]` stanza, as the [docs page](https://doc.log10x.com/run/input/forwarder/splunkUF/#heavy-forwarder) shows.

**Categories**: DevOps; IT Operations; Security, Fraud & Compliance

## Media

The icons are in the package, under `static/`. The add-on has no pages, so it has no screenshots.

Repository name: `log-10x/modules`. Repository URL: https://github.com/log-10x/modules

## Contact

| Field | Value |
|---|---|
| Developer support | I will support my app: support@log10x.com |
| Contact notes | Issues and feature requests: https://github.com/log-10x/modules/issues |

## Release information

| Field | Value |
|---|---|
| Version | Read from the package |
| Splunk platform compatibility | 10.0, 10.2, 10.4, 10.6 |
| Operating system | Linux x86_64 |

**Release notes**

> The add-on rewrites events in a shorter form before Splunk indexes them, from chosen log files on a Universal Forwarder or chosen sourcetypes on a heavy forwarder.

## For the submitter

The file to upload is an asset of the engine release:

```sh
VERSION=1.1.192
curl -fLO "https://github.com/log-10x/pipeline-releases/releases/download/$VERSION/TA-tenx-pipe-$VERSION-linux-x86_64.tar.gz"
shasum -a 256 "TA-tenx-pipe-$VERSION-linux-x86_64.tar.gz"
```

Compare the checksum with the one the [releases page](https://github.com/log-10x/pipeline-releases/releases)
shows beside the file.

1. Log in to Splunkbase with the company account that owns the listing of the Log10x App, and select
   **Submit an app**.
2. Fill in each section from this file, upload the package, and wait for AppInspect.
3. Add editors from the Editors page.
4. Publish.
