---
icon: simple/beats
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) beside Filebeat, which sends it each event on its stdout and takes the event back over a local `unix` socket. Before Filebeat ships the event to Elasticsearch, Logstash, Kafka, S3 or another destination, Log10x reports on it, filters it or compacts it.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Inputs</div><div style='font-size: 10px;'>filestream, container, log</div>"] --> F["<div style='font-size: 14px;'>🧪 script processor</div><div style='font-size: 10px;'>tenx-*.js</div>"]
    F --> B["<div style='font-size: 14px;'>📤 stdout</div><div style='font-size: 10px;'>JSON line per event</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ 10x Engine</div><div style='font-size: 10px;'>Receive/Optimize</div>"]
    E --> C["<div style='font-size: 14px;'>🔌 unix input</div><div style='font-size: 10px;'>/tmp/tenx_filebeat.sock</div>"]
    C --> D["<div style='font-size: 14px;'>📤 Outputs</div><div style='font-size: 10px;'>ES, Logstash, Kafka, S3</div>"]

    classDef input fill:#2563eb,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef filter fill:#ea580c,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef engine fill:#7c3aed,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef socket fill:#0891b2,stroke:#0e7490,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef output fill:#16a34a,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A input
    class B filter
    class C socket
    class D output
    class E engine
    class F filter
```

</div>

### Data Flow

- 📂 **Inputs**: the existing Filebeat inputs, such as `filestream`, `container`, `log` and `journald`, collect events and run the processors configured on them, such as `add_kubernetes_metadata`, `decode_json_fields` and `dissect`. Enrichment runs here once, before the event goes to Log10x.
- 🧪 **script processor**: a JavaScript processor on each input, `tenx-receive.js` for the Receiver or `tenx-report.js` for the Reporter, marks the event and writes it as one JSON line to Filebeat's stdout, which is the engine's stdin. The processor then cancels the event from Filebeat's normal output, so destinations never see it unprocessed.
- ⚡ **10x Engine**: the Receiver app filters events by rate or policy and can compact them to reduce volume. The engine also takes Filebeat's own log lines off the same stream and replays them to Filebeat's configured log destinations (`logging.to_files`, `logging.to_stderr`, `logging.to_syslog`), so Filebeat logs where it did before.
- 🔌 **unix input**: processed events come back through a `unix` input on `/tmp/tenx_filebeat.sock`, which Filebeat loads through `filebeat.config.inputs` from a bundled snippet. The input's processors decode the JSON and remove the script processor's marker, so `tenx-receive.js` lets the event through unchanged on its second pass.
- 📤 **Outputs**: the destination output, such as `elasticsearch`, `logstash`, `kafka` or `file`, ships the returned event, and `output.file` serves for local testing. `output.console` is not supported, because it would corrupt the stdout pipe that carries events to the engine.

### What an event looks like on the way back

Every field of the original Filebeat event comes back to your destination output with the same name and in the same position. What changes depends on the Receiver app mode:

| Mode | Difference vs the event Filebeat collected |
|------|--------------------------------------------|
| Receive (default) | None. Same record. |
| Receive + `symbolMessageHashField <name>` | Adds one new field with the symbol-pattern hash (a stable identifier for the message pattern, usable as a dedup key, metric dimension, or correlation ID). |
| `receiverOptimize true` | The value of the `message` field is replaced with a compact encoded form. A separate `tenx-template` event is emitted carrying the template needed to decode it (Filebeat's `decode_json_fields` processor on the return socket uses the embedded `templateHashDocId` to set the Elasticsearch document ID). All other fields stay verbatim. |
| `receiverOptimize true` + `symbolMessageHashField <name>` | Both of the above. |

`symbolMessageHashField` is unset by default, so in Receive mode the record comes back exactly as it arrived. The engine still computes the pattern hash and keeps it as `tenx_hash` for metrics and aggregation, but leaves it off the event that goes back to Filebeat.

To add the hash to the event, name a field in a launch argument (`tenx @run/input/forwarder/filebeat @apps/receiver symbolMessageHashField my_custom_hash`) or in an environment variable of the same name.

Log10x uses the input source, such as `log.file.path` or the container, for rate-based grouping. The message text comes from the event's `message` field.

When the Receiver app is configured with `k8sExtractorName: filebeatK8s`, Log10x also turns the `kubernetes.*` sub-object that `add_kubernetes_metadata` adds into enrichment fields, which message-pattern and rate filtering use.

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/stream.yaml) | Stdin input (Filebeat events + Filebeat log lines) and Unix-socket output stream definitions |
    | [`log4j2.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/log4j2.yaml) | Appenders that replay Filebeat's own log lines to the destinations declared in `filebeat.yml`'s `logging.*` |
    | [`script/tenx-receive.js`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/script/tenx-receive.js) | Receiver processor, marks + emits events to stdout, cancels them so they loop back over the socket |
    | [`script/tenx-report.js`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/script/tenx-report.js) | Reporter processor, read-only variant that emits to stdout without canceling |
    | [`conf/tenxNix.yml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/conf/tenxNix.yml) | `unix` input snippet for Linux/macOS, referenced from your `filebeat.yml` via `filebeat.config.inputs.path`, and read by the engine to discover the socket address |
    | [`conf/tenxWin.yml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/conf/tenxWin.yml) | Same as above for Windows (uses `${TEMP}\tenx_filebeat.sock`) |

