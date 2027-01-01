---
icon: simple/fluentd
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) beside Fluentd and reports on, filters or compacts the events Fluentd hands it. Fluentd then ships the events that come back to their destination, such as Elasticsearch, Splunk, S3 or Kafka.

Any stock Fluentd build works (td-agent, fluent-package, OSS), and so does the official Fluentd Helm chart on Kubernetes.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Sources</div><div style='font-size: 10px;'>tail, http, k8s</div>"] --> F["<div style='font-size: 14px;'>🧪 @INGEST</div><div style='font-size: 10px;'>enrichment filters</div>"]
    F --> B["<div style='font-size: 14px;'>📤 out_forward</div><div style='font-size: 10px;'>:24224</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ 10x Engine</div><div style='font-size: 10px;'>Report/Receive/Optimize</div>"]
    E --> C["<div style='font-size: 14px;'>📥 in_forward</div><div style='font-size: 10px;'>:24225 → @OUTPUT</div>"]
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

Filters under `@INGEST` run once, before the event goes to Log10x. The original tag comes back with the event.

## Quickstart

??? tenx-run "Step 1: Run Log10x"

    ```bash
    tenx @run/input/forwarder/fluentd @apps/receiver groupJoinLines false
    ```

??? tenx-step-config "Step 2: Send your sources to Log10x"

    Copy the sidecar recipe `conf/tenx-sidecar.conf` into your Fluentd config, replace its example `<source>` with yours, and route your sources to `@INGEST`:

    ```xml title="fluentd.conf"
    <source>
      @type tail
      path /var/log/app.log
      pos_file /var/log/td-agent/app.log.pos
      tag app.logs
      @label @INGEST          # routes the source into the sidecar
      # An event starts at a line that starts with a date; every other line
      # joins the event before it.
      multiline_flush_interval 1s
      <parse>
        @type multiline
        format_firstline /^\d{4}-\d{2}-\d{2}/
        format1 /^(?<log>.*)/
      </parse>
    </source>
    ```

??? tenx-step-config "Step 3: Set the destinations"

    Replace the `stdout` `<match>` in the recipe's `@OUTPUT` label:

    ```xml
    <label @OUTPUT>
      <match **>
        @type your_output_plugin
        # ... destination config
      </match>
    </label>
    ```

For Splunk, see the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) documentation. On Kubernetes, add the `log10x/edge-10x` sidecar to the official Fluentd chart with a kustomize post-renderer overlay, as the [Helm chart overlay](https://doc.log10x.com/apps/receiver/deploy/#fluentd) shows.

## What comes back

Each record comes back with the same fields. The mode decides what the message field holds:

| Mode | The returned record |
|------|---------------------|
| Report or filter | The record as sent |
| `receiverOptimize true` | The field named by `fluentdInputMessageField`, `log` by default, holds the compact event, and each new template arrives once as a `tenx-template` event |
| `symbolMessageHashField <name>` | One added field with the pattern hash |

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/fluentd/stream.yaml) | Fluentd Forward input + output stream definitions |
    | [`conf/tenx-sidecar.conf`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/fluentd/conf/tenx-sidecar.conf) | Reference Fluentd config showing `@INGEST` / `@OUTPUT` label routing |
