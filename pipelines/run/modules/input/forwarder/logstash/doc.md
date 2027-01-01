---
icon: simple/logstash
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) beside Logstash and reports on, filters or compacts the events Logstash hands it over TCP. Logstash then ships the events that come back to their destination, such as Elasticsearch, OpenSearch, Splunk, S3 or Kafka.

Any stock Logstash build works, OSS or the Elastic distribution.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Sources</div><div style='font-size: 10px;'>file, beats, http</div>"] --> F["<div style='font-size: 14px;'>🧪 ingest pipeline</div><div style='font-size: 10px;'>enrichment filters</div>"]
    F --> B["<div style='font-size: 14px;'>📤 tcp output</div><div style='font-size: 10px;'>json_lines :5044</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ 10x Engine</div><div style='font-size: 10px;'>Report/Receive/Optimize</div>"]
    E --> C["<div style='font-size: 14px;'>📥 tcp input</div><div style='font-size: 10px;'>json_lines :5045</div>"]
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

Filters in the `ingest` pipeline run once, before the event goes to Log10x. The `tag` field comes back unchanged.

## Quickstart

??? tenx-run "Step 1: Run Log10x"

    ```bash
    tenx @run/input/forwarder/logstash @apps/receiver groupJoinLines false
    ```

??? tenx-step-config "Step 2: Add the two pipelines"

    The `ingest` pipeline sends events to Log10x, and the `destinations` pipeline takes them back:

    ```yaml title="pipelines.yml"
    - pipeline.id: ingest
      path.config: "${TENX_MODULES}/pipelines/run/modules/input/forwarder/logstash/conf/tenx-ingest.conf"

    - pipeline.id: destinations
      path.config: "${TENX_MODULES}/pipelines/run/modules/input/forwarder/logstash/conf/tenx-destinations.conf"
    ```

??? tenx-step-config "Step 3: Set the sources"

    Replace the recipe's `file` input over `/var/log/containers/*.log`. Keep the `mutate` that sets `tag`, which Log10x reads as the event's source, and the `tcp` output on `:5044`:

    ```ruby title="tenx-ingest.conf"
    input {
      # ... your real sources. Join multi-line events in the input, for a file:
      # file {
      #   path  => "/var/log/app.log"
      #   codec => multiline {
      #     pattern => "^\d{4}-\d{2}-\d{2}"   # an event starts at a date
      #     negate => true
      #     what => "previous"
      #     auto_flush_interval => 1
      #   }
      # }
    }
    filter {
      mutate {
        add_field => { "tag" => "logstash" }
      }
    }
    output {
      tcp {
        host  => "127.0.0.1"
        port  => 5044
        codec => json_lines
      }
    }
    ```

??? tenx-step-config "Step 4: Set the destinations"

    Replace the `stdout` output of the recipe:

    ```ruby title="tenx-destinations.conf"
    input {
      tcp {
        host  => "0.0.0.0"
        port  => 5045
        codec => json_lines
      }
    }
    output {
      # ... your real destinations ...
    }
    ```

For the official `elastic/logstash` Helm chart on Kubernetes, see the [Helm sidecar overlay](https://doc.log10x.com/apps/receiver/deploy/#logstash).

## What comes back

Each record comes back with the same fields. The mode decides what the message field holds:

| Mode | The returned record |
|------|---------------------|
| Report or filter | The record as sent |
| `receiverOptimize true` | The field named by `logstashInputMessageField`, `message` by default, holds the compact event, and each new template arrives once as an event with `tag` set to `tenx-template` |
| `symbolMessageHashField <name>` | One added field with the pattern hash |

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/logstash/stream.yaml) | Logstash JSON socket input + output stream definitions |
    | [`conf/pipelines.yml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/logstash/conf/pipelines.yml) | Two-pipeline driver that wires the `ingest` and `destinations` legs together |
    | [`conf/tenx-ingest.conf`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/logstash/conf/tenx-ingest.conf) | Sources, enrichment filters, and the `tcp` handoff to Log10x on `:5044` |
    | [`conf/tenx-destinations.conf`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/logstash/conf/tenx-destinations.conf) | `tcp` input on `:5045` for processed events, plus the `output` block holding your real destinations |