## Quickstart

**1. Wire up your Filebeat config.** Load the return-path `unix` input and add the script processor to your inputs:

```yaml title="filebeat.yml"
# Loads the unix input that receives processed events back from Log10x.
filebeat.config.inputs:
  enabled: true
  # Linux/macOS
  path: ${TENX_MODULES}/pipelines/run/modules/input/forwarder/filebeat/conf/tenxNix.yml
  # Windows
  # path: ${TENX_MODULES}/pipelines/run/modules/input/forwarder/filebeat/conf/tenxWin.yml

filebeat.inputs:
  - type: filestream
    id: app-logs
    paths:
      - /var/log/app.log

    # An event starts at a line that starts with a date; every other line
    # joins the event before it.
    parsers:
      - multiline:
          type: pattern
          pattern: '^\d{4}-\d{2}-\d{2}'
          negate: true
          match: after

    processors:
      # Hands every event off to Log10x via Filebeat's stdout, then cancels
      # it locally so destinations only see events that came back on the
      # unix socket.
      - script:
          lang: javascript
          file: ${TENX_MODULES}/pipelines/run/modules/input/forwarder/filebeat/script/tenx-receive.js

# Use any non-stdout output, output.console would collide with the stdout
# pipe that carries events to the engine.
output.elasticsearch:
  hosts: ["https://elasticsearch:9200"]
```

**2. Run Filebeat through Log10x.** Filebeat runs as a child process of the sidecar, so start both as one pipeline:

```bash
filebeat -c filebeat.yml -e 2>&1 | tenx run @run/input/forwarder/filebeat @apps/receiver groupJoinLines false
```

These steps work with any stock Filebeat build on Linux, macOS or Windows. On Kubernetes, install the `log10x-elastic/filebeat` chart, which is the supported path and deploys the prebuilt `log10x/filebeat-10x` image. The chart's values set the image swap, the licence wiring and probes that check the engine:

```bash
helm repo add log10x-elastic https://log-10x.github.io/elastic-helm-charts
helm repo update
helm upgrade --install my-receiver log10x-elastic/filebeat \
  --version 1.5.3 \
  --set tenx.enabled=true \
  --set-file tenx.licenseJwt=license.jwt \
  --namespace logging --create-namespace
```

Installs already on the upstream `elastic/filebeat` chart can keep it as a values overlay. Elastic has archived that repository, and its probes test Filebeat only, so a frozen engine leaves the pod Ready. See the [Helm chart overlay](https://doc.log10x.com/apps/receiver/deploy/#filebeat) for both paths and the probe detail.

For read-only Reporter mode, which leaves events on their normal path, swap `tenx-receive.js` for `tenx-report.js` and run against `@apps/reporter`. See the [Reporter Quickstart](https://doc.log10x.com/apps/reporter/run/#filebeat).
