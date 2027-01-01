---
icon: simple/vector
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) beside [Vector](https://vector.dev) and reports on, filters or compacts the events Vector hands it. Vector then ships the events that come back to their destination, such as Elasticsearch, Splunk, S3 or Kafka.

Any stock Vector build works, on Linux, macOS or Windows.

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

Transforms run once, before the event goes to Log10x. Log10x reads the `tag` field, which the recipe sets from `.source_type`, as the event's source.

## Quickstart

??? tenx-run "Step 1: Run Log10x"

    ```bash
    tenx @run/input/forwarder/vector @apps/receiver groupJoinLines false
    ```

??? tenx-step-config "Step 2: Edit the Vector config"

    Start from the sidecar recipe `conf/tenx-sidecar.yaml` and add your sources and destinations:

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

For Splunk, see the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) documentation. For the official `vector/vector` Helm chart on Kubernetes, see the [Helm sidecar overlay](https://doc.log10x.com/apps/receiver/deploy/#vector).

## What comes back

Each record comes back with the same fields. The mode decides what the message field holds:

| Mode | The returned record |
|------|---------------------|
| Report or filter | The record as sent |
| `receiverOptimize true` | The field named by `vectorInputMessageField`, `message` by default, holds the compact event, and each new template arrives once as a `tenx-template` event |
| `symbolMessageHashField <name>` | One added field with the pattern hash |

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/vector/stream.yaml) | Vector socket input + Fluent Forward output stream definitions |
    | [`conf/tenx-sidecar.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/vector/conf/tenx-sidecar.yaml) | Reference Vector config showing the ingest sink + egress source with no return-path transforms |
