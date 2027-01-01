---
icon: simple/fluentbit
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) beside Fluent Bit and reports on, filters or compacts the events Fluent Bit hands it. Fluent Bit then ships the events that come back to their destination, such as Elasticsearch, Splunk, S3 or Kafka.

Any stock Fluent Bit build works, and so does the official Fluent Bit Helm chart on Kubernetes.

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

Filters run once, before the event goes to Log10x. Returned events carry the prefix `tenx.` on their tag, such as `tenx.app.foo`.

In the filters and the `forward` output, `Match` the source tags, such as `app.*`. A `*` also matches the returned events.

## Quickstart

??? tenx-run "Step 1: Run Log10x"

    ```bash
    tenx @run/input/forwarder/fluentbit @apps/receiver groupJoinLines false
    ```

??? tenx-step-config "Step 2: Send your sources to Log10x"

    Start from a copy of the sidecar recipe:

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

??? tenx-step-config "Step 3: Point the outputs at the returned events"

    Match `tenx.*` in each destination output. The recipe prints to `stdout` for testing:

    ```ini
    [OUTPUT]
        Name         your_output_plugin
        Match        tenx.*             # only matches events that came back from Log10x
        # ... destination config
    ```

For Splunk, see the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) documentation. On Kubernetes, add the `log10x/edge-10x` sidecar to the official Fluent Bit chart with an `extraContainers` values overlay, as the [Helm chart overlay](https://doc.log10x.com/apps/receiver/deploy/#fluent-bit) shows.

## What comes back

Each record comes back with the same fields. The mode decides what the message field holds:

| Mode | The returned record |
|------|---------------------|
| Report or filter | The record as sent |
| `receiverOptimize true` | The field named by `fluentbitInputMessageField`, `log` by default, holds the compact event, and each new template arrives once as a `tenx-template` event |
| `symbolMessageHashField <name>` | One added field with the pattern hash |

## Delivery

With `Require_ack_response On`, which the recipe sets, Fluent Bit sends a chunk again until Log10x acknowledges it.

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/fluentbit/stream.yaml) | Fluent Bit Forward input + output stream definitions |
    | [`conf/tenx-sidecar.conf`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/fluentbit/conf/tenx-sidecar.conf) | Reference Fluent Bit config showing tag-prefix bypass via `Tag_Prefix tenx.` |
