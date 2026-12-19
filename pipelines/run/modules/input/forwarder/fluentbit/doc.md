---
icon: simple/fluentbit
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) beside Fluent Bit and reports on, filters or compacts the events Fluent Bit hands it. Fluent Bit then ships the events that come back to their destination, such as Elasticsearch, Splunk, S3 or Kafka.

On a VM or host, Fluent Bit and Log10x run as peer processes and exchange events in both directions over the [Fluent Forward protocol](https://docs.fluentbit.io/manual/pipeline/outputs/forward). Any stock Fluent Bit build works, and so does the official Fluent Bit Helm chart on Kubernetes.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Sources</div><div style='font-size: 10px;'>tail, http, k8s</div>"] --> F["<div style='font-size: 14px;'>🧪 Filters</div><div style='font-size: 10px;'>Match app.*</div>"]
    F --> B["<div style='font-size: 14px;'>📤 out_forward</div><div style='font-size: 10px;'>:24224</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ 10x Engine</div><div style='font-size: 10px;'>Receive/Optimize</div>"]
    E --> C["<div style='font-size: 14px;'>📥 in_forward</div><div style='font-size: 10px;'>:24225 Tag_Prefix tenx.</div>"]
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

- 📂 **Sources**: the existing Fluent Bit inputs, such as `tail`, `http`, `forward` and `systemd`, tag events with their usual scheme, such as `app.*` or `k8s.*`.
- 🧪 **Filters**: the enrichment filters, such as `kubernetes`, `modify`, `parser` and `lua`, `Match` the source tags only, for example `Match app.*`. They run exactly once, before the event is handed to Log10x.
- 📤 **out_forward → Log10x**: a `forward` output with `Match app.*`, or another source tag pattern, ships the enriched event to the Log10x sidecar over TCP `:24224`. The recipe sets `Require_ack_response On`, so Log10x acknowledges a chunk once all its records are in its output buffer, and Fluent Bit resends any chunk that was not acknowledged.
- ⚡ **10x Engine**: the Receiver app filters events by rate or policy and can compact them to reduce volume.
- 📥 **in_forward → destinations**: processed events come back to Fluent Bit on `:24225` through a `forward` input with `Tag_Prefix tenx.`, which prepends `tenx.` to every returning tag. Fluent Bit has no labels, so this prefix keeps the filters from running again and the `out_forward` from sending the events back to Log10x.
- 📤 **Destinations**: the destination outputs, such as `es`, `splunk`, `kafka` and `s3`, `Match tenx.*` and ship to the real destinations. The original tag follows the prefix (`tenx.app.foo`), so destinations that route on it still work.

### What an event looks like on the way back

Every field of the original Fluent Bit record comes back to your destination outputs with the same name and in the same position. The tag gains the `tenx.` prefix, with the original tag after it. What changes in the record body depends on the Receiver app mode:

| Mode | Difference vs the event Fluent Bit sent in |
|------|--------------------------------------------|
| Receive (default) | None. Same record. Tag is `tenx.<original>`. |
| Receive + `symbolMessageHashField <name>` | Adds one new field with the symbol-pattern hash (a stable identifier for the message pattern, usable as a dedup key, metric dimension, or correlation ID). |
| `receiverOptimize true` | The value of the message field (`log` by default, or whatever `fluentbitInputMessageField` is set to) is replaced with a compact encoded form. A separate `tenx-template` event is emitted with the template needed to decode it. All other fields stay verbatim. |
| `receiverOptimize true` + `symbolMessageHashField <name>` | Both of the above. |

`symbolMessageHashField` is unset by default, so the receive path hands the record back exactly as it arrived. The engine still computes the pattern hash as `tenx_hash` for metrics and aggregation, and keeps it inside the engine.

To add the hash to each record, name a field as a launch argument (`tenx @run/input/forwarder/fluentbit @apps/receiver symbolMessageHashField my_custom_hash`) or as an environment variable of the same name.

The Forward protocol carries the original Fluent Bit tag, which becomes the event's `source` inside Log10x and drives rate-based grouping. On the return path the same tag goes back out as the wire tag, behind the `tenx.` prefix.

Log10x reads the message text from the field named by `fluentbitInputMessageField` (default `log`). When the Receiver app sets `k8sExtractorName: fluentK8s`, Log10x also turns the `kubernetes.*` sub-object into enrichment fields for message-pattern and rate filtering.

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/fluentbit/stream.yaml) | Fluent Bit Forward input + output stream definitions |
    | [`conf/tenx-sidecar.conf`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/fluentbit/conf/tenx-sidecar.conf) | Reference Fluent Bit config showing tag-prefix bypass via `Tag_Prefix tenx.` |

## Quickstart

**1. Run Log10x:**

```bash
tenx @run/input/forwarder/fluentbit @apps/receiver groupJoinLines false
```

**2. Wire up your Fluent Bit config.** Start from a copy of the sidecar recipe:

```bash
cp $TENX_MODULES/pipelines/run/modules/input/forwarder/fluentbit/conf/tenx-sidecar.conf /etc/fluent-bit/fluent-bit.conf
```

In the copy, replace the example `dummy` input and `modify` filter with your sources, and add the multiline parser file to the `[SERVICE]` section. The example filter reads `CLUSTER_NAME`, and Fluent Bit stops at start if that variable is not set.

```ini title="fluent-bit.conf"
# The multiline parser the tail input names (an event starts at a line that
# starts with a date); copy and edit it to match your logs.
[SERVICE]
    Parsers_File ${TENX_MODULES}/pipelines/run/modules/input/forwarder/fluentbit/conf/parsers_multiline.conf

# Any tag NOT starting with `tenx.`; the tail joins multi-line events.
[INPUT]
    Name             tail
    Path             /var/log/app.log
    Tag              app.logs
    multiline.parser event_start
```

**3. Point destination outputs at the `tenx.*` namespace.** The recipe's outputs default to `stdout` for testing:

```ini
[OUTPUT]
    Name         your_output_plugin
    Match        tenx.*             # only matches events that came back from Log10x
    # ... destination config
```

For Splunk, see the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) documentation. On Kubernetes, add the `log10x/edge-10x` sidecar to the official Fluent Bit chart with an `extraContainers` values overlay, as the [Helm chart overlay](https://doc.log10x.com/apps/receiver/deploy/#fluent-bit) shows.
