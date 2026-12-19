---
icon: simple/vector
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) beside [Vector](https://vector.dev), which sends it each event through a `socket` sink and takes the event back through a `fluent` source. Before Vector ships the event to Elasticsearch, Splunk, S3, Kafka or another destination, Log10x reports on it, filters it or compacts it.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Sources</div><div style='font-size: 10px;'>file, kubernetes_logs, journald</div>"] --> F["<div style='font-size: 14px;'>🧪 transforms</div><div style='font-size: 10px;'>enrichment</div>"]
    F --> B["<div style='font-size: 14px;'>📤 socket sink</div><div style='font-size: 10px;'>tcp/unix → :9000</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ 10x Engine</div><div style='font-size: 10px;'>Receive/Optimize</div>"]
    E --> C["<div style='font-size: 14px;'>📥 fluent source</div><div style='font-size: 10px;'>:9001 (no transforms)</div>"]
    C --> D["<div style='font-size: 14px;'>📤 Destinations</div><div style='font-size: 10px;'>ES, Splunk, S3, Kafka</div>"]

    classDef input fill:#2563eb,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef filter fill:#ea580c,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef engine fill:#7c3aed,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef output fill:#16a34a,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A input
    class B filter
    class C filter
    class D output
    class E engine
    class F filter
```

</div>

### Data Flow

- 📂 **Sources**: the existing Vector sources, such as `file`, `kubernetes_logs`, `journald` and `socket`, feed the enrichment transforms.
- 🧪 **Transforms**: the enrichment transforms, such as `remap`, `filter` and `route`, run here once, before the event goes to Log10x. The recipe places them between the sources and the `tenx_in` sink, which keeps them off the return path with no extra setting.
- 📤 **socket sink** → Log10x: Vector sends the enriched event to the Log10x sidecar as newline-delimited JSON over TCP `:9000`. On Linux and macOS a Unix socket can be used instead.
- ⚡ **10x Engine**: the Receiver app filters events by rate or policy and can compact them to reduce volume.
- 📥 **fluent source**: processed events come back to Vector on `:9001` over the Fluent Forward protocol. Only the destination sinks read `tenx_out`, with no transforms in between, so enrichment never runs twice.
- 📤 **Destinations**: Vector's destination sinks, such as `elasticsearch`, `splunk_hec_logs`, `kafka` and `aws_s3`, read `tenx_out` and ship events to the real destinations.

### What an event looks like on the way back

Every field of the original Vector event comes back to your destination sinks with the same name and in the same position. What changes depends on the Receiver app mode:

| Mode | Difference vs the event Vector sent in |
|------|----------------------------------------|
| Receive (default) | None. Same record. |
| Receive + `symbolMessageHashField <name>` | Adds one new field with the symbol-pattern hash (a stable identifier for the message pattern, usable as a dedup key, metric dimension, or correlation ID). |
| `receiverOptimize true` | The value of the message field (`message` by default, or whatever `vectorInputMessageField` is set to) is replaced with a compact encoded form. A separate `tenx-template` event is emitted with the template needed to decode it. All other fields stay verbatim. |
| `receiverOptimize true` + `symbolMessageHashField <name>` | Both of the above. |

`symbolMessageHashField` is unset by default, so in Receive mode the record comes back exactly as it arrived. The engine still computes the pattern hash and keeps it as `tenx_hash` for metrics and aggregation, but leaves it off the event that goes back to Vector.

To add the hash to the event, name a field in a launch argument (`tenx @run/input/forwarder/vector @apps/receiver symbolMessageHashField my_custom_hash`) or in an environment variable of the same name.

Log10x uses the `tag` field that Vector's ingest transform stamps, from `.source_type` in the recipe, as the event's `source` for rate-based grouping. The tag goes back to Vector as the Fluent tag of the returning Forward record. The message text comes from the `message` field unless `vectorInputMessageField` names another.

When the Receiver app is configured with `k8sExtractorName: fluentK8s`, Log10x also reads the `kubernetes.*` sub-object into enrichment fields, which message-pattern and rate filtering use.

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/vector/stream.yaml) | Vector socket input + Fluent Forward output stream definitions |
    | [`conf/tenx-sidecar.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/vector/conf/tenx-sidecar.yaml) | Reference Vector config showing the ingest sink + egress source with no return-path transforms |

## Quickstart

**1. Run Log10x:**

```bash
tenx @run/input/forwarder/vector @apps/receiver groupJoinLines false
```

**2. Wire up your Vector config.** Start from the sidecar recipe and add your real sources and destinations:

```yaml title="vector.yaml"
sources:
  app_logs:
    type: file
    include: [/var/log/app.log]
    read_from: end
    # An event starts at a line that starts with a date; every other line
    # joins the event before it.
    multiline:
      start_pattern: '^\d{4}-\d{2}-\d{2}'
      condition_pattern: '^\d{4}-\d{2}-\d{2}'
      mode: halt_before
      timeout_ms: 1000

  # Receive processed events back from Log10x
  tenx_out:
    type: fluent
    mode: tcp
    address: 127.0.0.1:9001

transforms:
  # Enrichment runs here exactly once, the return path skips this block.
  ingest:
    type: remap
    inputs: [app_logs]
    source: |
      .cluster = get_env_var("CLUSTER_NAME") ?? "unset"
      .tag = .source_type

sinks:
  # Hand off to the Log10x sidecar
  tenx_in:
    type: socket
    inputs: [ingest]
    mode: tcp
    address: 127.0.0.1:9000
    encoding: { codec: json }
    framing: { method: newline_delimited }

  # Destinations consume tenx_out (not the raw sources or `ingest`) so
  # enrichment never re-fires on the return path.
  destinations:
    type: console
    inputs: [tenx_out]
    encoding: { codec: json }
```

These steps work with any stock Vector build on Linux, macOS or Windows. For Splunk, see the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) documentation. For Kubernetes deployment via the official `vector/vector` Helm chart, see the [Helm sidecar overlay](https://doc.log10x.com/apps/receiver/deploy/#vector).
